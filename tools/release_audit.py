#!/usr/bin/env python3
"""Read-only Mach-O inventory of a developer bundle; never load its code.

LC_RPATH inheritance follows each executable separately. Unresolved names fail
closed. This inventories the static load graph and adjacent Rime plugin files,
not arbitrary dlopen behavior, license compatibility or notarization.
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

MAGICS = {bytes.fromhex(value) for value in (
    "feedface", "cefaedfe", "feedfacf", "cffaedfe",
    "cafebabe", "bebafeca", "cafebabf", "bfbafeca",
)}


def command(*args):
    result = subprocess.run(args, text=True, capture_output=True, check=False)
    if result.returncode:
        raise RuntimeError(f"{args[0]} failed for {args[-1]}: {result.stderr.strip()}")
    return result.stdout


def system_path(name):
    return os.path.normpath(name).startswith(("/System/Library/", "/usr/lib/"))


def expand(name, loader, executable):
    for prefix, base in (("@loader_path", loader.parent), ("@executable_path", executable.parent)):
        if name == prefix or name.startswith(prefix + "/"):
            return str(base) + name[len(prefix):]
    return name


def resolve(name, loader, executable, rpaths):
    expanded = expand(name, loader, executable)
    if expanded.startswith("@rpath/"):
        candidates = [Path(base) / expanded[len("@rpath/"):] for base in rpaths]
    elif expanded.startswith("/"):
        candidates = [Path(expanded)]
    else:
        # Do not guess cwd, environment fallbacks or the operator's machine.
        return None
    return next((path.resolve() for path in candidates if path.is_file()), None)


def macho(path):
    with path.open("rb") as stream:
        return stream.read(4) in MAGICS


def inspect(path):
    architectures = command("/usr/bin/lipo", "-archs", str(path)).split()
    if len(architectures) != 1:
        raise ValueError(f"Universal-image resolution is not implemented; audit each thin slice separately: {path}")
    loads = []
    for line in command("/usr/bin/otool", "-L", str(path)).splitlines():
        match = re.match(r"\s+(.+) \(compatibility version (.+), current version (.+)\)$", line)
        if match:
            loads.append({"name": match[1], "compatibility_version": match[2], "current_version": match[3]})
    # otool -L includes a dylib's own LC_ID_DYLIB as its first line.
    identities = command("/usr/bin/otool", "-D", str(path)).splitlines()[1:]
    loads = [load for load in loads if load["name"] not in identities]
    details = command("/usr/bin/otool", "-l", str(path))
    rpaths = re.findall(r"cmd LC_RPATH\s+cmdsize \d+\s+path (.+) \(offset \d+\)", details)
    return loads, rpaths, architectures[0]


def helper_executables(bundle):
    """Standalone maintenance helpers are independent executable graph roots."""
    result = []
    for path in sorted((bundle / "Contents/Helpers").rglob("*")):
        if not path.is_file() or not macho(path):
            continue
        resolved = path.resolve(strict=True)
        if not resolved.is_relative_to(bundle):
            raise ValueError("Maintenance helper escapes the bundle")
        result.append(resolved)
    return result


def inventory(bundle):
    bundle = bundle.resolve(strict=True)
    if bundle.suffix != ".app" or not bundle.is_dir():
        raise ValueError("Expected an existing .app bundle")
    executables = []
    signatures = []
    for app in [bundle, *sorted(bundle.rglob("*.app"))]:
        with (app / "Contents/Info.plist").open("rb") as stream:
            info = plistlib.load(stream)
        name = info["CFBundleExecutable"]
        if Path(name).name != name:
            raise ValueError("Invalid CFBundleExecutable")
        entry = (app / "Contents/MacOS" / name).resolve(strict=True)
        if not entry.is_relative_to(bundle):
            raise ValueError("Bundle executable escapes the bundle")
        executables.append(entry)
        verification = subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)], capture_output=True, text=True)
        details = subprocess.run(["/usr/bin/codesign", "-dv", "--verbose=4", str(app)], capture_output=True, text=True)
        signatures.append({
            "bundle": str(app.relative_to(bundle)) or ".",
            "valid": verification.returncode == 0,
            "ad_hoc": "Signature=adhoc" in details.stderr,
            "team_identifier": next((line.split("=", 1)[1] for line in details.stderr.splitlines() if line.startswith("TeamIdentifier=")), None),
        })
    for helper in helper_executables(bundle):
        executables.append(helper)
        verification = subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(helper)], capture_output=True, text=True)
        details = subprocess.run(["/usr/bin/codesign", "-dv", "--verbose=4", str(helper)], capture_output=True, text=True)
        signatures.append({"bundle": str(helper.relative_to(bundle)), "valid": verification.returncode == 0,
                           "ad_hoc": "Signature=adhoc" in details.stderr,
                           "team_identifier": next((line.split("=", 1)[1] for line in details.stderr.splitlines() if line.startswith("TeamIdentifier=")), None)})
    nodes, edges, plugins, metadata = {}, [], set(), {}
    external, unresolved, external_rpaths = set(), set(), set()

    def walk(path, executable, inherited, visited):
        path = path.resolve(strict=True)
        if not macho(path):
            raise ValueError(f"Not a Mach-O image: {path}")
        if path not in metadata:
            metadata[path] = inspect(path)
        loads, own_rpaths, architecture = metadata[path]
        rpaths = list(dict.fromkeys([expand(value, path, executable) for value in own_rpaths] + inherited))
        key = (path, tuple(rpaths))
        if key in visited:
            return
        visited.add(key)
        internal = path.is_relative_to(bundle)
        if not internal:
            external.add(str(path))
        if str(path) not in nodes:
            with path.open("rb") as stream:
                digest = hashlib.file_digest(stream, "sha256").hexdigest()
            nodes[str(path)] = {
                "path": str(path), "bundled": internal,
                "bytes": path.stat().st_size,
                "sha256": digest, "architecture": architecture,
                "rpaths": own_rpaths,
            }
        for value in own_rpaths:
            expanded = expand(value, path, executable)
            if expanded.startswith("/") and not system_path(expanded) and not Path(expanded).resolve().is_relative_to(bundle):
                external_rpaths.add(expanded)
        for load in loads:
            name = load["name"]
            resolved = None if system_path(name) else resolve(name, path, executable, rpaths)
            classification = "system" if system_path(name) else "unresolved" if resolved is None else "bundled" if resolved.is_relative_to(bundle) else "external"
            edges.append({"executable": str(executable), "loader": str(path), **load, "resolved": str(resolved) if resolved else None, "classification": classification})
            if classification == "unresolved":
                unresolved.add(f"{path}: {name}")
            elif resolved is not None:
                walk(resolved, executable, rpaths, visited)
        # Pinned librime/plugins/plugins_module.cc scans this adjacent directory.
        # These are observed plugin candidates, not proof of loaded modules.
        if path.name.startswith("librime."):
            plugin_dir = path.parent / "rime-plugins"
            if plugin_dir.is_dir():
                for plugin in sorted(plugin_dir.glob("*.dylib")):
                    plugins.add(str(plugin.resolve()))
                    walk(plugin, executable, rpaths, visited)

    for executable in executables:
        walk(executable, executable, [], set())
    return {
        "format_version": 1, "bundle": str(bundle),
        "executables": [str(path) for path in executables],
        "images": sorted(nodes.values(), key=lambda value: value["path"]),
        "loads": edges, "observed_rime_plugin_candidates": sorted(plugins),
        "signatures": signatures,
        "external_images": sorted(external), "unresolved_loads": sorted(unresolved),
        "external_rpaths": sorted(external_rpaths),
        "observed_dependency_graph_portable": not (external or unresolved or external_rpaths),
        "scope": "Read-only thin-image static load graph plus adjacent Rime plugin candidates. System shared-cache images are not opened. No code is loaded; the audited bundle and input-source settings are unchanged. Does not establish dlopen completeness, architecture/deployment compatibility, license approval, Developer ID signing or notarization.",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--output", type=Path, help="New JSON report; refuses existing files")
    parser.add_argument("--require-portable", action="store_true", help="Exit 2 for external/unresolved loads or host search paths")
    options = parser.parse_args()
    # Reserve output first; O_EXCL also refuses symlinks and never truncates.
    descriptor = os.open(options.output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600) if options.output else None
    try:
        report = inventory(options.bundle)
        encoded = json.dumps(report, indent=2) + "\n"
        if descriptor is None:
            print(encoded, end="")
        else:
            with os.fdopen(descriptor, "w") as stream:
                descriptor = None
                stream.write(encoded)
            print(f"Inventoried {len(report['images'])} images, {len(report['external_images'])} external, {len(report['unresolved_loads'])} unresolved; report: {options.output}")
        return 2 if options.require_portable and not report["observed_dependency_graph_portable"] else 0
    finally:
        if descriptor is not None:
            os.close(descriptor)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, RuntimeError, plistlib.InvalidFileException) as error:
        print(f"release audit: {error}", file=sys.stderr)
        sys.exit(1)
