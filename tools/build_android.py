#!/usr/bin/env python3
"""Compile Android Java or package a local debug APK using an already prepared SDK.

No downloads, license acceptance, adb, input-source installation or settings writes.
The native directory must contain the arm64 mobile core and its complete Rime
dependency closure. Building that closure is a separate, explicit prerequisite.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import zipfile
from android_profile import SOURCES, stage

ROOT = Path(__file__).resolve().parent.parent
SYSTEM_LIBS = {"libc.so", "libm.so", "libdl.so", "liblog.so", "libandroid.so"}


def source_paths():
    """Include additions as well as changed bytes when reusing an APK."""
    paths = [ROOT / name for name in (
        "build.zig", "build.zig.zon", "include/inkora_mobile.h",
        "tools/build_android.py", "tools/build_android_native.py", "tools/android_profile.py",
        "LICENSE", "THIRD_PARTY_NOTICES.md", "dependencies.lock.json")]
    paths += list((ROOT / "android").rglob("*"))
    paths += [p for p in (ROOT / "src").rglob("*") if p.suffix in (".zig", ".c", ".h")]
    paths += list((ROOT / "third_party/licenses").rglob("*"))
    paths += list(SOURCES.values())
    return sorted({p for p in paths if p.is_file()})


def run(command, **kwargs):
    return subprocess.run(list(map(str, command)), check=True, **kwargs)


def required(path):
    path = Path(path).resolve()
    if not path.is_file():
        raise ValueError("Missing prerequisite: " + str(path))
    return path


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def native_libraries(directory, readelf, core=None):
    libraries = {path.name: path.resolve() for path in directory.glob("*.so")}
    if core is not None:
        core = required(core)
        if core.name != "libinkora_mobile.so" or core.name in libraries:
            raise ValueError("Provide exactly one libinkora_mobile.so, in native-dir or via --core-library")
        libraries[core.name] = core
    if not {"libinkora_mobile.so", "librime.so"} <= libraries.keys():
        raise ValueError("Native directory requires libinkora_mobile.so and librime.so")
    for name, path in libraries.items():
        if not re.fullmatch(r"lib[A-Za-z0-9_+.-]+\.so", name):
            raise ValueError("Unexpected native library name")
        data = path.read_bytes()
        if len(data) < 64 or data[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<HH", data, 16) != (3, 183):
            raise ValueError(name + " must be an arm64 little-endian ELF shared library")
        offset = struct.unpack_from("<Q", data, 32)[0]
        stride, count = struct.unpack_from("<HH", data, 54)
        if stride != 56 or count == 0 or offset + count * stride > len(data):
            raise ValueError(name + " has invalid program headers")
        loads = [struct.unpack_from("<IIQQQQQQ", data, offset + i * stride) for i in range(count)]
        if not any(p[0] == 1 for p in loads) or any(p[0] == 1 and p[7] < 16384 for p in loads):
            raise ValueError(name + " needs 16 KiB-aligned load segments")
        dynamic = run([readelf, "--dynamic", path], capture_output=True, text=True).stdout
        needed = re.findall(r"\(NEEDED\).*?\[([^]]+)\]", dynamic)
        missing = set(needed) - libraries.keys() - SYSTEM_LIBS
        if missing:
            raise ValueError(name + " has missing packaged dependencies: " + ", ".join(sorted(missing)))
        if re.search(r"\((?:RPATH|RUNPATH)\)", dynamic):
            raise ValueError(name + " must not embed a development library search path")
    symbols = run([readelf, "--dyn-syms", "--wide", libraries["libinkora_mobile.so"]], capture_output=True, text=True).stdout
    for method in ("open", "close", "clientOpen", "clientClose", "apply"):
        if not re.search(r"GLOBAL\s+DEFAULT\s+\d+\s+Java_dev_inkora_android_NativeEngine_" + method + r"(?:\s|$)", symbols):
            raise ValueError("Mobile core is missing an exported JNI entry point")
    return libraries


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check-only", action="store_true", help="Java type check only; accepts an AOSP reference jar")
    parser.add_argument("--android-jar", type=Path)
    parser.add_argument("--sdk", type=Path, help="Previously prepared, licensed Android SDK")
    parser.add_argument("--build-tools", default="36.0.0")
    parser.add_argument("--platform", default="android-36", help="Installed SDK platform directory; target API remains 36")
    parser.add_argument("--ndk", type=Path, help="Previously prepared NDK, for ELF inspection")
    parser.add_argument("--native-dir", type=Path)
    parser.add_argument("--core-library", type=Path, help="Separately cross-built libinkora_mobile.so")
    parser.add_argument("--java-home", type=Path)
    parser.add_argument("--output", type=Path, default=ROOT / "zig-out/android/Inkora-debug.apk")
    args = parser.parse_args()
    try:
        java = (args.java_home or Path(os.environ.get("JAVA_HOME", ""))).resolve()
        javac = required(java / "bin/javac")
        if args.check_only and not args.android_jar and not args.sdk:
            raise ValueError("Java checking requires --android-jar or --sdk; no tools are downloaded")
        if not args.check_only and (not args.sdk or not args.ndk or not args.native_dir):
            raise ValueError("APK requires --sdk, --ndk and --native-dir; no tools are downloaded")
        if Path(args.platform).name != args.platform or not args.platform.startswith("android-"):
            raise ValueError("Expected an installed Android platform directory name")
        jar = required(args.android_jar if args.check_only and args.android_jar else
                       (args.sdk / "platforms" / args.platform / "android.jar" if args.sdk else "missing-android-jar"))
        tools = None
        if not args.check_only:
            if args.android_jar:
                raise ValueError("APK compilation uses the supplied SDK platform, not a reference jar")
            tools = args.sdk.resolve() / "build-tools" / args.build_tools
            for name in ("aapt2", "zipalign"):
                required(tools / name)
            d8 = ([required(tools / "d8")] if (tools / "d8").is_file() else
                  [required(java / "bin/java"), "-cp", required(tools / "lib/d8.jar"), "com.android.tools.r8.D8"])
            signer = ([required(tools / "apksigner")] if (tools / "apksigner").is_file() else
                      [required(java / "bin/java"), "-jar", required(tools / "lib/apksigner.jar")])
            candidates = list((args.ndk / "toolchains/llvm/prebuilt").glob("*/bin/llvm-readelf"))
            if len(candidates) != 1:
                raise ValueError("Provide one host-specific NDK toolchain")
            libraries = native_libraries(args.native_dir, required(candidates[0]), args.core_library)
            strip = required(candidates[0].parent / "llvm-strip")
            required(java / "bin/keytool")
            required(java / "bin/java")
        cache = ROOT / ".zig-cache"
        cache.mkdir(exist_ok=True)
        work = Path(tempfile.mkdtemp(prefix="android-build-", dir=cache))
        classes = work / "classes"
        classes.mkdir()
        # android-all contains internal annotations absent from SDK stubs. Ignore
        # dependency annotation warnings while retaining source/unchecked checks.
        # SDK stubs omit LambdaMetafactory's compiler-only entry point, and some
        # prepared JDKs omit ct.sym. Use Java 8 bytecode with the host bootstrap
        # for SDK compilation; the separate host gate also compiles on JDK 8.
        # Framework-only reference jars use the full diagnostic JDK's release 8.
        with zipfile.ZipFile(jar) as reference:
            android_boot = "java/lang/Object.class" in reference.namelist()
        language = (["-source", "8", "-target", "8"] if android_boot else ["--release", "8"])
        run([javac, *language, "-Xlint:deprecation,unchecked,-options", "-encoding", "UTF-8",
             "-classpath", jar, "-d", classes, *sorted((ROOT / "android/src").rglob("*.java"))])
        report = {"format": 2, "scope": "Java type check; no APK or device transport", "framework_sha256": sha(jar),
                  "source_sha256": {str(p.relative_to(ROOT)): sha(p) for p in source_paths()}}
        if args.check_only:
            (work / "report.json").write_text(json.dumps(report, indent=2) + "\n")
            print("PASS: Android service, keyboard and setup Java compiled; APK/device verification pending")
            return
        assets = work / "assets"
        assets.mkdir()
        manifest = stage(assets / "bootstrap")
        (assets / "bootstrap.sha256").write_text(manifest, encoding="ascii")
        shutil.copytree(ROOT / "third_party/licenses", assets / "notices")
        for name in ("LICENSE", "THIRD_PARTY_NOTICES.md", "dependencies.lock.json"):
            shutil.copyfile(ROOT / name, assets / "notices" / name)
        native_materials = args.native_dir.resolve().parent
        if not (native_materials / "native-report.json").is_file() or not (native_materials / "notices").is_dir():
            raise ValueError("Native prefix must include its build report and retained source notices")
        native_report = json.loads((native_materials / "native-report.json").read_text())
        for name in ("librime.so", "libc++_shared.so"):
            if native_report["libraries"].get(name) != sha(libraries[name]):
                raise ValueError("Native library differs from its build report")
        shutil.copytree(native_materials / "notices", assets / "notices/android-native")
        shutil.copyfile(native_materials / "native-report.json", assets / "notices/android-native-build.json")
        packaged_dir = work / "native"
        packaged_dir.mkdir()
        for name, path in libraries.items():
            # Keep original symbol-bearing files in the build prefix. Only the
            # staged APK copies lose debug/static symbols; JNI exports remain.
            run([strip, "--strip-unneeded", "-o", packaged_dir / name, path])
        packaged_libraries = native_libraries(packaged_dir, required(candidates[0]))
        resources = work / "res.zip"
        run([tools / "aapt2", "compile", "--dir", ROOT / "android/res", "-o", resources])
        base = work / "base.apk"
        run([tools / "aapt2", "link", "-I", jar, "--min-sdk-version", "29", "--target-sdk-version", "36",
             "--debug-mode", "--manifest", ROOT / "android/AndroidManifest.xml", "-A", assets, "-o", base, resources])
        dex = work / "dex"
        dex.mkdir()
        environment = dict(os.environ, JAVA_HOME=str(java), PATH=str(java / "bin") + os.pathsep + os.environ.get("PATH", ""))
        run([*d8, "--min-api", "29", "--lib", jar, "--output", dex, *sorted(classes.rglob("*.class"))], env=environment)
        unsigned = work / "unsigned.apk"
        shutil.copyfile(base, unsigned)
        with zipfile.ZipFile(unsigned, "a", compression=zipfile.ZIP_STORED) as apk:
            for path in sorted(dex.glob("*.dex")):
                apk.write(path, path.name)
            for name, path in sorted(packaged_libraries.items()):
                apk.write(path, "lib/arm64-v8a/" + name)
        aligned = work / "aligned.apk"
        # Older prepared SDKs lack -P. Aligning every uncompressed entry to
        # 16 KiB also aligns all stored .so files without weakening this gate.
        run([tools / "zipalign", "-f", "16384", unsigned, aligned])
        key = cache / "android-debug.keystore"
        if not key.exists():
            run([java / "bin/keytool", "-genkeypair", "-keyalg", "RSA", "-keysize", "2048", "-validity", "3650",
                 "-alias", "androiddebugkey", "-storepass", "android", "-keypass", "android",
                 "-dname", "CN=Inkora Local Debug", "-keystore", key])
        args.output.parent.mkdir(parents=True, exist_ok=True)
        run([*signer, "sign", "--ks", key, "--ks-key-alias", "androiddebugkey", "--ks-pass", "pass:android",
             "--out", args.output, aligned], env=environment)
        run([*signer, "verify", "--verbose", args.output], env=environment)
        run([tools / "zipalign", "-c", "16384", args.output])
        with zipfile.ZipFile(args.output) as apk, args.output.open("rb") as stream:
            for entry in apk.infolist():
                if entry.filename.startswith("lib/") and entry.filename.endswith(".so"):
                    stream.seek(entry.header_offset + 26)
                    names, extras = struct.unpack("<HH", stream.read(4))
                    offset = entry.header_offset + 30 + names + extras
                    if entry.compress_type != zipfile.ZIP_STORED or offset % 16384:
                        raise ValueError("APK native entry is not stored at 16 KiB alignment")
        report.update(kind="Inkora Android debug APK", scope="Local debug APK built; not installed or device verified", apk_sha256=sha(args.output),
                      compile_platform=args.platform, target_api=36, minimum_api=29, alignment_bytes=16384,
                      native_sha256={name: sha(path) for name, path in sorted(packaged_libraries.items())},
                      native_unstripped_sha256={name: sha(path) for name, path in sorted(libraries.items())})
        args.output.with_suffix(".json").write_text(json.dumps(report, indent=2) + "\n")
        print("Built local debug APK:", args.output)
    except (ValueError, OSError, subprocess.CalledProcessError) as failure:
        parser.exit(1, "Android build failed: " + str(failure) + "\n")


if __name__ == "__main__":
    main()
