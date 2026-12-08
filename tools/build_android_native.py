#!/usr/bin/env python3
"""Cross-build the pinned bootstrap librime closure with an existing Android NDK.

Source downloads require --fetch; SDK/NDK downloads and license acceptance are
never performed. Only marked build outputs are reused. No input data is opened.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tarfile
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "android/native/sources.json"


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ndk", type=Path, required=True)
    parser.add_argument("--source-cache", type=Path, required=True)
    parser.add_argument("--work", type=Path, default=ROOT / ".zig-cache/android-rime-build")
    parser.add_argument("--output", type=Path, default=ROOT / "zig-out/android-rime")
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--fetch", action="store_true")
    args = parser.parse_args()
    try:
        ndk = args.ndk.resolve(strict=True)
        toolchain = ndk / "build/cmake/android.toolchain.cmake"
        if not toolchain.is_file() or args.jobs < 1 or args.jobs > 16:
            raise ValueError("A complete NDK toolchain and 1..16 build jobs are required")
        properties = (ndk / "source.properties").read_text()
        prebuilts = list((ndk / "toolchains/llvm/prebuilt").glob("*/sysroot"))
        if len(prebuilts) != 1:
            raise ValueError("Expected one host-specific NDK sysroot")
        sysroot = prebuilts[0]
        identity = {"format": 1, "manifest_sha256": sha(MANIFEST), "ndk": str(ndk),
                    "ndk_properties": properties, "abi": "arm64-v8a", "minimum_api": 29}
        for directory in (args.work, args.output):
            marker = directory / ".inkora-android-build.json"
            if directory.exists():
                if not marker.is_file() or json.loads(marker.read_text()) != identity:
                    raise ValueError("Refusing an unmarked/different build output: " + str(directory))
            else:
                directory.mkdir(parents=True)
                marker.write_text(json.dumps(identity, indent=2) + "\n")
        work, output = args.work.resolve(), args.output.resolve()
        source_cache = args.source_cache.resolve()
        source_cache.mkdir(parents=True, exist_ok=True)
        sources = {}
        records = json.loads(MANIFEST.read_text())["components"]
        for record in records:
            archive = source_cache / record["file"]
            if not archive.is_file():
                if not args.fetch:
                    raise ValueError("Missing pinned archive; supply it or explicitly use --fetch: " + str(archive))
                request = urllib.request.Request(record["url"], headers={"User-Agent": "Inkora-Android-native-build/1"})
                with urllib.request.urlopen(request, timeout=60) as response, archive.open("xb") as stream:
                    shutil.copyfileobj(response, stream)
            if sha(archive) != record["sha256"]:
                raise ValueError("Pinned source hash mismatch: " + record["id"])
            parent = work / "sources" / record["id"]
            source = parent / record["root"]
            if not source.exists():
                parent.mkdir(parents=True, exist_ok=True)
                with tarfile.open(archive) as bundle:
                    members = (m for m in bundle if record["id"] != "boost" or
                               m.name.startswith(record["root"] + "/boost/") or
                               m.name == record["root"] + "/LICENSE_1_0.txt")
                    bundle.extractall(parent, members=members, filter="data")
            sources[record["id"]] = source
        (output / "include").mkdir(exist_ok=True)
        (output / "lib").mkdir(exist_ok=True)
        common = ["-G", "Unix Makefiles", "-DCMAKE_TOOLCHAIN_FILE=" + str(toolchain),
                  "-DANDROID_ABI=arm64-v8a", "-DANDROID_PLATFORM=android-29", "-DANDROID_STL=c++_shared",
                  "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_POSITION_INDEPENDENT_CODE=ON",
                  "-DCMAKE_POLICY_VERSION_MINIMUM=3.5", "-DCMAKE_POLICY_DEFAULT_CMP0167=OLD",
                  "-DCMAKE_SKIP_RPATH=ON", "-DCMAKE_PREFIX_PATH=" + str(output),
                  "-DCMAKE_FIND_ROOT_PATH=" + str(output), "-DCMAKE_INSTALL_PREFIX=" + str(output),
                  "-DBUILD_SHARED_LIBS=OFF", "-DBUILD_TESTING=OFF"]

        def build(component, target, options):
            directory = work / "build" / component
            directory.mkdir(parents=True, exist_ok=True)
            for stage, command in (
                ("configure", ["cmake", "-S", sources[component], "-B", directory, *common, *options]),
                ("build", ["cmake", "--build", directory, "--target", target, "--parallel", str(args.jobs)])
            ):
                print(component + " " + stage, flush=True)
                with (directory / (stage + ".log")).open("w") as log:
                    subprocess.run(list(map(str, command)), stdout=log, stderr=subprocess.STDOUT, check=True)
            return directory

        yaml = build("yaml-cpp", "yaml-cpp", ["-DYAML_CPP_BUILD_TESTS=OFF", "-DYAML_CPP_BUILD_TOOLS=OFF",
                    "-DYAML_CPP_FORMAT_SOURCE=OFF", "-DYAML_BUILD_SHARED_LIBS=OFF"])
        shutil.copyfile(yaml / "libyaml-cpp.a", output / "lib/libyaml-cpp.a")
        shutil.copytree(sources["yaml-cpp"] / "include/yaml-cpp", output / "include/yaml-cpp", dirs_exist_ok=True)
        level = build("leveldb", "leveldb", ["-DLEVELDB_BUILD_TESTS=OFF", "-DLEVELDB_BUILD_BENCHMARKS=OFF",
                      "-DHAVE_SNAPPY=OFF", "-DHAVE_CRC32C=OFF", "-DHAVE_TCMALLOC=OFF"])
        shutil.copyfile(level / "libleveldb.a", output / "lib/libleveldb.a")
        shutil.copytree(sources["leveldb"] / "include/leveldb", output / "include/leveldb", dirs_exist_ok=True)
        marisa = build("marisa", "marisa", ["-DENABLE_TOOLS=OFF", "-DENABLE_NATIVE_CODE=OFF"])
        candidates = list(marisa.rglob("libmarisa.a"))
        if len(candidates) != 1:
            raise ValueError("Expected one built marisa archive")
        shutil.copyfile(candidates[0], output / "lib/libmarisa.a")
        shutil.copytree(sources["marisa"] / "include", output / "include", dirs_exist_ok=True)
        opencc = build("opencc", "libopencc", ["-DENABLE_GTEST=OFF", "-DENABLE_BENCHMARK=OFF",
                       "-DBUILD_OPENCC_JIEBA_PLUGIN=OFF", "-DBUILD_PYTHON=OFF", "-DBUILD_DOCUMENTATION=OFF"])
        shutil.copyfile(opencc / "src/libopencc.a", output / "lib/libopencc.a")
        headers = output / "include/opencc"
        headers.mkdir(exist_ok=True)
        for header in [*(sources["opencc"] / "src").glob("*.hpp"), sources["opencc"] / "src/opencc.h", opencc / "src/Opencc_Export.h"]:
            shutil.copyfile(header, headers / header.name)
        rime = build("librime", "rime", ["-DBUILD_SHARED_LIBS=ON", "-DBUILD_STATIC=ON", "-DBUILD_TEST=OFF",
                     "-DBUILD_DATA=OFF", "-DBUILD_SAMPLE=OFF", "-DENABLE_LOGGING=OFF", "-DENABLE_EXTERNAL_PLUGINS=OFF",
                     "-DBoost_NO_BOOST_CMAKE=ON", "-DBoost_NO_SYSTEM_PATHS=ON",
                     "-DBOOST_ROOT=" + str(sources["boost"]), "-DBoost_INCLUDE_DIR=" + str(sources["boost"]),
                     "-DCMAKE_PROJECT_INCLUDE=" + str(ROOT / "android/native/rime_options.cmake")])
        shutil.copyfile(rime / "lib/librime.so", output / "lib/librime.so")
        shutil.copyfile(sources["librime"] / "src/rime_api.h", output / "include/rime_api.h")
        shutil.copyfile(sysroot / "usr/lib/aarch64-linux-android/libc++_shared.so", output / "lib/libc++_shared.so")
        for component, source in sources.items():
            for path in source.rglob("*"):
                if path.is_file() and any(token in path.name.upper() for token in ("LICENSE", "COPYING", "NOTICE", "COPYRIGHT")):
                    dest = output / "notices" / component / path.relative_to(source)
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(path, dest)
        for path in [sysroot.parent / "NOTICE", sysroot / "NOTICE", ndk / "source.properties"]:
            dest = output / "notices/android-ndk" / ("sysroot-NOTICE" if path == sysroot / "NOTICE" else path.name)
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, dest)
        report = dict(identity, sources=records, configuration={"logging": False, "external_plugins": False,
                      "ice": False, "leveldb_optional_snappy_crc32c": False, "threading": True},
                      libraries={p.name: sha(p) for p in sorted((output / "lib").glob("*.so"))},
                      builder_sha256=sha(Path(__file__)),
                      cmake_adaptation_sha256=sha(ROOT / "android/native/rime_options.cmake"),
                      redistribution_review="Pending", device_verification="Pending")
        (output / "native-report.json").write_text(json.dumps(report, indent=2) + "\n")
        print("Built Android bootstrap Rime prefix:", output)
    except (ValueError, OSError, subprocess.CalledProcessError) as failure:
        parser.exit(1, "Android native build failed: " + str(failure) + "; inspect retained per-component logs\n")


if __name__ == "__main__":
    main()
