#!/usr/bin/env python3
"""Build, verify, install and launch Inkora on one authorized Android device.

--check never builds or installs; --build-only never invokes adb. No downloads,
uninstall, data clearing, keyboard enabling/selection or settings writes occur.
"""
from __future__ import annotations

import argparse
import datetime as dt
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

from build_android import sha, source_paths

ROOT = Path(__file__).resolve().parent.parent
PACKAGE = "dev.inkora.android"
ACTIVITY = PACKAGE + "/.SetupActivity"


def run(command, log=None, timeout=None, env=None):
    try:
        result = subprocess.run(list(map(str, command)), cwd=ROOT, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout, env=env)
    except subprocess.TimeoutExpired as error:
        if log:
            output = error.stdout or b""
            log.write_text(output.decode(errors="replace") if isinstance(output, bytes) else output)
        raise
    if log:
        log.write_text(result.stdout)
    if result.returncode:
        raise ValueError(f"Command failed ({result.returncode}): {command[0]}; " +
                         (f"see {log}" if log else result.stdout.strip()))
    return result.stdout


def required(path):
    if path is None or not Path(path).is_file():
        raise ValueError("Missing prerequisite: " + str(path))
    return Path(path).resolve()


def newest(directory, pattern):
    matches = [p for p in directory.glob(pattern) if re.fullmatch(r"\d+(?:\.\d+)*", p.name)]
    return max(matches, key=lambda p: tuple(map(int, p.name.split("."))), default=None)


def toolchain(args):
    prefix = args.native_prefix.resolve()
    native = prefix / "native-report.json"
    saved_ndk = Path(json.loads(native.read_text())["ndk"]) if native.is_file() else None
    candidates = [args.sdk, Path(os.environ["ANDROID_HOME"]) if os.environ.get("ANDROID_HOME") else None,
                  Path(os.environ["ANDROID_SDK_ROOT"]) if os.environ.get("ANDROID_SDK_ROOT") else None,
                  saved_ndk.parent.parent if saved_ndk else None,
                  Path.home() / "Library/Android/sdk", Path.home() / "Android/Sdk"]
    sdk = next((p.resolve() for p in candidates if p and p.is_dir()), None)
    if sdk is None or args.sdk and sdk != args.sdk.resolve():
        raise ValueError("Provide --sdk or INKORA_ANDROID_SDK / ANDROID_HOME for an existing Android SDK")
    ndk = args.ndk or (saved_ndk if saved_ndk and saved_ndk.is_relative_to(sdk) else None) or newest(sdk / "ndk", "*")
    if ndk is None:
        raise ValueError("Provide --ndk or INKORA_ANDROID_NDK for an existing Android NDK")
    ndk = ndk.resolve()
    required(ndk / "build/cmake/android.toolchain.cmake")
    required(ndk / "source.properties")
    hosts = list((ndk / "toolchains/llvm/prebuilt").glob("*/sysroot"))
    if len(hosts) != 1:
        raise ValueError("Expected exactly one host-specific NDK sysroot")
    java = (args.java_home or (sdk / "openjdk" if (sdk / "openjdk/bin/javac").is_file()
            else Path(os.environ.get("JAVA_HOME", "missing-jdk")))).resolve()
    for name in ("java", "javac", "keytool"):
        required(java / "bin" / name)
    versions = [p for p in (sdk / "platforms").glob("android-*")
                if re.fullmatch(r"android-\d+(?:-ext\d+)?", p.name) and (p / "android.jar").is_file()]
    platform = args.platform or (max(versions, key=lambda p: tuple(map(int, re.findall(r"\d+", p.name)))).name if versions else None)
    if not platform or not re.fullmatch(r"android-\d+(?:-ext\d+)?", platform):
        raise ValueError("Provide an installed --platform, such as android-36")
    required(sdk / "platforms" / platform / "android.jar")
    latest = newest(sdk / "build-tools", "*")
    version = args.build_tools or (latest.name if latest else None)
    if not version or not re.fullmatch(r"\d+(?:\.\d+)*", version):
        raise ValueError("Provide an installed --build-tools version")
    tools = sdk / "build-tools" / version
    for name in ("aapt2", "zipalign"):
        required(tools / name)
    signer = [str(tools / "apksigner")] if (tools / "apksigner").is_file() else [str(java / "bin/java"), "-jar", str(required(tools / "lib/apksigner.jar"))]
    if not (tools / "d8").is_file():
        required(tools / "lib/d8.jar")
    return dict(sdk=sdk, ndk=ndk, java=java, platform=platform, build_tools=version,
                tools=tools, signer=signer, sysroot=hosts[0], prefix=prefix)


def choose_device(output, wanted=None):
    devices = []
    for line in output.splitlines():
        fields = line.split()
        if len(fields) < 2 or line.startswith(("List of devices", "*")):
            continue
        serial, state = fields[:2]
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.:-]*", serial):
            continue
        if serial.startswith("emulator-"):
            continue
        devices.append(dict(serial=serial, state=state))
    matches = [d for d in devices if d["serial"] == wanted] if wanted else [d for d in devices if d["state"] == "device"]
    if len(matches) != 1:
        raise ValueError("Connect/unlock one Android phone and authorize USB debugging, or select --device SERIAL; "
                         "eligible matches: " + str(len(matches)))
    device = matches[0]
    if device["state"] != "device":
        raise ValueError("Device is " + device["state"] + "; unlock it and authorize USB debugging on the phone")
    return device


def discover_device(adb, wanted):
    device = choose_device(run([adb, "devices", "-l"], timeout=30), wanted)
    def prop(name):
        return run([adb, "-s", device["serial"], "shell", "getprop", name], timeout=30).strip()
    api, abis, emulator = prop("ro.build.version.sdk"), prop("ro.product.cpu.abilist"), prop("ro.kernel.qemu")
    if not api.isdigit() or int(api) < 29:
        raise ValueError("Inkora requires Android 10 / API 29 or later")
    if "arm64-v8a" not in abis.split(","):
        raise ValueError("Inkora requires a device supporting arm64-v8a")
    if emulator == "1":
        raise ValueError("This command targets a physical Android phone, not an emulator")
    return dict(device, api=int(api), abis=abis.split(","))


def verify_native(tc):
    prefix = tc["prefix"]
    report = json.loads((prefix / "native-report.json").read_text())
    expected = {"manifest_sha256": sha(ROOT / "android/native/sources.json"), "ndk": str(tc["ndk"]),
        "ndk_properties": (tc["ndk"] / "source.properties").read_text(), "abi": "arm64-v8a", "minimum_api": 29,
        "builder_sha256": sha(ROOT / "tools/build_android_native.py"),
        "cmake_adaptation_sha256": sha(ROOT / "android/native/rime_options.cmake")}
    if any(report.get(k) != v for k, v in expected.items()):
        raise ValueError("Native build inputs differ; rebuild with tools/build_android_native.py using the selected NDK")
    if set(report["libraries"]) != {"librime.so", "libc++_shared.so"}:
        raise ValueError("Unexpected Android native library set")
    for name, digest in report["libraries"].items():
        if sha(prefix / "lib" / name) != digest:
            raise ValueError("Native library differs from its build report: " + name)


def build(args, tc, work):
    if args.skip_build:
        if args.apk:
            return args.apk.absolute()
        pointer = json.loads((ROOT / "zig-out/android-dist/latest-build.json").read_text())
        return Path(pointer["apk"])
    if run(["zig", "version"], work / "zig-version.log", timeout=30).strip() != "0.17.1":
        raise ValueError("Inkora requires Zig 0.17.1")
    if not (tc["prefix"] / "native-report.json").is_file():
        print("Building pinned native dependencies from the local archive cache...", flush=True)
        run([sys.executable, ROOT / "tools/build_android_native.py", "--ndk", tc["ndk"],
             "--source-cache", args.source_cache, "--output", tc["prefix"]], work / "native-build.log")
    verify_native(tc)
    core = ROOT / "zig-out/android-native"
    print("Building the Safe arm64 core and signed debug APK...", flush=True)
    run(["zig", "build", "mobile-core", "-Dtarget=aarch64-linux-android.29", "-Doptimize=safe",
         "-Dandroid-sysroot=" + str(tc["sysroot"]), "-Drime-prefix=" + str(tc["prefix"]),
         "--prefix", core, "--summary", "all"], work / "core-build.log")
    apk = work / "Inkora-debug.apk"
    run([sys.executable, ROOT / "tools/build_android.py", "--sdk", tc["sdk"], "--ndk", tc["ndk"],
         "--java-home", tc["java"], "--platform", tc["platform"], "--build-tools", tc["build_tools"],
         "--native-dir", tc["prefix"] / "lib", "--core-library", core / "lib/libinkora_mobile.so",
         "--output", apk], work / "apk-build.log")
    return apk


def verify_apk(apk, tc, work):
    if apk.is_symlink():
        raise ValueError("Refusing a symlink APK")
    report = json.loads(apk.with_suffix(".json").read_text())
    if report.get("format") != 2 or report.get("kind") != "Inkora Android debug APK" or report.get("apk_sha256") != sha(apk):
        raise ValueError("APK/report differs or is outdated; rebuild without --install-only")
    inventory = {str(p.relative_to(ROOT)): p for p in source_paths()}
    if set(report.get("source_sha256", {})) != set(inventory):
        raise ValueError("Source inventory differs; rebuild without --install-only")
    for name, path in inventory.items():
        if sha(path) != report["source_sha256"][name]:
            raise ValueError("Source hash differs: " + name + "; rebuild without --install-only")
    env = dict(os.environ, JAVA_HOME=str(tc["java"]), PATH=str(tc["java"] / "bin") + os.pathsep + os.environ.get("PATH", ""))
    run([*tc["signer"], "verify", "--verbose", "--print-certs", apk], work / "signature.log", timeout=60, env=env)
    run([tc["tools"] / "zipalign", "-c", "16384", apk], work / "alignment.log", timeout=60)
    badging = run([tc["tools"] / "aapt2", "dump", "badging", apk], work / "metadata.log", timeout=60)
    source = ET.parse(ROOT / "android/AndroidManifest.xml").getroot()
    android = "{http://schemas.android.com/apk/res/android}"
    package = re.search(r"^package: name='([^']+)' versionCode='([^']+)'", badging, re.M)
    if not package or package.groups() != (PACKAGE, source.attrib[android + "versionCode"]):
        raise ValueError("APK package/version does not match Inkora")
    for pattern in (r"^sdkVersion:'29'$", r"^targetSdkVersion:'36'$", r"^native-code: 'arm64-v8a'\s*$",
                    r"^launchable-activity: name='dev\.inkora\.android\.SetupActivity'"):
        if not re.search(pattern, badging, re.M):
            raise ValueError("APK platform/ABI/launcher metadata differs")
    return report


def write_report(work, report):
    (work / "release-report.json").write_text(json.dumps(report, indent=2) + "\n")


def install(adb, device, apk, work, report, launch):
    serial = device["serial"]
    report["installation_status"] = "Attempted; not yet confirmed"
    write_report(work, report)
    output = run([adb, "-s", serial, "install", "-r", apk], work / "install.log", timeout=180)
    if not re.search(r"^Success\s*$", output, re.M):
        raise ValueError("Installation did not report Success; inspect install.log")
    report["installed"] = True
    report["installation_status"] = "Confirmed by adb install Success"
    write_report(work, report)
    path = run([adb, "-s", serial, "shell", "pm", "path", PACKAGE], work / "installed-path.log", timeout=30)
    if not re.search(r"^package:/.*\.apk\s*$", path, re.M):
        raise ValueError("Install succeeded but the package query failed; inspect installed-path.log")
    if launch:
        output = run([adb, "-s", serial, "shell", "am", "start", "-W", "-n", ACTIVITY], work / "launch.log", timeout=60)
        if not re.search(r"^Status: ok\s*$", output, re.M) or re.search(r"^Error", output, re.M):
            raise ValueError("App installed but launcher did not report success; inspect launch.log")
        report["launched"] = True
    write_report(work, report)


def parser():
    result = argparse.ArgumentParser(description=__doc__)
    mode = result.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="Inspect tools/device without building, installing or launching")
    mode.add_argument("--build-only", action="store_true", help="Build/verify APK without invoking adb")
    mode.add_argument("--install-only", "--skip-build", dest="skip_build", action="store_true", help="Reuse a current source/hash-verified APK")
    result.add_argument("--device", default=os.environ.get("INKORA_ANDROID_DEVICE", os.environ.get("ANDROID_SERIAL")), help="Exact adb serial; required for multiple authorized phones")
    result.add_argument("--sdk", type=Path, default=os.environ.get("INKORA_ANDROID_SDK"))
    result.add_argument("--ndk", type=Path, default=os.environ.get("INKORA_ANDROID_NDK"))
    result.add_argument("--java-home", type=Path, default=os.environ.get("INKORA_ANDROID_JAVA_HOME"))
    result.add_argument("--platform", default=os.environ.get("INKORA_ANDROID_PLATFORM"))
    result.add_argument("--build-tools", default=os.environ.get("INKORA_ANDROID_BUILD_TOOLS"))
    result.add_argument("--native-prefix", type=Path, default=ROOT / "zig-out/android-rime")
    result.add_argument("--source-cache", type=Path, default=ROOT / ".zig-cache/android-source-archives")
    result.add_argument("--apk", type=Path, help="Existing APK with its adjacent .json report; requires --install-only")
    result.add_argument("--no-launch", action="store_true", help="Install without opening Inkora setup")
    return result


def main(argv=None):
    args = parser().parse_args(argv)
    work = report = lock = None
    try:
        if args.apk and not args.skip_build:
            raise ValueError("--apk requires --install-only")
        tc = toolchain(args)
        adb = device = None
        if not args.build_only:
            adb = required(tc["sdk"] / "platform-tools/adb")
            device = discover_device(adb, args.device)
            print(f"Device: {device['serial']} (API {device['api']}, arm64-v8a)", flush=True)
        if args.check:
            print("PASS: SDK/NDK/JDK and authorized compatible phone; no build/install/launch")
            return 0
        (ROOT / ".zig-cache").mkdir(exist_ok=True)
        lock = (ROOT / ".zig-cache/android-release.lock").open("a+")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("Another Android deployment owns this workspace")
        output = ROOT / "zig-out/android-dist"
        identity = {"format": 1, "kind": "Inkora Android local deployment"}
        marker = output / ".inkora-android-dist.json"
        if output.exists():
            if output.is_symlink() or not marker.is_file() or json.loads(marker.read_text()) != identity:
                raise ValueError("Refusing unmarked Android distribution output")
        else:
            output.mkdir(parents=True)
            marker.write_text(json.dumps(identity) + "\n")
        work = Path(tempfile.mkdtemp(prefix=dt.datetime.now().strftime("%Y%m%d-%H%M%S-"), dir=output))
        apk = build(args, tc, work)
        if args.skip_build:
            if apk.is_symlink() or apk.with_suffix(".json").is_symlink():
                raise ValueError("Refusing a symlink APK/report")
            staged = work / "Inkora-debug.apk"
            shutil.copyfile(apk, staged)
            shutil.copyfile(apk.with_suffix(".json"), staged.with_suffix(".json"))
            apk = staged
        built = verify_apk(apk, tc, work)
        report = {"format": 1, "kind": identity["kind"], "apk": str(apk), "apk_sha256": sha(apk),
            "source_sha256": built["source_sha256"], "device": device, "installed": False, "launched": False,
            "installation_status": "Not attempted",
            "keyboard_enabled": "Manual; never automated", "manual_acceptance": "Pending",
            "automation_sha256": {str(p.relative_to(ROOT)): sha(p) for p in
                (ROOT / "tools/android_release.py", ROOT / "scripts/deploy_android_device.sh")}}
        write_report(work, report)
        if not args.skip_build:
            pointer = output / "latest-build.json"
            temp = output / "latest-build.tmp"
            temp.write_text(json.dumps({"apk": str(apk)}) + "\n")
            temp.replace(pointer)
        if not args.build_only:
            install(adb, device, apk, work, report, not args.no_launch)
        print("PASS: " + str(apk))
        print("Report: " + str(work / "release-report.json"))
        print("Prepare the dictionary, enable and select Inkora manually in its setup App")
        return 0
    except (OSError, ValueError, KeyError, ET.ParseError, subprocess.SubprocessError) as error:
        if work and report:
            report["error"] = str(error)
            write_report(work, report)
        print("Android deployment failed: " + str(error), file=sys.stderr)
        if work:
            print("Retained products/logs: " + str(work), file=sys.stderr)
        return 1
    finally:
        if lock:
            lock.close()


if __name__ == "__main__":
    sys.exit(main())
