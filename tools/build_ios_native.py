#!/usr/bin/env python3
"""Build the pinned offline Rime static closure using an installed Apple SDK.

Reuses Android's source inventory, never its target binaries. Does not download,
sign, install, provision a device, or change settings.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tarfile

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "android/native/sources.json"


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def capture(command):
    return subprocess.check_output(list(map(str, command)), text=True).strip()


def marked(directory, identity):
    marker = directory / ".inkora-ios-build.json"
    if directory.exists():
        if not marker.is_file() or json.loads(marker.read_text()) != identity:
            raise ValueError("Refusing unmarked/different build output: " + str(directory))
    else:
        directory.mkdir(parents=True)
        marker.write_text(json.dumps(identity, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk", choices=("iphoneos", "iphonesimulator"), required=True)
    parser.add_argument("--source-cache", type=Path, required=True)
    parser.add_argument("--work", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--jobs", type=int, default=4)
    args = parser.parse_args()
    try:
        if not 1 <= args.jobs <= 16:
            raise ValueError("Use 1..16 build jobs")
        sdk = Path(capture(["xcrun", "--sdk", args.sdk, "--show-sdk-path"]))
        identity = {"format": 1, "sdk": args.sdk, "sdk_path": str(sdk),
                    "sdk_settings_sha256": sha(sdk / "SDKSettings.json"),
                    "xcode": capture(["xcodebuild", "-version"]), "architecture": "arm64",
                    "minimum_ios": "17.0", "manifest_sha256": sha(MANIFEST)}
        work = (args.work or ROOT / (".zig-cache/ios-native-" + args.sdk)).resolve()
        output = (args.output or ROOT / ("zig-out/ios-rime-" + args.sdk)).resolve()
        for directory in (work, output):
            marked(directory, identity)
        sources = {}
        records = json.loads(MANIFEST.read_text())["components"]
        for record in records:
            archive = args.source_cache.resolve() / record["file"]
            if not archive.is_file() or sha(archive) != record["sha256"]:
                raise ValueError("Missing or changed pinned archive: " + record["id"])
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
        common = ["-G", "Unix Makefiles", "-DCMAKE_SYSTEM_NAME=iOS",
                  "-DCMAKE_OSX_SYSROOT=" + str(sdk), "-DCMAKE_OSX_ARCHITECTURES=arm64",
                  "-DCMAKE_OSX_DEPLOYMENT_TARGET=17.0", "-DCMAKE_BUILD_TYPE=Release",
                  "-DCMAKE_C_COMPILER=" + capture(["xcrun", "--find", "clang"]),
                  "-DCMAKE_CXX_COMPILER=" + capture(["xcrun", "--find", "clang++"]),
                  "-DCMAKE_C_FLAGS=-fapplication-extension", "-DCMAKE_CXX_FLAGS=-fapplication-extension",
                  "-DCMAKE_POSITION_INDEPENDENT_CODE=ON", "-DCMAKE_MACOSX_BUNDLE=OFF", "-DCMAKE_POLICY_VERSION_MINIMUM=3.5",
                  "-DCMAKE_POLICY_DEFAULT_CMP0167=OLD", "-DCMAKE_SKIP_RPATH=ON",
                  "-DCMAKE_PREFIX_PATH=" + str(output), "-DCMAKE_INSTALL_PREFIX=" + str(output),
                  "-DCMAKE_FIND_ROOT_PATH=" + str(output) + ";" + str(sdk),
                  "-DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY", "-DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY",
                  "-DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER", "-DBUILD_SHARED_LIBS=OFF", "-DBUILD_TESTING=OFF"]

        def build(component, target, options):
            directory = work / "build" / component
            directory.mkdir(parents=True, exist_ok=True)
            for stage, command in (("configure", ["cmake", "-S", sources[component], "-B", directory, *common, *options]),
                                   ("build", ["cmake", "--build", directory, "--target", target, "--parallel", str(args.jobs)])):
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
        archives = list(marisa.rglob("libmarisa.a"))
        if len(archives) != 1:
            raise ValueError("Expected one marisa archive")
        shutil.copyfile(archives[0], output / "lib/libmarisa.a")
        shutil.copytree(sources["marisa"] / "include", output / "include", dirs_exist_ok=True)
        opencc = build("opencc", "libopencc", ["-DENABLE_GTEST=OFF", "-DENABLE_BENCHMARK=OFF",
                       "-DBUILD_OPENCC_JIEBA_PLUGIN=OFF", "-DBUILD_PYTHON=OFF", "-DBUILD_DOCUMENTATION=OFF"])
        shutil.copyfile(opencc / "src/libopencc.a", output / "lib/libopencc.a")
        headers = output / "include/opencc"
        headers.mkdir(exist_ok=True)
        for header in [*(sources["opencc"] / "src").glob("*.hpp"), sources["opencc"] / "src/opencc.h", opencc / "src/Opencc_Export.h"]:
            shutil.copyfile(header, headers / header.name)
        rime = build("librime", "rime-static", ["-DBUILD_STATIC=ON", "-DBUILD_TEST=OFF", "-DBUILD_DATA=OFF",
                     "-DBUILD_SAMPLE=OFF", "-DENABLE_LOGGING=OFF", "-DENABLE_EXTERNAL_PLUGINS=OFF",
                     "-DBoost_NO_BOOST_CMAKE=ON", "-DBoost_NO_SYSTEM_PATHS=ON",
                     "-DBOOST_ROOT=" + str(sources["boost"]), "-DBoost_INCLUDE_DIR=" + str(sources["boost"]),
                     "-DCMAKE_PROJECT_INCLUDE=" + str(ROOT / "ios/native/rime_options.cmake")])
        shutil.copyfile(rime / "lib/librime.a", output / "lib/librime.a")
        for header in (sources["librime"] / "src").glob("*.h"):
            if not header.name.endswith("_impl.h"):
                shutil.copyfile(header, output / "include" / header.name)
        for component, source in sources.items():
            for path in source.rglob("*"):
                if path.is_file() and any(t in path.name.upper() for t in ("LICENSE", "COPYING", "NOTICE", "COPYRIGHT")):
                    dest = output / "notices" / component / path.relative_to(source)
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(path, dest)
        report = dict(identity, sources=records, configuration={"logging": False, "external_plugins": False,
                      "ice": False, "static": True, "application_extension": True},
                      libraries={p.name: sha(p) for p in sorted((output / "lib").glob("*.a"))},
                      builder_sha256=sha(Path(__file__)), cmake_adaptation_sha256=sha(ROOT / "ios/native/rime_options.cmake"),
                      redistribution_review="Pending", device_verification="Pending")
        (output / "native-report.json").write_text(json.dumps(report, indent=2) + "\n")
        print("Built iOS Rime prefix:", output)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, "iOS native build failed: " + str(error) + "; inspect retained component logs\n")


if __name__ == "__main__":
    main()
