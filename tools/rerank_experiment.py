#!/usr/bin/env python3
"""Pinned, isolated sentence reranking experiment. Never opens an IME workspace."""
import argparse
import ctypes as C
from dataclasses import dataclass
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import resource
import subprocess
import tarfile
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".zig-cache/inkora-reranker/v1"
SOURCE = "b51c40196a962b1242addc0744b23ff945e75e93"
WEIGHTS = "9b1234ccf92e1033ce4b77af0b96e04cfbbd53e7"
ARCHIVE_HASH = "c91091bfe494e1eee520382f8ca66425a5053ded11b711c5cdefede6c234c9fc"
MODEL_HASH = "86ac529510cb3b4968a5e6ade83ec8080f5b34a0a681e75c362accbbd387d1c1"
LICENSE_HASH = "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30"
NOTICE_HASH = "b9489e8c8e3a271bf23131a57a7323264847d57561d36fc135101bf1eefd32f2"
MODEL_BASE = f"https://huggingface.co/msime/pinyin-ime-reranker-4M/resolve/{WEIGHTS}/"


def digest(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError("Regular cache file required")
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fetch(name, url, expected, limit):
    path = CACHE / name
    if path.exists() or path.is_symlink():
        if digest(path) != expected:
            raise ValueError("Modified cache preserved; refusing replacement")
        return path
    descriptor, name = tempfile.mkstemp(prefix=name + ".pending-", dir=CACHE)
    os.close(descriptor)
    pending = Path(name)
    # Bounded HTTPS only. A failed download remains available for inspection.
    with urllib.request.urlopen(url, timeout=60) as source, pending.open("wb") as target:
        total = 0
        while chunk := source.read(65536):
            total += len(chunk)
            if total > limit:
                raise ValueError("Artifact exceeds reviewed limit")
            target.write(chunk)
    if digest(pending) != expected:
        raise ValueError("Artifact hash mismatch; pending bytes preserved")
    os.link(pending, path)  # Exclusive publication; never replace existing bytes.
    pending.unlink()
    return path


def library_path():
    name = "libchinese_ime_lm_ffi.dylib" if platform.system() == "Darwin" else "libchinese_ime_lm_ffi.so"
    return CACHE / "build/release" / name


def verify_materials():
    expected = {"source.tar.gz": ARCHIVE_HASH, "sentence-model.safetensors": MODEL_HASH,
                "MODEL-LICENSE": LICENSE_HASH, "MODEL-NOTICE": NOTICE_HASH}
    for name, value in expected.items():
        if digest(CACHE / name) != value:
            raise ValueError("Unprepared or modified reviewed material")
    expected_paths = set()
    with tarfile.open(CACHE / "source.tar.gz") as archive:
        for member in archive.getmembers():
            if "/reference/" not in member.name or not member.isfile():
                continue
            relative = member.name.split("/reference/", 1)[1]
            if Path(relative).is_absolute() or ".." in Path(relative).parts or member.size > 4 * 1024 * 1024:
                raise ValueError("Unsafe source archive")
            expected_paths.add(relative)
            path = CACHE / "source" / relative
            expected_bytes = archive.extractfile(member).read()
            if not path.exists() or path.is_symlink() or path.read_bytes() != expected_bytes:
                raise ValueError("Modified source preserved; preparation required")

    for path in (CACHE / "source").rglob("*"):
        if path.is_symlink() or (path.is_file() and str(path.relative_to(CACHE / "source")) not in expected_paths):
            raise ValueError("Unreviewed source cache entry preserved")


def prepare():
    if platform.system() not in ("Darwin", "Linux"):
        raise ValueError("Experiment currently supports host macOS/Linux")
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / "prepare.lock").open("a+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        archive_path = fetch("source.tar.gz", f"https://codeload.github.com/metasequoiaime/chinese-ime-lm/tar.gz/{SOURCE}", ARCHIVE_HASH, 8 * 1024 * 1024)
        fetch("sentence-model.safetensors", MODEL_BASE + "sentence-model.safetensors", MODEL_HASH, 8 * 1024 * 1024)
        fetch("MODEL-LICENSE", MODEL_BASE + "LICENSE", LICENSE_HASH, 65536)
        fetch("MODEL-NOTICE", MODEL_BASE + "NOTICE", NOTICE_HASH, 65536)
        with tarfile.open(archive_path) as archive:
            for member in archive.getmembers():
                if "/reference/" not in member.name or not member.isfile():
                    continue
                relative = member.name.split("/reference/", 1)[1]
                if Path(relative).is_absolute() or ".." in Path(relative).parts or member.size > 4 * 1024 * 1024:
                    raise ValueError("Unsafe source archive")
                path = CACHE / "source" / relative
                data = archive.extractfile(member).read()
                path.parent.mkdir(parents=True, exist_ok=True)
                if path.exists() or path.is_symlink():
                    if path.is_symlink() or path.read_bytes() != data:
                        raise ValueError("Modified source preserved")
                else:
                    with path.open("xb") as target:
                        target.write(data)
        verify_materials()
        with (CACHE / "cargo-build.log").open("w") as log:
            subprocess.run(["cargo", "build", "--locked", "--release", "--manifest-path", str(CACHE / "source/ffi/Cargo.toml"),
                            "--target-dir", str(CACHE / "build")], stdout=log, stderr=subprocess.STDOUT, check=True)
        metadata = {"format": 1, "source": SOURCE, "weights": WEIGHTS, "model_sha256": MODEL_HASH,
                    "library_sha256": digest(library_path()), "license": "Apache-2.0", "normal_ime_dependency": False}
        with (CACHE / "build.json").open("w") as output:
            json.dump(metadata, output, indent=2)
        print(json.dumps({"prepared": True, **metadata}))


class Span(C.Structure):
    _fields_ = [("data", C.c_char_p), ("length", C.c_size_t)]


@dataclass(frozen=True)
class Identity:
    client: int
    generation: int
    page: int
    engine_index: int


def selection(ref, client, generation, page):
    if (ref.client, ref.generation, ref.page) != (client, generation, page):
        raise ValueError("Stale candidate identity")
    return ref.engine_index


class Model:
    """One immutable model owner, synchronous per-pool rerankers, explicit frees."""
    def __init__(self):
        metadata = json.loads((CACHE / "build.json").read_text())
        if digest(library_path()) != metadata["library_sha256"]:
            raise ValueError("Modified experiment library")
        self.lib = C.CDLL(str(library_path()))
        signatures = {
            "cimelm_model_load": ([C.c_void_p, C.c_size_t, C.POINTER(C.c_void_p)], C.c_int),
            "cimelm_model_free": ([C.c_void_p], None),
            "cimelm_model_license": ([C.c_void_p], C.c_char_p),
            "cimelm_model_attribution": ([C.c_void_p], C.c_char_p),
            "cimelm_reranker_new": ([C.c_void_p, C.POINTER(C.c_void_p)], C.c_int),
            "cimelm_reranker_free": ([C.c_void_p], None),
            "cimelm_reranker_best_where": ([C.c_void_p, Span, C.POINTER(Span), C.c_size_t, C.POINTER(C.c_uint8), C.POINTER(C.c_uint8), C.POINTER(C.c_size_t)], C.c_int),
        }
        for name, (args, result) in signatures.items():
            function = getattr(self.lib, name); function.argtypes = args; function.restype = result
        self.handle = C.c_void_p()
        data = (CACHE / "sentence-model.safetensors").read_bytes()
        start = time.perf_counter_ns()
        if self.lib.cimelm_model_load(data, len(data), C.byref(self.handle)):
            raise ValueError("Reviewed model refused")
        self.cold_load_ns = time.perf_counter_ns() - start
        self.license = self.lib.cimelm_model_license(self.handle).decode("utf-8")
        self.attribution = self.lib.cimelm_model_attribution(self.handle).decode("utf-8")
        if self.license != "Apache-2.0" or not self.attribution:
            self.close(); raise ValueError("Missing model license or attribution")

    def close(self):
        if self.handle:
            self.lib.cimelm_model_free(self.handle); self.handle = C.c_void_p()

    def best(self, context, candidates, coverage, trusted, repetitions):
        if not candidates or len(candidates) > 9 or len(coverage) != len(candidates) or len(trusted) != len(candidates):
            raise ValueError("Explicit bounded candidate facts required")
        if any(type(flag) is not bool for flag in coverage + trusted):
            raise ValueError("Coverage/trust must be explicit boolean facts")
        encoded = [text.encode("utf-8") for text in candidates]
        spans = (Span * len(encoded))(*(Span(text, len(text)) for text in encoded))
        ctx = context.encode("utf-8")
        covers = (C.c_uint8 * len(encoded))(*coverage)
        trusts = (C.c_uint8 * len(encoded))(*trusted)
        reranker = C.c_void_p()
        if self.lib.cimelm_reranker_new(self.handle, C.byref(reranker)):
            return 0, [], True
        times = []; winner = 0
        try:
            for _ in range(repetitions):
                output = C.c_size_t(0)
                start = time.perf_counter_ns()
                status = self.lib.cimelm_reranker_best_where(reranker, Span(ctx, len(ctx)), spans, len(spans), covers, trusts, C.byref(output))
                times.append(time.perf_counter_ns() - start)
                if status or output.value >= len(candidates):
                    return 0, times, True
                winner = output.value
            return winner, times, False
        finally:
            self.lib.cimelm_reranker_free(reranker)


def run(output):
    verify_materials()  # Entirely offline. No download or Cargo invocation.
    fixtures = json.loads((ROOT / "resources/diagnostics/rerank-pools.json").read_text())
    results = []; timings = []; gains = harms = baseline = enhanced = recall = fallbacks = 0
    model = Model()
    try:
        # Test malformed model refusal through the actual FFI, with no live owner.
        invalid = C.c_void_p()
        if model.lib.cimelm_model_load(b"invalid", 7, C.byref(invalid)) == 0 or invalid.value:
            raise ValueError("Malformed model unexpectedly accepted")
        ref = Identity(11, 7, 1, 3)
        if selection(ref, 11, 7, 1) != 3:
            raise ValueError("Original candidate index lost")
        for current in [(12, 7, 1), (11, 8, 1), (11, 7, 0)]:
            try: selection(ref, *current)
            except ValueError: pass
            else: raise ValueError("Stale selection accepted")
        for case in fixtures:
            winner, times, fallback = model.best(case["context"], case["candidates"], case["coverage"], case["trusted"], 12)
            if (case["trusted"][0] or not case["coverage"][0] or sum(case["coverage"]) < 2) and winner != 0:
                raise ValueError("Model gating did not preserve engine leader")
            if not case["coverage"][winner]:
                if winner != 0: raise ValueError("Partial candidate promoted")
            identities = [Identity(11, 7, 0, index) for index in range(len(case["candidates"]))]
            selected = selection(identities[winner], 11, 7, 0)
            gold = case["gold"]
            before = gold == 0; after = gold is not None and selected == gold
            baseline += before; enhanced += after; recall += gold is not None
            gains += after and not before; harms += before and not after; fallbacks += fallback
            timings.extend(times)
            results.append({"id": case["id"], "category": case["category"], "baseline_correct": before,
                            "model_correct": after, "in_pool": gold is not None, "selected_engine_index": selected,
                            "fallback": fallback, "cold_pool_ns": times[0] if times else None})
        ordered = sorted(timings)
        cold_pools = sorted(item["cold_pool_ns"] for item in results if item["cold_pool_ns"] is not None)
        report = {"format": 1, "fixture_set": "inkora-original-pools-v1", "source": SOURCE, "weights": WEIGHTS,
                  "model_sha256": MODEL_HASH, "model_bytes": (CACHE / "sentence-model.safetensors").stat().st_size,
                  "license": model.license, "attribution": model.attribution, "cold_load_ns": model.cold_load_ns,
                  "process_peak_rss_bytes": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * (1 if platform.system() == "Darwin" else 1024),
                  "total": len(results), "baseline_top1": baseline, "model_top1": enhanced, "pool_recall": recall,
                  "gains": gains, "harms": harms, "fallbacks": fallbacks,
                  "cold_pool_p50_ns": cold_pools[len(cold_pools)//2], "cold_pool_p95_ns": cold_pools[math.ceil(len(cold_pools)*0.95)-1],
                  "p50_ns": ordered[len(ordered)//2], "p95_ns": ordered[min(len(ordered)-1, math.ceil(len(ordered)*0.95)-1)],
                  "metadata": "explicit synthetic whole-input/trusted facts; never inferred from character count",
                  "selection_checks": "original page-relative index, stale generation/client/page refusal passed",
                  "scope": "12 calls per fixed pool, same context; warm cache included. Python/FFI host RSS; not isolated model RSS, Rime accuracy, IME integration or device acceptance",
                  "installed_sessions_used": False, "commits_performed": False, "cases": results}
    finally:
        model.close()
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({key: report[key] for key in ("total", "baseline_top1", "model_top1", "gains", "harms", "pool_recall", "p50_ns", "p95_ns")}) + "\nReport: " + str(output))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("prepare", "run"))
    parser.add_argument("--output", type=Path, default=ROOT / "zig-out/rerank-experiment.json")
    args = parser.parse_args()
    if args.action == "prepare": prepare()
    else: run(args.output.resolve())


if __name__ == "__main__":
    main()
