#!/usr/bin/env python3
"""Inspect a thin portable bundle's deployment and signing metadata, read-only.

No app code is loaded. No signing, notarization submission, online trust query,
installation or system-setting changes occur. Manual release gates stay Pending.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys

import release_audit as audit


def version(value):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9]+(?:\.[0-9]+){0,2}", value):
        raise ValueError(f"Invalid macOS/SDK version: {value!r}")
    parts = tuple(int(p) for p in value.split("."))
    return parts + (0,) * (3 - len(parts))


def deployment(details):
    records = []
    for block in re.split(r"(?m)^Load command \d+\s*$", details):
        modern = re.search(r"(?m)^\s*cmd LC_BUILD_VERSION\s*$", block)
        legacy = re.search(r"(?m)^\s*cmd LC_VERSION_MIN_MACOSX\s*$", block)
        if not (modern or legacy):
            continue
        def field(name):
            match = re.search(r"(?m)^\s*" + name + r"\s+(\S+)\s*$", block)
            if match is None:
                raise ValueError(f"Missing deployment field: {name}")
            return match[1]
        platform = field("platform") if modern else "1"
        minimum = field("minos" if modern else "version")
        sdk = field("sdk")
        if version(minimum) == (0, 0, 0):
            raise ValueError("Unknown minimum macOS version")
        version(sdk)
        records.append({"command": "LC_BUILD_VERSION" if modern else "LC_VERSION_MIN_MACOSX",
                        "platform": "macOS" if platform in ("1", "MACOS") else platform,
                        "minimum_macos": minimum, "sdk": sdk})
    if len(records) != 1:
        raise ValueError("Expected exactly one supported deployment load command")
    return records[0]


def compatibility(images, apps, target_architecture, minimum_macos):
    """Compare each app with its own closure, and the outer app with all helpers."""
    target = version(minimum_macos)
    by_path = {i["path"]: i for i in images}
    issues = []
    for image in images:
        if image["architecture"] != target_architecture:
            issues.append(f"Architecture mismatch: {image['path']}")
        if image["platform"] != "macOS":
            issues.append(f"Non-macOS platform: {image['path']}")
    floors = [version(i["minimum_macos"]) for i in images]
    for app in apps:
        declared = version(app["minimum_macos"])
        floors.append(declared)
        required = max(version(by_path[p]["minimum_macos"]) for p in app["requires"])
        if declared < required:
            issues.append(f"Info.plist minimum is below its executable/dependencies: {app['path']}")
    effective = max(floors)
    outer = next(app for app in apps if app["path"] == ".")
    if version(outer["minimum_macos"]) < effective:
        issues.append("Outer app minimum does not cover every packaged image and companion")
    if target < effective:
        issues.append("Requested macOS version is below the artifact's effective minimum")
    return {"passed": not issues, "target_architecture": target_architecture,
            "requested_minimum_macos": minimum_macos,
            "effective_minimum_macos": ".".join(map(str, effective)), "issues": issues}


def signature_metadata(details):
    flags = re.search(r"(?m)^CodeDirectory .*flags=0x[0-9a-fA-F]+(?:\(([^)]*)\))?", details)
    team = re.search(r"(?m)^TeamIdentifier=(.+)$", details)
    team = team[1] if team and team[1] != "not set" else None
    # Names and certificate/team identifiers are not retained in the report.
    return {"metadata_present": flags is not None,
            "ad_hoc": "Signature=adhoc" in details,
            "developer_id_application": bool(re.search(r"(?m)^Authority=Developer ID Application:", details)),
            "hardened_runtime": bool(flags and "runtime" in (flags[1] or "").split(",")),
            "secure_timestamp": bool(re.search(r"(?m)^Timestamp=", details)),
            "team_fingerprint": hashlib.sha256(team.encode()).hexdigest() if team else None}


def invoke(*args):
    return subprocess.run(args, capture_output=True, text=True, timeout=30)


def unknown_images(bundle, known):
    return [str(p.relative_to(bundle)) for p in sorted(bundle.rglob("*"))
            if p.is_file() and audit.macho(p) and str(p.resolve()) not in known]


def preflight(bundle, architecture=None, minimum_macos=None):
    bundle = bundle.resolve(strict=True)
    if any(p.is_symlink() for p in bundle.rglob("*")):
        raise ValueError("Bundle symlinks require explicit layout review")
    inventory = audit.inventory(bundle)

    def label(path):
        path = Path(path)
        if path.is_relative_to(bundle):
            return str(path.relative_to(bundle))
        return "external/" + hashlib.sha256(str(path).encode()).hexdigest()[:12] + "/" + path.name

    images = []
    signatures = []
    for item in inventory["images"]:
        path = item["path"]
        record = deployment(audit.command("/usr/bin/otool", "-l", path))
        images.append({"path": label(path), "architecture": item["architecture"], "sha256": item["sha256"], **record})
        checked = invoke("/usr/bin/codesign", "--verify", "--strict", path)
        details = invoke("/usr/bin/codesign", "-dv", "--verbose=4", path)
        signatures.append({"path": label(path), "valid": checked.returncode == 0 and details.returncode == 0,
                           **signature_metadata(details.stderr)})
    apps = []
    for app in [bundle, *sorted(bundle.rglob("*.app"))]:
        with (app / "Contents/Info.plist").open("rb") as stream:
            info = plistlib.load(stream)
        executable = str((app / "Contents/MacOS" / info["CFBundleExecutable"]).resolve(strict=True))
        closure = {executable}
        for edge in inventory["loads"]:
            if edge["executable"] == executable:
                closure.add(edge["loader"])
                if edge["resolved"]:
                    closure.add(edge["resolved"])
        apps.append({"path": label(app), "minimum_macos": info["LSMinimumSystemVersion"],
                     "executable": label(executable), "requires": sorted(label(p) for p in closure)})
    architecture = architecture or next(i["architecture"] for i in images if i["path"] == apps[0]["executable"])
    result = compatibility(images, apps, architecture, minimum_macos or apps[0]["minimum_macos"])
    unknown = unknown_images(bundle, {i["path"] for i in inventory["images"]})
    if unknown:
        result["issues"].append("Uninventoried Mach-O files are present")
    if not inventory["observed_dependency_graph_portable"]:
        result["issues"].append("Dependency graph has external/unresolved loads or external RPATHs")
    if inventory["observed_rime_plugin_candidates"]:
        result["issues"].append("Auto-discovered Rime plugins require separate acceptance")
    integrity = all(s["valid"] and s["metadata_present"] for s in signatures) and all(s["valid"] for s in inventory["signatures"])
    if not integrity:
        result["issues"].append("A code image or app signature failed verification")
    result["passed"] = not result["issues"]
    teams = {s["team_fingerprint"] for s in signatures}
    executables = {label(Path(p)) for p in inventory["executables"]}
    signed_for_distribution = integrity and len(teams) == 1 and None not in teams and all(
        s["developer_id_application"] and not s["ad_hoc"] and s["secure_timestamp"]
        and (s["path"] not in executables or s["hardened_runtime"]) for s in signatures)
    identity = invoke("/usr/bin/security", "find-identity", "-v", "-p", "codesigning")
    signing_environment = {"probe_succeeded": identity.returncode == 0,
                          "valid_developer_id_application_count": sum("Developer ID Application:" in l for l in identity.stdout.splitlines()) if identity.returncode == 0 else None}
    gates = {"local_binary_compatibility": "passed" if result["passed"] else "failed",
             "developer_id_timestamp_and_hardened_runtime": "passed" if signed_for_distribution else "pending" if integrity else "failed",
             "entitlements_and_runtime_signing_acceptance": "pending",
             "complete_license_and_corresponding_source_review": "pending",
             "notarization_and_gatekeeper_acceptance": "pending",
             "clean_machine_and_supported_os_acceptance": "pending",
             "physical_app_display_spaces_voiceover_acceptance": "pending"}
    return {"format_version": 1, "compatibility": result, "images": images, "apps": apps,
            "uninventoried_images": unknown, "signatures": signatures,
            "app_signatures_valid": all(s["valid"] for s in inventory["signatures"]),
            "signing_environment": signing_environment, "release_gates": gates,
            "release_ready": all(s == "passed" for s in gates.values()),
            "scope": "Read-only thin-image metadata, dependency closure and individual signatures. No application code, signing, online trust/notarization query, installation or system settings. Certificate/account names and raw client input are not recorded. Static minimum versions do not establish runtime availability on an older or clean system. Manual release gates are never inferred."}


def output_path(bundle, output):
    output = output.parent.resolve(strict=True) / output.name
    if output.is_relative_to(bundle.resolve(strict=True)):
        raise ValueError("Report output must not modify the inspected bundle")
    for installed in (Path.home() / "Library/Input Methods", Path("/Library/Input Methods")):
        if output.is_relative_to(installed.resolve()):
            raise ValueError("Report output cannot write to input-source installation directories")
    return output


def exit_status(report, require_release=False):
    return 2 if not report["compatibility"]["passed"] or (require_release and not report["release_ready"]) else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--architecture", choices=["arm64", "x86_64"], help="Assert an intended thin architecture")
    parser.add_argument("--minimum-macos", help="Assert the oldest intended macOS version")
    parser.add_argument("--output", type=Path, help="New JSON report outside the inspected/installed bundle")
    parser.add_argument("--require-release", action="store_true", help="Also exit 2 for Pending release gates")
    options = parser.parse_args()
    descriptor = os.open(output_path(options.bundle, options.output), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600) if options.output else None
    try:
        report = preflight(options.bundle, options.architecture, options.minimum_macos)
        encoded = json.dumps(report, indent=2) + "\n"
        if descriptor is None:
            print(encoded, end="")
        else:
            with os.fdopen(descriptor, "w") as stream:
                descriptor = None
                stream.write(encoded)
            print(f"Local binary compatibility: {report['compatibility']['passed']}; release ready: {report['release_ready']}; report: {options.output}")
        return exit_status(report, options.require_release)
    finally:
        if descriptor is not None:
            os.close(descriptor)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, RuntimeError, plistlib.InvalidFileException, subprocess.TimeoutExpired) as error:
        print(f"release preflight: {error}", file=sys.stderr)
        sys.exit(1)
