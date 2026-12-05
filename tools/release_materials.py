#!/usr/bin/env python3
"""Retain pinned notices and source references for local portable test artifacts.

Fetching is an explicit maintenance command. Packaging is offline. These checks
establish material identity, not license compatibility or reproducible builds.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import sys
import urllib.request


ROOT = Path(__file__).resolve().parent.parent
MANIFEST = "third_party/portable/materials.json"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def relative(name):
    path = Path(name)
    if not path.parts or path.is_absolute() or any(p in (".", "..") for p in path.parts) or "\\" in name:
        raise ValueError(f"Expected a contained relative material path: {name}")
    return path


def read_pinned(root, name, expected=None):
    root = root.resolve(strict=True)
    path = root
    for part in relative(name).parts:
        path = path / part
        if path.is_symlink():
            raise ValueError(f"Symlink material path: {name}")
    data = path.read_bytes()
    if expected is not None and sha(data) != expected:
        raise ValueError(f"Material checksum changed; review and repin: {name}")
    return data


def load(root=ROOT):
    raw = read_pinned(root, MANIFEST)
    manifest = json.loads(raw)
    if manifest["format_version"] != 1 or manifest["redistribution_review"] != "Pending":
        raise ValueError("Expected the versioned development-only materials manifest")
    components = manifest["components"]
    if not components or len({c["id"] for c in components}) != len(components):
        raise ValueError("Missing or duplicate component identities")
    libraries = [c["library"]["name"] for c in components if "library" in c]
    archives = [c["source_archive"]["file"] for c in components if "source_archive" in c]
    for names in (libraries, archives):
        if len({n.casefold() for n in names}) != len(names) or any(len(relative(n).parts) != 1 for n in names):
            raise ValueError("Duplicate or non-flat library/archive names require review")
    files = {MANIFEST: raw}
    for component in components:
        if not component["materials"]:
            raise ValueError(f"Missing component notices: {component['id']}")
        for item in component["materials"]:
            files[item["path"]] = read_pinned(root, item["path"], item["sha256"])
    for item in manifest["build_inputs"]:
        read_pinned(root, item["path"], item["sha256"])
    return manifest, files


def validate(images, bundle, source_cache=None, root=ROOT):
    manifest, files = load(root)
    expected = {c["library"]["name"]: c["library"]["sha256"] for c in manifest["components"] if "library" in c}
    external = [i for i in images if not i["bundled"]]
    if len(external) != len(expected) or {Path(i["path"]).name for i in external} != set(expected):
        raise ValueError("Native dependency set changed; collect and review its materials first")
    for image in external:
        if image["sha256"] != expected[Path(image["path"]).name]:
            raise ValueError(f"Native dependency bytes changed; review provenance: {Path(image['path']).name}")
    for item in manifest["bundle_inputs"]:
        read_pinned(bundle, item["path"], item["sha256"])
    archives = []
    if source_cache is not None:
        for component in manifest["components"]:
            source = component.get("source_archive")
            if source:
                path = source_cache / relative(source["file"])
                read_pinned(source_cache, source["file"], source["sha256"])
                archives.append((path, source["sha256"]))
    return manifest, files, archives


def retain(bundle, output, validated):
    manifest, files, archives = validated
    target = bundle / "Contents/Resources/release-materials"
    target.mkdir()
    retained = []
    for name, data in sorted(files.items()):
        path = target / relative(name)
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("xb") as stream:
            stream.write(data)
        retained.append({"path": str(path.relative_to(bundle)), "sha256": sha(data)})
    sources = []
    if archives:
        source_output = output / "Sources"
        source_output.mkdir()
        for path, expected in archives:
            # Recheck at the copy boundary; never extract or execute archives.
            data = read_pinned(path.parent, path.name, expected)
            destination = source_output / path.name
            with destination.open("xb") as stream:
                stream.write(data)
            sources.append({"path": str(destination.relative_to(output)), "sha256": expected})
    return {"manifest_sha256": sha(files[MANIFEST]), "retained_files": retained,
            "source_archives": sources, "source_archive_references": sum("source_archive" in c for c in manifest["components"]),
            "redistribution_review": "Pending", "remaining_reviews": manifest["remaining_reviews"]}


def fetch(output, root=ROOT):
    manifest, _ = load(root)
    if output.exists() or output.is_symlink():
        raise FileExistsError(f"Output already exists: {output}")
    output = output.parent.resolve(strict=True) / output.name
    for installed in (Path.home() / "Library/Input Methods", Path("/Library/Input Methods")):
        if output.is_relative_to(installed.resolve()):
            raise ValueError("Source acquisition cannot write into input-source installation directories")
    output.mkdir(mode=0o700)
    results = []
    try:
        for component in manifest["components"]:
            source = component.get("source_archive")
            if not source:
                continue
            if not source["url"].startswith("https://"):
                raise ValueError("Pinned source acquisition requires HTTPS")
            request = urllib.request.Request(source["url"], headers={"User-Agent": "Inkora-local-source-inventory/1"})
            with urllib.request.urlopen(request, timeout=45) as response:
                data = response.read(100 * 1024 * 1024 + 1)
            if len(data) > 100 * 1024 * 1024 or sha(data) != source["sha256"]:
                raise ValueError(f"Source archive size or checksum failed: {component['id']}")
            with (output / relative(source["file"])).open("xb") as stream:
                stream.write(data)
            results.append({"component": component["id"], **source, "bytes": len(data)})
    except BaseException as error:
        with (output / "failure.json").open("x") as stream:
            json.dump({"error": str(error), "partial_output_retained": True}, stream, indent=2)
        raise
    with (output / "acquisition.json").open("x") as stream:
        json.dump(results, stream, indent=2)
        stream.write("\n")
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["check", "fetch"])
    parser.add_argument("--output", type=Path, help="New source-cache directory for explicit fetch")
    options = parser.parse_args()
    os.umask(0o077)
    if options.command == "fetch":
        if options.output is None:
            parser.error("fetch requires --output")
        print(f"Verified and retained {len(fetch(options.output))} pinned source archives")
    else:
        if options.output is not None:
            parser.error("check does not write output")
        manifest, files = load()
        print(f"Verified {len(manifest['components'])} component records and {len(files)} material files; redistribution review Pending")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError) as error:
        print(f"release materials: {error}", file=sys.stderr)
        sys.exit(1)
