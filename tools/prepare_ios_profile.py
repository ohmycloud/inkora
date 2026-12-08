#!/usr/bin/env python3
"""Compile the fixed mobile dictionaries on the host, never on an iOS key path."""
import argparse
import ctypes
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile
from android_profile import SOURCES, stage

ROOT = Path(__file__).resolve().parent.parent
COMPILED = ("default.yaml", "inkora_pinyin.schema.yaml", "inkora_t9.schema.yaml", "pinyin_simp.prism.bin",
            "inkora_t9.prism.bin", "pinyin_simp.table.bin", "pinyin_simp.reverse.bin")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def prepare(core, parent):
    """Caller owns an unused parent. Return an immutable bundle profile directory."""
    shared, user = parent / "Bootstrap", parent / "compiler-user"
    stage(shared)
    # Rime embeds source mtimes in compiled YAML. Stable timestamps prevent an
    # identical rebuild from needlessly creating a different learning workspace.
    for name in SOURCES:
        os.utime(shared / name, (1, 1))
    user.mkdir()
    library = ctypes.CDLL(str(core.resolve(strict=True)))
    library.inkora_mobile_open.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_int, ctypes.POINTER(ctypes.c_uint64)]
    library.inkora_mobile_open.restype = ctypes.c_int
    library.inkora_mobile_close.argtypes = [ctypes.c_uint64]
    library.inkora_mobile_close.restype = ctypes.c_int
    handle = ctypes.c_uint64()
    shared_bytes, user_bytes = str(shared).encode(), str(user).encode()
    status = library.inkora_mobile_open(shared_bytes, len(shared_bytes), user_bytes, len(user_bytes), 1, ctypes.byref(handle))
    if status:
        raise ValueError("Host bootstrap preparation refused: status " + str(status))
    if library.inkora_mobile_close(handle):
        raise ValueError("Host bootstrap finalization failed")
    (shared / "build").mkdir()
    for name in COMPILED:
        shutil.copyfile(user / "build" / name, shared / "build" / name)
    files = {name: sha(shared / name) for name in SOURCES}
    files.update({"build/" + name: sha(shared / "build" / name) for name in COMPILED})
    manifest = {"format": 1, "rime": "1.18.0", "files": files}
    (shared / "profile.json").write_text(json.dumps(manifest, sort_keys=True, indent=2) + "\n")
    report = {"format": 1, "host_core_sha256": sha(core), "profile_manifest_sha256": sha(shared / "profile.json"),
              "source_sha256": {str(p.relative_to(ROOT)): sha(p) for p in SOURCES.values()},
              "purpose": "Build-time preparation only; no fixture keys; device execution Pending"}
    (parent / "profile-build.json").write_text(json.dumps(report, indent=2) + "\n")
    return shared


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core-library", type=Path, required=True)
    args = parser.parse_args()
    work = Path(tempfile.mkdtemp(prefix="ios-profile-", dir=ROOT / ".zig-cache"))
    print(prepare(args.core_library, work))


if __name__ == "__main__":
    main()
