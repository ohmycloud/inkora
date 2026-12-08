#!/usr/bin/env python3
"""Run fixed Foundation/core fixtures as a standalone iOS Simulator process.

Uses a workspace-owned device set. Never installs/registers/enables an input
source or App. This is ABI/runtime coverage, not keyboard-extension transport.
"""
import argparse
import fcntl
import json
from pathlib import Path
import re
import subprocess
import tempfile
from build_ios import ROOT, capture, run, sha, verify_native
from ios_zig_lib import overlay
from prepare_ios_profile import prepare


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core-library", type=Path, required=True, help="Host core used only for build-time profile preparation")
    args = parser.parse_args()
    work = Path(tempfile.mkdtemp(prefix="ios-simulator-check-", dir=ROOT / ".zig-cache"))
    prefix = ROOT / "zig-out/ios-rime-iphonesimulator"
    verify_native(prefix, "iphonesimulator")
    sdk = capture(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"])
    core_prefix = ROOT / "zig-out/ios-core-iphonesimulator"
    run(["zig", "build", "--zig-lib=" + str(overlay(ROOT)), "mobile-core", "-Dtarget=aarch64-ios.17.0-simulator",
         "-Doptimize=safe", "-Dios-sdk=" + sdk, "-Drime-prefix=" + str(prefix), "--prefix", core_prefix], work / "core-build.log")
    profile = prepare(args.core_library, work)
    executable = work / "ios-core-checks"
    command = ["xcrun", "--sdk", "iphonesimulator", "clang", "-target", "arm64-apple-ios17.0-simulator", "-isysroot", sdk,
        "-fobjc-arc", "-fblocks", "-fapplication-extension", "-Wall", "-Wextra", "-Werror",
        "-I", ROOT / "include", "-I", ROOT / "ios/Shared", ROOT / "ios/Shared/IKMobile.m", ROOT / "tests/ios/HostChecks.m",
        core_prefix / "lib/libinkora_mobile.a", "-Wl,-force_load," + str(prefix / "lib/librime.a"),
        *[prefix / "lib" / name for name in ("libyaml-cpp.a", "libleveldb.a", "libmarisa.a", "libopencc.a")],
        "-lc++", "-framework", "Foundation", "-o", executable]
    run(command, work / "compile.log")
    run(["codesign", "--sign", "-", "--timestamp=none", executable], work / "diagnostic-signature.log")
    parent = ROOT / ".zig-cache/ios-diagnostics-simulator"
    marker = parent / ".inkora-diagnostic.json"
    identity = {"format": 1, "kind": "Inkora standalone core diagnostics; no App/keyboard install"}
    if parent.exists():
        if not marker.is_file() or json.loads(marker.read_text()) != identity:
            raise ValueError("Refusing unmarked Simulator device set")
    else:
        parent.mkdir()
        marker.write_text(json.dumps(identity) + "\n")
    with (parent / "run.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        device_set = parent / "Devices"
        device_set.mkdir(exist_ok=True)
        simctl = ["xcrun", "simctl", "--set", device_set]
        saved = parent / "device.json"
        if saved.exists():
            device = json.loads(saved.read_text())
        else:
            runtimes = json.loads(capture(["xcrun", "simctl", "list", "runtimes", "-j"]))["runtimes"]
            available = [r for r in runtimes if r.get("isAvailable") and r.get("platform") == "iOS"
                         and int(r["version"].split(".")[0]) >= 17]
            if not available:
                raise ValueError("No installed iOS 17+ Simulator runtime; no downloads performed")
            runtime = next((r for r in available if r["version"] == "18.6"), available[-1])
            model = next(d["identifier"] for d in runtime["supportedDeviceTypes"] if d["name"].startswith("iPhone"))
            udid = capture([*simctl, "create", "Inkora Core Diagnostics", model, runtime["identifier"]])
            device = {"udid": udid, "runtime": runtime["identifier"], "version": runtime["version"]}
            saved.write_text(json.dumps(device, indent=2) + "\n")
        devices = json.loads(capture([*simctl, "list", "devices", "-j"]))["devices"]
        selected = next(d for group in devices.values() for d in group if d["udid"] == device["udid"])
        started = selected["state"] != "Booted"
        try:
            if started:
                run([*simctl, "boot", device["udid"]], work / "boot.log")
            run([*simctl, "bootstatus", device["udid"], "-b"], work / "bootstatus.log")
            run([*simctl, "spawn", device["udid"], executable, profile, work / "private"], work / "fixtures.log")
            text = (work / "fixtures.log").read_text()
            result = re.search(r"PASS: (\d+) iOS Foundation/core checkpoints", text)
            if not result:
                raise ValueError("Simulator fixture completion record missing")
            report = {"format": 1, "runtime": device, "checkpoints": int(result.group(1)),
                      "scope": "Standalone iOS Simulator ABI/runtime; extension sandbox and editor transport Pending",
                      "binary_sha256": sha(executable), "profile_sha256": sha(profile / "profile.json")}
            (work / "result.json").write_text(json.dumps(report, indent=2) + "\n")
            print(text.strip())
            print("PASS: standalone iOS Simulator execution; evidence:", work)
        finally:
            if started:
                run([*simctl, "shutdown", device["udid"]], work / "shutdown.log")


if __name__ == "__main__":
    main()
