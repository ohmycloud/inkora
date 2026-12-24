#!/usr/bin/env python3
"""Stage a local bootstrap test bundle; never install or register an input source.

Only the executable-rooted static graph is copied. Auto-discovered plugins are
excluded; prepared Ice data in the source bundle is retained and recorded.
This is a thin-architecture, ad-hoc development artifact;
license/source review, clean-machine testing and release signing remain separate.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

import release_audit as audit
import release_materials as materials


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def write_json(path, value):
    with path.open("x") as stream:
        json.dump(value, stream, indent=2)
        stream.write("\n")


def static_images(report):
    """Follow LC_LOAD edges, never implicit plugin-directory discovery edges."""
    edges = {}
    for edge in report["loads"]:
        edges.setdefault(edge["loader"], []).append(edge)
    images = {item["path"]: item for item in report["images"]}
    pending = list(report["executables"])
    reached = set()
    while pending:
        path = pending.pop()
        if path in reached:
            continue
        if path not in images:
            raise ValueError(f"Missing image metadata: {path}")
        reached.add(path)
        for edge in edges.get(path, []):
            if edge["classification"] == "unresolved":
                raise ValueError(f"Unresolved static load: {path}: {edge['name']}")
            if edge["resolved"]:
                pending.append(edge["resolved"])
    architectures = {images[path]["architecture"] for path in reached}
    if len(architectures) != 1:
        raise ValueError("Every staged image must have the same thin architecture")
    names = {}
    for path in reached:
        if not images[path]["bundled"]:
            name = Path(path).name
            if not name.endswith(".dylib") or name.casefold() in names:
                raise ValueError(f"Unsupported or colliding external image name: {name}")
            names[name.casefold()] = path
    return [images[path] for path in sorted(reached)]


def destination(source, output):
    # Refuse existing paths (including dangling symlinks) without touching them.
    if output.exists() or output.is_symlink():
        raise FileExistsError(f"Output already exists: {output}")
    output = output.parent.resolve(strict=True) / output.name
    source = source.resolve(strict=True)
    if output.is_relative_to(source) or source.is_relative_to(output):
        raise ValueError("Output and source bundle must not contain each other")
    for installed in (Path.home() / "Library/Input Methods", Path("/Library/Input Methods")):
        if output.is_relative_to(installed.resolve()):
            raise ValueError("Packaging cannot write to an input-source installation directory")
    return output


def loader_name(loader, target):
    return "@loader_path/" + os.path.relpath(target, loader.parent)


def sign(bundle):
    for library in sorted((bundle / "Contents/Frameworks").glob("*.dylib")):
        audit.command("/usr/bin/codesign", "--force", "--sign", "-", str(library))
        audit.command("/usr/bin/codesign", "--verify", "--strict", str(library))
    for helper in audit.helper_executables(bundle):
        audit.command("/usr/bin/codesign", "--force", "--sign", "-", str(helper))
        audit.command("/usr/bin/codesign", "--verify", "--strict", str(helper))
    for app in sorted(bundle.rglob("*.app"), key=lambda p: len(p.parts), reverse=True) + [bundle]:
        audit.command("/usr/bin/codesign", "--force", "--sign", "-", str(app))
        audit.command("/usr/bin/codesign", "--verify", "--strict", str(app))


def stage(source, output, source_cache=None):
    source = source.resolve(strict=True)
    output = destination(source, output)
    if any(path.is_symlink() for path in source.rglob("*")):
        raise ValueError("Symlinks in the source bundle require explicit review")
    expected_schemas = {"default.yaml", "inkora_pinyin.schema.yaml", "pinyin_simp.dict.yaml"}
    schemas = source / "Contents/Resources/schemas"
    if {str(path.relative_to(schemas)) for path in schemas.rglob("*") if path.is_file()} != expected_schemas:
        raise ValueError("Only the accepted bootstrap shared-data files may be staged")
    if (source / "Contents/Frameworks").exists():
        raise ValueError("Expected a fresh developer bundle without staged frameworks")
    with (source / "Contents/Info.plist").open("rb") as stream:
        if plistlib.load(stream).get("CFBundleIdentifier") != "org.inkora.inputmethod.Inkora":
            raise ValueError("Expected the Inkora developer bundle identity")
    report = audit.inventory(source)
    if not all(item["valid"] for item in report["signatures"]):
        raise ValueError("Source bundle signatures must verify")
    images = static_images(report)
    validated_materials = materials.validate(images, source, source_cache)
    output.mkdir(mode=0o700)
    try:
        bundle = output / "Inkora.app"
        audit.command("/usr/bin/ditto", str(source), str(bundle))
        frameworks = bundle / "Contents/Frameworks"
        frameworks.mkdir()
        mapping = {}
        for image in images:
            original = Path(image["path"])
            target = bundle / original.relative_to(source) if image["bundled"] else frameworks / original.name
            if not image["bundled"]:
                shutil.copyfile(original, target)
            if digest(target) != image["sha256"]:
                raise ValueError(f"Source changed during copy: {original}")
            mapping[str(original)] = target
        for image in images:
            target = mapping[image["path"]]
            target.chmod(0o755)
            args = ["/usr/bin/install_name_tool"]
            for rpath in dict.fromkeys(image["rpaths"]):
                args += ["-delete_rpath", rpath]
            changes = {}
            for edge in report["loads"]:
                if edge["loader"] == image["path"] and edge["resolved"]:
                    name = loader_name(target, mapping[edge["resolved"]])
                    if edge["name"] in changes and changes[edge["name"]] != name:
                        raise ValueError("Executable-dependent resolution is ambiguous")
                    changes[edge["name"]] = name
            for old, new in changes.items():
                args += ["-change", old, new]
            if not image["bundled"]:
                args += ["-id", "@rpath/" + target.name]
            if len(args) > 1:
                audit.command(*args, str(target))
        retained_materials = materials.retain(bundle, output, validated_materials)
        sign(bundle)
        final = audit.inventory(bundle)
        if not final["observed_dependency_graph_portable"] or not all(s["valid"] for s in final["signatures"]):
            raise ValueError("Staged dependency graph or signatures failed verification")
        if final["observed_rime_plugin_candidates"]:
            raise ValueError("Bootstrap staging must not include auto-discovered plugins")
        for image in images:
            if digest(Path(image["path"])) != image["sha256"]:
                raise ValueError("Source image changed during staging")
        write_json(output / "inventory.json", final)
        manifest = {
            "format_version": 2, "scope": "Local bootstrap development artifact; not a release approval",
            "architecture": images[0]["architecture"], "bundle": "Inkora.app",
            "source_images": images,
            "packaged_images": [{"path": str(target.relative_to(output)), "sha256": digest(target)} for target in mapping.values()],
            "excluded_plugin_candidates": [path for path in report["observed_rime_plugin_candidates"] if path not in mapping],
            "ice_data_included": (bundle / "Contents/Resources/ice").is_dir(),
            "ice_runtime_verification": "Pending; portable diagnostics exercise bootstrap only",
            "license_source_review": "Pending",
            "third_party_materials": retained_materials,
            "developer_id_notarization": "Pending", "clean_machine_acceptance": "Pending",
        }
        write_json(output / "manifest.json", manifest)
        return bundle
    except BaseException as error:
        write_json(output / "failure.json", {"error": str(error), "partial_output_retained": True})
        raise


def traced(args, allowed, log):
    # Trace fixed diagnostics only. Scrub loader overrides; never monitor an IME
    # session or client text. Only image paths from these child processes persist.
    environment = {k: v for k, v in os.environ.items() if not k.startswith("DYLD_")}
    environment["DYLD_PRINT_LIBRARIES"] = "1"
    result = subprocess.run([str(x) for x in args], env=environment, capture_output=True, text=True, timeout=60)
    log.with_suffix(".stdout").write_text(result.stdout)
    log.with_suffix(".stderr").write_text(result.stderr)
    loaded = []
    for line in result.stderr.splitlines():
        if line.startswith("dyld[") and "> " in line:
            path = line.split("> ", 1)[1]
            if not audit.system_path(path):
                resolved = Path(path).resolve(strict=True)
                if not any(resolved.is_relative_to(root) for root in allowed):
                    raise ValueError(f"Diagnostic loaded an image outside the staged artifact: {resolved}")
                loaded.append(str(resolved))
    if result.returncode or not any(Path(p).name.startswith("librime.") for p in loaded):
        raise ValueError(f"Diagnostic failed or produced no Rime image trace: {log}")
    return {"exit_code": result.returncode, "loaded_non_system_images": sorted(set(loaded))}


def verify(bundle, output, label):
    carrier = output / (label + "-BundleCheck.app")
    executable = carrier / "Contents/MacOS/Inkora"
    executable.parent.mkdir(parents=True)
    original = bundle / "Contents/MacOS/Inkora"
    shutil.copyfile(original, executable)
    executable.chmod(0o755)
    shutil.copyfile(Path(__file__).resolve().parent.parent / "resources/macos/BundleCheck.plist", carrier / "Contents/Info.plist")
    loads, _, _ = audit.inspect(original)
    args = ["/usr/bin/install_name_tool"]
    for load in loads:
        if not audit.system_path(load["name"]):
            target = audit.resolve(load["name"], original, original, [])
            if target is None or not target.is_relative_to(bundle):
                raise ValueError("Diagnostic carrier requires fully bundled loads")
            args += ["-change", load["name"], loader_name(executable, target)]
    audit.command(*args, str(executable))
    audit.command("/usr/bin/codesign", "--force", "--sign", "-", str(carrier))
    audit.command("/usr/bin/codesign", "--verify", "--strict", str(carrier))
    config = output / (label + "-preferences.json")
    write_json(config, {"version": 3, "profile": "bootstrap"})
    previous_config = config.read_bytes()
    settings = bundle / "Contents/Applications/Inkora Settings.app/Contents/MacOS/InkoraSettings"
    checks = {
        "main_loader": traced([original, "--help"], [bundle], output / (label + "-loader")),
        "bootstrap_conversion_and_endpoint": traced([executable, "--check-bundle", bundle], [bundle, carrier], output / (label + "-engine")),
        "settings_native_pages": traced([settings, "--native-check", "--config", config], [bundle], output / (label + "-settings")),
    }
    if config.read_bytes() != previous_config:
        raise ValueError("Diagnostic modified its configuration")
    return checks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--output", type=Path, required=True, help="New staging directory; existing paths are refused")
    parser.add_argument("--verify", action="store_true", help="Run fixed diagnostics in original and relocated bundles")
    parser.add_argument("--source-cache", type=Path, help="Offline verified archives to retain in the output's Sources directory")
    options = parser.parse_args()
    os.umask(0o077)
    bundle = stage(options.bundle, options.output, options.source_cache)
    if options.verify:
        output = bundle.parent
        try:
            checks = {"original": verify(bundle, output, "original")}
            relocated = output / "Relocated With Spaces/Inkora Test.app"
            relocated.parent.mkdir()
            audit.command("/usr/bin/ditto", str(bundle), str(relocated))
            checks["relocated"] = verify(relocated, output, "relocated")
            if not audit.inventory(relocated)["observed_dependency_graph_portable"]:
                raise ValueError("Relocated dependency graph failed")
            write_json(output / "runtime-checks.json", checks)
        except BaseException as error:
            write_json(output / "verification-failure.json", {"error": str(error), "partial_output_retained": True})
            raise
    print(f"Staged local bootstrap test bundle: {bundle}; release acceptance remains Pending")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, RuntimeError, plistlib.InvalidFileException, subprocess.TimeoutExpired) as error:
        print(f"portable bundle: {error}", file=sys.stderr)
        sys.exit(1)
