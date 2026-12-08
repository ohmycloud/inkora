#!/usr/bin/env python3
"""Build an unsigned host App and embedded offline keyboard extension.

Uses installed SDKs and previously built, verified native archives. Never installs
an app/keyboard, accepts a license, changes settings, downloads, or provisions.
"""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import time
from ios_zig_lib import overlay
from prepare_ios_profile import prepare

ROOT = Path(__file__).resolve().parent.parent
LIBRARIES = {"librime.a", "libyaml-cpp.a", "libleveldb.a", "libmarisa.a", "libopencc.a"}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def capture(command):
    return subprocess.check_output(list(map(str, command)), text=True).strip()


def run(command, log):
    with log.open("w") as stream:
        subprocess.run(list(map(str, command)), stdout=stream, stderr=subprocess.STDOUT, check=True)


def source_paths():
    """Inventory current build inputs, including additions since an earlier build."""
    paths = [ROOT / name for name in ("build.zig", "build.zig.zon", "include/inkora_mobile.h",
        "tools/build_ios.py", "tools/build_ios_native.py", "tools/generate_ios_project.py",
        "tools/ios_zig_lib.py", "tools/prepare_ios_profile.py", "tools/android_profile.py",
        "android/native/sources.json")]
    paths += list((ROOT / "ios").rglob("*"))
    paths += [p for p in (ROOT / "src").rglob("*") if p.suffix in (".zig", ".c", ".h")]
    paths += list((ROOT / "resources/schemas").rglob("*"))
    return sorted(p for p in paths if p.is_file() and "xcuserdata" not in p.parts
                  and not p.name.endswith(".xcuserstate"))


def verify_native(prefix, sdk):
    report = json.loads((prefix / "native-report.json").read_text())
    if report["sdk"] != sdk or set(report["libraries"]) != LIBRARIES or report["manifest_sha256"] != sha(ROOT / "android/native/sources.json"):
        raise ValueError("Native prefix SDK/library set differs")
    if report["builder_sha256"] != sha(ROOT / "tools/build_ios_native.py") or report["cmake_adaptation_sha256"] != sha(ROOT / "ios/native/rime_options.cmake"):
        raise ValueError("Native prefix must be rebuilt for current build instructions")
    expected = "7" if sdk == "iphonesimulator" else "2"
    for name, expected_hash in report["libraries"].items():
        path = prefix / "lib" / name
        if sha(path) != expected_hash:
            raise ValueError("Native archive differs from its build report: " + name)
        headers = capture(["xcrun", "otool", "-l", path])
        platforms = set(re.findall(r"^\s*platform\s+(\S+)", headers, re.M))
        if platforms != {expected}:
            raise ValueError("Archive contains missing/wrong platform metadata: " + name + " " + str(platforms))
    return report


def verify_app(app, sdk):
    extension = app / "PlugIns/InkoraKeyboard.appex"
    host_info = plistlib.loads((app / "Info.plist").read_bytes())
    info = plistlib.loads((extension / "Info.plist").read_bytes())
    if host_info["CFBundleIdentifier"] != "dev.inkora.ios" or info["CFBundleIdentifier"] != "dev.inkora.ios.keyboard":
        raise ValueError("Unexpected App/extension identities")
    config = info["NSExtension"]
    if config["NSExtensionPointIdentifier"] != "com.apple.keyboard-service" or config["NSExtensionAttributes"]["RequestsOpenAccess"] is not False:
        raise ValueError("Keyboard extension privacy metadata differs")
    if list(app.rglob("*.dylib")) or (app / "embedded.mobileprovision").exists():
        raise ValueError("Unsigned static prototype must not contain private dylibs/provisioning")
    expected = "IOSSIMULATOR" if sdk == "iphonesimulator" else "IOS"
    for binary in [app / "Inkora", extension / "InkoraKeyboard"]:
        if capture(["xcrun", "lipo", "-archs", binary]) != "arm64":
            raise ValueError("Expected an arm64 executable")
        commands = capture(["xcrun", "vtool", "-show-build", binary])
        if not re.search(r"platform\s+" + expected + r"\b", commands) or not re.search(r"minos\s+17\.0\b", commands):
            raise ValueError("Executable platform/deployment metadata differs")
        dependencies = capture(["xcrun", "otool", "-L", binary]).splitlines()[1:]
        for dependency in dependencies:
            path = dependency.strip().split(" (", 1)[0]
            if not path.startswith(("/System/Library/", "/usr/lib/")):
                raise ValueError("Non-system runtime dependency: " + path)
    profile = extension / "Bootstrap"
    manifest = json.loads((profile / "profile.json").read_text())
    if {str(p.relative_to(profile)) for p in profile.rglob("*") if p.is_file()} != set(manifest["files"]) | {"profile.json"}:
        raise ValueError("Bundled profile contains unexpected files")
    for name, digest in manifest["files"].items():
        if sha(profile / name) != digest:
            raise ValueError("Bundled compiled profile hash differs")
    if not (extension / "Notices/native/native-report.json").is_file():
        raise ValueError("Native provenance/notices are missing")
    return info


def publish_resources(resources, sdk):
    """Retain old build resources; make the current ones discoverable by Xcode."""
    output = ROOT / ("zig-out/ios-resources-" + sdk)
    marker = output / ".inkora-ios-resources.json"
    identity = {"format": 1, "kind": "Inkora build-time resources", "sdk": sdk}
    if output.exists():
        if not marker.is_file() or json.loads(marker.read_text()) != identity:
            raise ValueError("Refusing unmarked/different resource output")
    else:
        output.mkdir()
        marker.write_text(json.dumps(identity) + "\n")
    content = output / "Content"
    if content.exists(): content.rename(output / ("Content.previous-" + str(time.time_ns())))
    content.mkdir()
    for name in ("Bootstrap", "Notices"):
        shutil.copytree(resources / name, content / name)
    return content


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk", choices=("iphoneos", "iphonesimulator"), default="iphonesimulator")
    parser.add_argument("--native-prefix", type=Path)
    parser.add_argument("--host-core", type=Path)
    args = parser.parse_args()
    work = Path(tempfile.mkdtemp(prefix="ios-build-", dir=ROOT / ".zig-cache"))
    try:
        prefix = (args.native_prefix or ROOT / ("zig-out/ios-rime-" + args.sdk)).resolve(strict=True)
        native = verify_native(prefix, args.sdk)
        sdk = capture(["xcrun", "--sdk", args.sdk, "--show-sdk-path"])
        core_prefix = ROOT / ("zig-out/ios-core-" + args.sdk)
        target = "aarch64-ios.17.0" + ("-simulator" if args.sdk == "iphonesimulator" else "")
        run(["zig", "build", "--zig-lib=" + str(overlay(ROOT)), "mobile-core", "-Dtarget=" + target,
             "-Doptimize=safe", "-Dios-sdk=" + sdk, "-Drime-prefix=" + str(prefix),
             "--prefix", core_prefix, "--summary", "all"], work / "core-build.log")
        host_core = args.host_core
        if host_core is None:
            host_prefix = ROOT / ".zig-cache/ios-host-core"
            run(["zig", "build", "mobile-core", "-Doptimize=safe", "--prefix", host_prefix], work / "host-core.log")
            host_core = host_prefix / "lib/libinkora_mobile.dylib"
        resources = work / "Resources"
        resources.mkdir()
        prepare(host_core, resources)
        notices = resources / "Notices"
        shutil.copytree(ROOT / "third_party/licenses", notices)
        for name in ("LICENSE", "THIRD_PARTY_NOTICES.md", "dependencies.lock.json"):
            shutil.copyfile(ROOT / name, notices / name)
        shutil.copytree(prefix / "notices", notices / "native")
        shutil.copyfile(prefix / "native-report.json", notices / "native/native-report.json")
        shutil.copyfile(resources / "profile-build.json", notices / "profile-build.json")
        resources = publish_resources(resources, args.sdk)
        derived = work / "DerivedData"
        run(["xcodebuild", "-project", ROOT / "ios/Inkora.xcodeproj", "-scheme", "Inkora", "-configuration", "Debug",
             "-sdk", args.sdk, "-destination", "generic/platform=" + ("iOS Simulator" if args.sdk == "iphonesimulator" else "iOS"),
             "-derivedDataPath", derived, "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO",
             "INKORA_RESOURCES=" + str(resources), "INKORA_NATIVE_PREFIX=" + str(prefix),
             "INKORA_CORE_PREFIX=" + str(core_prefix), "build"], work / "xcodebuild.log")
        product = derived / ("Build/Products/Debug-" + args.sdk) / "Inkora.app"
        verify_app(product, args.sdk)
        output = ROOT / ("zig-out/ios-" + args.sdk)
        identity = {"format": 1, "kind": "Inkora unsigned iOS products", "sdk": args.sdk}
        marker = output / ".inkora-ios-output.json"
        if output.exists():
            if not marker.is_file() or json.loads(marker.read_text()) != identity:
                raise ValueError("Refusing unmarked/different App output")
        else:
            output.mkdir()
            marker.write_text(json.dumps(identity) + "\n")
        app = output / "Inkora.app"
        if app.exists():
            stamp = str(time.time_ns())
            app.rename(output / ("Inkora.previous-" + stamp + ".app"))
            previous = output / "build-report.json"
            if previous.exists(): previous.rename(output / ("build-report.previous-" + stamp + ".json"))
        shutil.copytree(product, app)
        sources = source_paths()
        report = {"format": 1, "sdk": args.sdk, "native": native, "signed": False,
                  "scope": "Unsigned arm64 UIKit App + embedded keyboard; installed transport Pending",
                  "minimum_ios": "17.0", "xcode": capture(["xcodebuild", "-version"]),
                  "source_sha256": {str(p.relative_to(ROOT)): sha(p) for p in sources},
                  "product_sha256": {str(p.relative_to(app)): sha(p) for p in sorted(app.rglob("*")) if p.is_file()},
                  "core_sha256": sha(core_prefix / "lib/libinkora_mobile.a"), "resources": str(resources), "build_evidence": str(work)}
        (output / "build-report.json").write_text(json.dumps(report, indent=2) + "\n")
        print("PASS: unsigned arm64 App/keyboard built, metadata/dependencies/profile verified:", app)
        print("No app or keyboard installed; device signing and transport remain Pending")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, "iOS build failed: " + str(error) + "; retained evidence: " + str(work) + "\n")


if __name__ == "__main__":
    main()
