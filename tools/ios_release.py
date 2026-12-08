#!/usr/bin/env python3
"""Package or explicitly deploy Inkora's App and embedded iOS keyboard.

Local profile discovery is read-only. Provisioning updates require their own
option. Only the deploy action installs; keyboard enabling is always manual.
Generated products are retained in unique, marked workspace directories.
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import datetime as dt
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

from build_ios import source_paths, verify_app, verify_native

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_BUNDLE = "dev.inkora.ios"
PROFILE_DIRS = ("Library/Developer/Xcode/UserData/Provisioning Profiles",
                "Library/MobileDevice/Provisioning Profiles")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def capture(command, **kwargs):
    return subprocess.check_output(list(map(str, command)), **kwargs)


def run(command, log):
    with log.open("w") as stream:
        subprocess.run(list(map(str, command)), cwd=ROOT, stdout=stream,
                       stderr=subprocess.STDOUT, check=True)


def bundle_ids(value):
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", value):
        raise ValueError("Bundle ID must be an explicit reverse-DNS identifier")
    return value, value + ".keyboard"


def normalized_device(device):
    """Accept current CoreDevice properties and the older Xcode JSON shape."""
    props = device.get("properties", {})
    hardware = props.get("hardware", device.get("hardwareProperties", {}))
    connection = props.get("connection", device.get("connectionProperties", {}))
    state = props.get("state", device.get("deviceProperties", {}))
    if hardware.get("reality") != "physical" or hardware.get("platform") != "iOS":
        return None
    software = props.get("software", {})
    version = software.get("osVersionNumber", state.get("osVersionNumber", "unknown"))
    if isinstance(version, dict):
        version = version.get("stringValue", "unknown")
    mode = state.get("developerModeStatus")
    enabled = mode == "enabled" or isinstance(mode, dict) and "enabled" in mode
    return dict(identifier=device.get("identifier", ""), udid=hardware.get("udid", ""),
                name=state.get("name", "iOS device"), os=version,
                state=connection.get("state", connection.get("tunnelState", "unknown")),
                paired=connection.get("pairingState") == "paired", developer_mode=enabled)


def choose_device(document, wanted=None):
    devices = [d for item in document.get("result", {}).get("devices", [])
               if (d := normalized_device(item)) is not None]
    if wanted:
        devices = [d for d in devices if wanted.casefold() in
                   {str(d[k]).casefold() for k in ("identifier", "udid", "name")}]
    else:
        connected = [d for d in devices if d["state"] == "connected" and d["paired"]]
        if connected:
            devices = connected
    if len(devices) != 1:
        raise ValueError("Select exactly one physical iOS device with --device; matches: " + str(len(devices)))
    device = devices[0]
    if not device["identifier"] or not device["udid"] or not device["paired"]:
        raise ValueError("Device must have an identifier, hardware UDID and existing pairing")
    if not re.match(r"\d+", str(device["os"])) or int(str(device["os"]).split(".")[0]) < 17:
        raise ValueError("The selected device must run iOS 17 or later")
    return device


def discover_device(wanted=None):
    data = capture(["xcrun", "devicectl", "list", "devices", "--timeout", "30", "--json-output", "-"],
                   stderr=subprocess.DEVNULL)
    return choose_device(json.loads(data), wanted)


def identities(wanted=None):
    output = capture(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
    found = {digest.upper(): name for digest, name in
             re.findall(r'\b([0-9A-Fa-f]{40})\s+"([^"]+)"', output)}
    if wanted:
        found = {digest: name for digest, name in found.items()
                 if wanted.upper() == digest or wanted == name}
    if not found:
        raise ValueError("No matching valid signing identity in Keychain; use --cert SHA1")
    return found


@dataclass
class Profile:
    path: Path
    raw: bytes
    data: dict

    @property
    def certificates(self):
        return {hashlib.sha1(cert).hexdigest().upper() for cert in self.data.get("DeveloperCertificates", [])}


def load_profile(path):
    raw = path.read_bytes()
    if not raw or len(raw) > 8 * 1024 * 1024:
        raise ValueError("Provisioning profile size is invalid")
    data = plistlib.loads(capture(["security", "cms", "-D"], input=raw, stderr=subprocess.DEVNULL))
    return Profile(path.resolve(), raw, data)


def profile_entitlements(profile, bundle, udid=None, team=None, now=None):
    """Request only the offline keyboard's minimal signing entitlements."""
    data = profile.data
    now = now or dt.datetime.now(dt.timezone.utc)
    expiry = data.get("ExpirationDate")
    if not isinstance(expiry, dt.datetime) or expiry.replace(tzinfo=dt.timezone.utc) <= now:
        raise ValueError("Provisioning profile is expired or lacks an expiration")
    if "iOS" not in data.get("Platform", []):
        raise ValueError("Provisioning profile does not authorize iOS")
    teams, prefixes = data.get("TeamIdentifier", []), data.get("ApplicationIdentifierPrefix", [])
    if len(teams) != 1 or len(prefixes) != 1 or team and teams[0] != team:
        raise ValueError("Provisioning profile team/prefix differs")
    permitted = data.get("Entitlements", {})
    if permitted.get("com.apple.developer.team-identifier") != teams[0]:
        raise ValueError("Provisioning profile team entitlement differs")
    app_id = prefixes[0] + "." + bundle
    pattern = permitted.get("application-identifier", "")
    matches = pattern == app_id or (pattern.endswith(".*") and pattern.count("*") == 1
                                    and app_id.startswith(pattern[:-1]))
    if not matches:
        raise ValueError("Provisioning profile does not match bundle " + bundle)
    devices = data.get("ProvisionedDevices", [])
    if not devices or data.get("ProvisionsAllDevices"):
        raise ValueError("Only development/ad-hoc device profiles are supported")
    if udid and udid not in devices:
        raise ValueError("Provisioning profile does not include the selected device")
    return {"application-identifier": app_id, "com.apple.developer.team-identifier": teams[0],
            "get-task-allow": permitted.get("get-task-allow") is True}


def profile_paths(explicit):
    if explicit:
        return [explicit]
    return sorted({p for folder in PROFILE_DIRS for p in (Path.home() / folder).glob("*.mobileprovision")})


def signing_plan(args, device=None):
    available = identities(args.cert)
    candidates = []
    errors = []
    for bundle, explicit in zip(bundle_ids(args.bundle_id), (args.app_profile, args.keyboard_profile)):
        matches = []
        for path in profile_paths(explicit):
            try:
                profile = load_profile(path)
                entitlements = profile_entitlements(profile, bundle,
                    device["udid"] if device else None, args.team)
                certs = profile.certificates & available.keys()
                if certs:
                    exact = profile.data["Entitlements"]["application-identifier"] == entitlements["application-identifier"]
                    matches.append((exact, profile, entitlements, certs))
            except (OSError, ValueError, subprocess.CalledProcessError):
                if explicit:
                    raise ValueError("Explicit provisioning profile is invalid for " + bundle)
        if not matches:
            errors.append(bundle)
        candidates.append(matches)
    plans = []
    for a in candidates[0]:
        for k in candidates[1]:
            if a[2]["com.apple.developer.team-identifier"] != k[2]["com.apple.developer.team-identifier"]:
                continue
            if a[2]["get-task-allow"] != k[2]["get-task-allow"]:
                continue
            for cert in a[3] & k[3]:
                plans.append((a, k, cert))
    if not plans:
        raise ValueError("No compatible App/keyboard profile pair with a common valid certificate" +
                         (": " + ", ".join(errors) if errors else "") +
                         ". Supply --app-profile/--keyboard-profile, or use --allow-provisioning-updates --team TEAM")
    teams = {a[2]["com.apple.developer.team-identifier"] for a, _, _ in plans}
    certs = {cert for _, _, cert in plans}
    if len(teams) > 1 or len(certs) > 1:
        raise ValueError("Signing is ambiguous; select --team and --cert explicitly")
    plans.sort(key=lambda p: (int(p[0][0]) + int(p[1][0]),
               min(p[0][1].data["ExpirationDate"], p[1][1].data["ExpirationDate"])), reverse=True)
    a, k, cert = plans[0]
    return cert, [(a[1], a[2]), (k[1], k[2])]


def new_work():
    output = ROOT / "zig-out/ios-dist"
    marker = output / ".inkora-ios-dist.json"
    identity = {"format": 1, "kind": "Inkora iOS packaging and deployment"}
    if output.exists():
        if output.is_symlink() or not marker.is_file() or json.loads(marker.read_text()) != identity:
            raise ValueError("Refusing unmarked iOS distribution output")
    else:
        output.mkdir(parents=True)
        marker.write_text(json.dumps(identity) + "\n")
    return Path(tempfile.mkdtemp(prefix=dt.datetime.now().strftime("%Y%m%d-%H%M%S-"), dir=output))


def verify_built_product():
    output = ROOT / "zig-out/ios-iphoneos"
    app = output / "Inkora.app"
    report = json.loads((output / "build-report.json").read_text())
    if report.get("sdk") != "iphoneos" or report.get("signed") is not False:
        raise ValueError("Expected a reported unsigned physical-device build")
    if set(report.get("source_sha256", {})) != {str(p.relative_to(ROOT)) for p in source_paths()}:
        raise ValueError("Source inventory differs; rebuild without --skip-build")
    for group, base in (("source_sha256", ROOT), ("product_sha256", app)):
        entries = report.get(group, {})
        if not entries:
            raise ValueError("Build report lacks source/product evidence")
        for name, digest in entries.items():
            path = base / name
            if Path(name).is_absolute() or ".." in Path(name).parts or path.is_symlink() or sha(path) != digest:
                raise ValueError("Build report hash differs: " + name + "; rebuild without --skip-build")
    actual = {str(p.relative_to(app)) for p in app.rglob("*") if p.is_file()}
    if actual != set(report["product_sha256"]) or any(p.is_symlink() for p in app.rglob("*")):
        raise ValueError("App file inventory differs from its build report")
    verify_app(app, "iphoneos")
    return app, report


def build(args, work):
    prefix = (args.native_prefix or ROOT / "zig-out/ios-rime-iphoneos").resolve()
    if not args.skip_build:
        if not (prefix / "native-report.json").is_file():
            print("Building pinned iOS native dependencies from the local archive cache...", flush=True)
            run([sys.executable, ROOT / "tools/build_ios_native.py", "--sdk", "iphoneos",
                 "--source-cache", args.source_cache, "--output", prefix], work / "native-build.log")
        verify_native(prefix, "iphoneos")
        print("Building the device App and keyboard...", flush=True)
        run([sys.executable, ROOT / "tools/build_ios.py", "--sdk", "iphoneos", "--native-prefix", prefix], work / "build.log")
    return verify_built_product()


def provision(args, work, device, report):
    if not args.team or not re.fullmatch(r"[A-Z0-9]{10}", args.team):
        raise ValueError("Provisioning updates require --team with a 10-character Team ID")
    if not device or device["state"] != "connected":
        raise ValueError("Provisioning updates require an already paired, connected --device")
    app_id, keyboard_id = bundle_ids(args.bundle_id)
    # Both actual targets participate, so Xcode obtains both profiles. No install,
    # device registration, account setup or settings operation is requested.
    print("Updating both provisioning profiles through the existing Xcode account...", flush=True)
    run(["xcodebuild", "-project", ROOT / "ios/Inkora.xcodeproj", "-scheme", "Inkora",
         "-configuration", "Debug", "-sdk", "iphoneos", "-destination", "id=" + device["udid"],
         "-derivedDataPath", work / "ProvisioningDerivedData", "-allowProvisioningUpdates",
         "DEVELOPMENT_TEAM=" + args.team, "INKORA_APP_BUNDLE_ID=" + app_id,
         "INKORA_KEYBOARD_BUNDLE_ID=" + keyboard_id, "INKORA_RESOURCES=" + report["resources"],
         "INKORA_NATIVE_PREFIX=" + str((args.native_prefix or ROOT / "zig-out/ios-rime-iphoneos").resolve()),
         "INKORA_CORE_PREFIX=" + str(ROOT / "zig-out/ios-core-iphoneos"), "build"], work / "provisioning.log")


def stage(source, work, ids):
    payload = work / "Payload"
    payload.mkdir()
    app = payload / "Inkora.app"
    shutil.copytree(source, app)
    for bundle, identity in zip((app, app / "PlugIns/InkoraKeyboard.appex"), ids):
        path = bundle / "Info.plist"
        info = plistlib.loads(path.read_bytes())
        info["CFBundleIdentifier"] = identity
        path.write_bytes(plistlib.dumps(info))
    return app


def sign(app, work, plan):
    cert, profiles = plan
    # Sign the nested extension first. --deep is for verification only.
    for bundle, (profile, entitlements), name in (
        (app / "PlugIns/InkoraKeyboard.appex", profiles[1], "keyboard"), (app, profiles[0], "app")):
        (bundle / "embedded.mobileprovision").write_bytes(profile.raw)
        path = work / (name + "-entitlements.plist")
        path.write_bytes(plistlib.dumps(entitlements))
        run(["codesign", "--force", "--sign", cert, "--entitlements", path,
             "--generate-entitlement-der", "--timestamp=none", bundle], work / (name + "-sign.log"))
        run(["codesign", "--verify", "--strict", bundle], work / (name + "-verify.log"))
        actual = plistlib.loads(capture(["codesign", "--display", "--entitlements", ":-", bundle],
                                       stderr=subprocess.DEVNULL))
        if actual != entitlements:
            raise ValueError("Signed entitlements differ from the minimal requested set")
    run(["codesign", "--verify", "--deep", "--strict", app], work / "bundle-verify.log")


def archive(app, work, signed):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    if not re.fullmatch(r"\d+(?:\.\d+){0,2}", version):
        raise ValueError("App version must be numeric")
    path = work / (f"Inkora-iOS-arm64-{version}-" + ("signed" if signed else "unsigned") + ".ipa")
    with zipfile.ZipFile(path, "x", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as output:
        for entry in sorted(app.rglob("*")):
            if entry.is_symlink():
                raise ValueError("Unexpected symlink in static App")
            if entry.is_file():
                output.write(entry, entry.relative_to(work))
    with zipfile.ZipFile(path) as output:
        if output.testzip() is not None:
            raise ValueError("IPA integrity check failed")
    return path


def install(app, work, device, launch, report):
    if device["state"] != "connected" or not device["developer_mode"]:
        raise ValueError("Connect/unlock the selected device and enable Developer Mode manually before installing")
    run(["xcrun", "devicectl", "device", "install", "app", "--device", device["identifier"],
         "--timeout", "120", "--json-output", work / "install-result.json", app], work / "install.log")
    report["installed"] = True
    write_report(work, report)
    if launch:
        run(["xcrun", "devicectl", "device", "process", "launch", "--device", device["identifier"],
             "--timeout", "60", "--json-output", work / "launch-result.json", report["bundle_ids"][0]], work / "launch.log")
        report["launched"] = True
    write_report(work, report)


def write_report(work, report):
    (work / "release-report.json").write_text(json.dumps(report, indent=2) + "\n")


def parser():
    result = argparse.ArgumentParser(description=__doc__)
    result.add_argument("action", choices=("package", "deploy"))
    modes = result.add_mutually_exclusive_group()
    modes.add_argument("--check", action="store_true", help="Read-only device/profile/certificate preflight; never renews")
    modes.add_argument("--build-only", action="store_true", help="Build/stage unsigned App; no signing or installation")
    modes.add_argument("--install-only", "--skip-build", dest="skip_build", action="store_true", help="Reuse hash-verified device build")
    result.add_argument("--sign", action="store_true", help="Sign the package with both matching local profiles")
    result.add_argument("--ipa", action="store_true", help="Also write IPA during deployment (package always writes it)")
    result.add_argument("--no-launch", action="store_true")
    result.add_argument("--device", default=os.environ.get("INKORA_IOS_DEVICE"))
    result.add_argument("--bundle-id", default=os.environ.get("INKORA_IOS_BUNDLE_ID", DEFAULT_BUNDLE), help="Extension uses ID.keyboard")
    result.add_argument("--team", default=os.environ.get("INKORA_IOS_TEAM"))
    result.add_argument("--cert", default=os.environ.get("INKORA_IOS_CODESIGN_IDENTITY"), help="Exact SHA1 or identity name")
    result.add_argument("--app-profile", type=Path, default=os.environ.get("INKORA_IOS_APP_PROFILE"))
    result.add_argument("--keyboard-profile", type=Path, default=os.environ.get("INKORA_IOS_KEYBOARD_PROFILE"))
    result.add_argument("--allow-provisioning-updates", action="store_true", help="Explicitly let Xcode update both App IDs/profiles; requires --team and connected device")
    result.add_argument("--native-prefix", type=Path)
    result.add_argument("--source-cache", type=Path, default=ROOT / ".zig-cache/android-source-archives")
    return result


def main(argv=None):
    cli = parser()
    args = cli.parse_args(argv)
    if sys.platform != "darwin":
        cli.error("iOS packaging/deployment requires macOS and Xcode")
    work = None
    report = None
    lock = None
    try:
        ids = bundle_ids(args.bundle_id)
        if args.allow_provisioning_updates and (args.check or args.build_only):
            raise ValueError("--check/--build-only cannot update provisioning")
        signed = not args.build_only and (args.sign or args.action == "deploy")
        if args.allow_provisioning_updates and not signed:
            raise ValueError("Provisioning updates require --sign or the deploy action")
        if args.build_only and args.sign:
            raise ValueError("--build-only cannot sign")
        device = discover_device(args.device) if args.check or args.action == "deploy" and not args.build_only or args.allow_provisioning_updates or args.device else None
        if device:
            print(f"Device: {device['name']} (iOS {device['os']}, {device['state']})", flush=True)
        if args.check:
            cert, profiles = signing_plan(args, device)
            print("PASS: matching App/keyboard profiles and common certificate " + cert)
            for bundle, (profile, _) in zip(ids, profiles):
                print(bundle + ": " + str(profile.path) + "; expires " + str(profile.data["ExpirationDate"]))
            if device["state"] != "connected" or not device["developer_mode"]:
                raise ValueError("Signing is valid; device connection/Developer Mode still needs manual setup")
            print("Read-only preflight passed; no profile update, installation or launch")
            return 0
        plan = signing_plan(args, device) if signed and not args.allow_provisioning_updates else None
        if args.action == "deploy" and not args.build_only and (device["state"] != "connected" or not device["developer_mode"]):
            raise ValueError("Connect/unlock the selected device and enable Developer Mode manually before deployment")
        (ROOT / ".zig-cache").mkdir(exist_ok=True)
        lock = (ROOT / ".zig-cache/ios-release.lock").open("a+")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("Another iOS packaging/deployment operation owns this workspace")
        work = new_work()
        source, build_report = build(args, work)
        if args.allow_provisioning_updates:
            provision(args, work, device, build_report)
            plan = signing_plan(args, device)
        app = stage(source, work, ids)
        if signed:
            sign(app, work, plan)
        ipa = archive(app, work, signed) if args.action == "package" or args.ipa else None
        report = {"format": 1, "kind": "Inkora local iOS development distribution", "signed": signed,
                  "bundle_ids": ids, "app": str(app), "ipa": str(ipa) if ipa else None,
                  "ipa_sha256": sha(ipa) if ipa else None, "source_build_report_sha256": sha(ROOT / "zig-out/ios-iphoneos/build-report.json"),
                  "source_sha256": build_report["source_sha256"], "product_sha256":
                  {str(p.relative_to(app)): sha(p) for p in sorted(app.rglob("*")) if p.is_file()},
                  "automation_sha256": {str(p.relative_to(ROOT)): sha(p) for p in
                     (ROOT / "tools/ios_release.py", ROOT / "scripts/package_ios.sh", ROOT / "scripts/deploy_ios_device.sh")},
                  "installed": False, "launched": False, "keyboard_enabled": "Manual; never automated",
                  "manual_acceptance": "Pending"}
        if signed:
            report["signing"] = {"certificate_sha1": plan[0], "profiles": [
                {"bundle_id": bundle, "uuid": profile.data.get("UUID"),
                 "sha256": hashlib.sha256(profile.raw).hexdigest(),
                 "expiration": profile.data["ExpirationDate"].isoformat() + "Z"}
                for bundle, (profile, _) in zip(ids, plan[1])]}
        write_report(work, report)
        if args.action == "deploy" and not args.build_only:
            install(app, work, device, not args.no_launch, report)
        print("PASS: " + (str(ipa) if ipa else str(app)))
        print("Report: " + str(work / "release-report.json"))
        print("Keyboard enabling/selection and installed input acceptance remain manual")
        return 0
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        if work and report:
            report["error"] = str(error)
            write_report(work, report)
        print("iOS automation failed: " + str(error), file=sys.stderr)
        if work:
            print("Retained products/logs: " + str(work), file=sys.stderr)
        return 1
    finally:
        if lock:
            lock.close()


if __name__ == "__main__":
    sys.exit(main())
