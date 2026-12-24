"""Portable staging policy tests; no input source or native process is started."""

import json
import io
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import portable_bundle as portable
import release_materials as materials
import release_preflight as preflight


def fixture():
    return {
        "executables": ["/app/main", "/app/settings"],
        "images": [
            {"path": path, "bundled": path.startswith("/app/"), "architecture": "arm64"}
            for path in ["/app/main", "/app/settings", "/lib/rime.dylib", "/lib/dependency.dylib", "/plugins/lua.dylib"]
        ],
        "loads": [
            {"loader": loader, "name": target, "resolved": target, "classification": "external"}
            for loader, target in [("/app/main", "/lib/rime.dylib"), ("/app/settings", "/lib/rime.dylib"), ("/lib/rime.dylib", "/lib/dependency.dylib"), ("/lib/dependency.dylib", "/lib/rime.dylib"), ("/plugins/lua.dylib", "/lib/dependency.dylib")]
        ],
    }


class PortablePolicy(unittest.TestCase):
    def test_static_closure_keeps_shared_and_cyclic_dependencies_without_plugins(self):
        paths = {i["path"] for i in portable.static_images(fixture())}
        self.assertEqual(paths, {"/app/main", "/app/settings", "/lib/rime.dylib", "/lib/dependency.dylib"})

    def test_standalone_apply_helper_is_a_separate_dependency_root(self):
        report = fixture()
        report["executables"].append("/app/Contents/Helpers/inkora-restart")
        report["images"].append({"path": "/app/Contents/Helpers/inkora-restart", "bundled": True, "architecture": "arm64"})
        report["images"].append({"path": "/lib/helper-only.dylib", "bundled": False, "architecture": "arm64"})
        report["loads"].append({"loader": "/app/Contents/Helpers/inkora-restart", "name": "helper-only.dylib", "resolved": "/lib/helper-only.dylib", "classification": "external"})
        paths = {i["path"] for i in portable.static_images(report)}
        self.assertIn("/app/Contents/Helpers/inkora-restart", paths)
        self.assertIn("/lib/helper-only.dylib", paths)

    def test_explicit_plugin_dependency_cannot_be_silently_dropped(self):
        report = fixture()
        report["loads"].append({"loader": "/lib/rime.dylib", "name": "lua.dylib", "resolved": "/plugins/lua.dylib", "classification": "external"})
        self.assertIn("/plugins/lua.dylib", {i["path"] for i in portable.static_images(report)})

    def test_unresolved_load_and_architecture_mismatch_fail_closed(self):
        report = fixture()
        report["loads"][0].update(classification="unresolved", resolved=None)
        with self.assertRaises(ValueError):
            portable.static_images(report)
        report = fixture()
        report["images"][3]["architecture"] = "x86_64"
        with self.assertRaises(ValueError):
            portable.static_images(report)

    def test_duplicate_library_names_fail_before_copy(self):
        report = fixture()
        report["images"].append({"path": "/other/RIME.dylib", "bundled": False, "architecture": "arm64"})
        report["loads"].append({"loader": "/app/main", "name": "other", "resolved": "/other/RIME.dylib", "classification": "external"})
        with self.assertRaises(ValueError):
            portable.static_images(report)

    def test_existing_outputs_and_symlinks_are_preserved(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            source = root / "Source.app"
            source.mkdir()
            output = root / "result"
            output.write_bytes(b"existing bytes")
            with self.assertRaises(FileExistsError):
                portable.destination(source, output)
            self.assertEqual(output.read_bytes(), b"existing bytes")
            dangling = root / "dangling"
            dangling.symlink_to(root / "missing")
            with self.assertRaises(FileExistsError):
                portable.destination(source, dangling)
            self.assertTrue(dangling.is_symlink())
            with self.assertRaises(ValueError):
                portable.destination(source, source / "nested")

    def test_loader_paths_support_spaces_without_host_search_paths(self):
        loader = Path("/package/Inkora.app/Contents/Applications/Inkora Settings.app/Contents/MacOS/InkoraSettings")
        target = Path("/package/Inkora.app/Contents/Frameworks/librime.1.dylib")
        name = portable.loader_name(loader, target)
        self.assertEqual((loader.parent / name.removeprefix("@loader_path/")).resolve(), target)

    def test_installation_paths_are_refused(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            source = root / "Source.app"
            source.mkdir()
            installed = root / "Library/Input Methods"
            installed.mkdir(parents=True)
            with patch.object(portable.Path, "home", return_value=root):
                with self.assertRaises(ValueError):
                    portable.destination(source, installed / "new-output")
            self.assertFalse((installed / "new-output").exists())

    def test_unreviewed_shared_data_is_refused_before_output_creation(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            source = root / "Source.app"
            schemas = source / "Contents/Resources/schemas"
            schemas.mkdir(parents=True)
            for schema in ["default.yaml", "inkora_pinyin.schema.yaml", "pinyin_simp.dict.yaml", "rime_ice.schema.yaml"]:
                (schemas / schema).write_bytes(b"fixed policy fixture")
            with self.assertRaises(ValueError):
                portable.stage(source, root / "output")
            self.assertFalse((root / "output").exists())

    def test_source_symlinks_are_refused_before_output_creation(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            source = root / "Source.app"
            source.mkdir()
            (source / "linked-resource").symlink_to(root / "missing")
            with self.assertRaises(ValueError):
                portable.stage(source, root / "output")
            self.assertFalse((root / "output").exists())

    def test_manifest_writer_refuses_overwrite(self):
        with tempfile.TemporaryDirectory() as name:
            path = Path(name) / "manifest.json"
            portable.write_json(path, {"value": 1})
            with self.assertRaises(FileExistsError):
                portable.write_json(path, {"value": 2})
            self.assertEqual(json.loads(path.read_text()), {"value": 1})


def material_fixture(root):
    notice = root / "notice.txt"
    notice.write_bytes(b"upstream copyright and license\n")
    bundle = root / "Source.app"
    bundle.mkdir()
    (bundle / "dictionary").write_bytes(b"accepted fixed dictionary")
    manifest = {
        "format_version": 1, "redistribution_review": "Pending",
        "components": [{"id": "library", "library": {"name": "library.dylib", "sha256": "binary-pin"},
                        "materials": [{"path": "notice.txt", "sha256": materials.sha(notice.read_bytes())}],
                        "source_archive": {"file": "source.tar.gz", "url": "https://example.invalid/pinned-source", "sha256": materials.sha(b"source archive bytes")}}],
        "build_inputs": [], "bundle_inputs": [{"path": "dictionary", "sha256": materials.sha((bundle / "dictionary").read_bytes())}],
        "remaining_reviews": ["Complete build and distribution review"],
    }
    path = root / materials.MANIFEST
    path.parent.mkdir(parents=True)
    path.write_text(json.dumps(manifest))
    images = [{"path": "/reviewed/library.dylib", "bundled": False, "sha256": "binary-pin"}]
    return bundle, images


class ReleaseMaterialsPolicy(unittest.TestCase):
    def test_checked_in_materials_are_present_and_hash_pinned(self):
        manifest, files = materials.load()
        self.assertEqual(sum("library" in c for c in manifest["components"]), 8)
        self.assertEqual(sum("source_archive" in c for c in manifest["components"]), 8)
        self.assertIn("src/core/rime_palette_data.zig", files)
        self.assertEqual(manifest["redistribution_review"], "Pending")

    def test_notice_drift_and_missing_notices_fail(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            bundle, images = material_fixture(root)
            (root / "notice.txt").write_bytes(b"different license")
            with self.assertRaises(ValueError):
                materials.validate(images, bundle, root=root)
            (root / "notice.txt").unlink()
            with self.assertRaises(FileNotFoundError):
                materials.validate(images, bundle, root=root)

    def test_new_dependency_or_same_name_with_changed_bytes_requires_review(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            bundle, images = material_fixture(root)
            with self.assertRaises(ValueError):
                materials.validate(images + [{"path": "/extra/unreviewed.dylib", "bundled": False, "sha256": "new"}], bundle, root=root)
            images[0]["sha256"] = "rebuilt without refreshed evidence"
            with self.assertRaises(ValueError):
                materials.validate(images, bundle, root=root)

    def test_bundle_data_change_requires_new_material_review(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            bundle, images = material_fixture(root)
            (bundle / "dictionary").write_bytes(b"another data profile")
            with self.assertRaises(ValueError):
                materials.validate(images, bundle, root=root)

    def test_material_traversal_and_symlinks_are_refused(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            material_fixture(root)
            with self.assertRaises(ValueError):
                materials.read_pinned(root, "../outside", "unused")
            (root / "linked").symlink_to(root / "notice.txt")
            with self.assertRaises(ValueError):
                materials.read_pinned(root, "linked", materials.sha((root / "notice.txt").read_bytes()))

    def test_symlinked_manifest_is_refused(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            material_fixture(root)
            manifest = root / materials.MANIFEST
            original = root / "original-manifest.json"
            manifest.rename(original)
            manifest.symlink_to(original)
            with self.assertRaises(ValueError):
                materials.load(root)

    def test_source_cache_must_be_complete_and_unchanged(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            bundle, images = material_fixture(root)
            cache = root / "cache"
            cache.mkdir()
            with self.assertRaises(FileNotFoundError):
                materials.validate(images, bundle, cache, root)
            (cache / "source.tar.gz").write_bytes(b"wrong version")
            with self.assertRaises(ValueError):
                materials.validate(images, bundle, cache, root)

    def test_retention_preserves_notice_and_archive_bytes_with_pending_review(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            bundle, images = material_fixture(root)
            cache = root / "cache"
            cache.mkdir()
            (cache / "source.tar.gz").write_bytes(b"source archive bytes")
            output = root / "output"
            output.mkdir()
            (bundle / "Contents/Resources").mkdir(parents=True)
            report = materials.retain(bundle, output, materials.validate(images, bundle, cache, root))
            self.assertEqual((bundle / "Contents/Resources/release-materials/notice.txt").read_bytes(), (root / "notice.txt").read_bytes())
            self.assertEqual((output / "Sources/source.tar.gz").read_bytes(), (cache / "source.tar.gz").read_bytes())
            self.assertEqual(report["redistribution_review"], "Pending")
            self.assertEqual(len(report["source_archives"]), 1)

    def test_offline_retention_does_not_fetch_sources(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            bundle, images = material_fixture(root)
            (bundle / "Contents/Resources").mkdir(parents=True)
            with patch.object(materials.urllib.request, "urlopen", side_effect=AssertionError("Packaging must be offline")):
                report = materials.retain(bundle, root, materials.validate(images, bundle, root=root))
            self.assertEqual(report["source_archives"], [])
            self.assertEqual(report["source_archive_references"], 1)

    def test_explicit_source_fetch_checks_bytes_and_refuses_existing_output(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            material_fixture(root)
            output = root / "sources"
            with patch.object(materials.urllib.request, "urlopen", return_value=io.BytesIO(b"source archive bytes")):
                self.assertEqual(len(materials.fetch(output, root)), 1)
            with patch.object(materials.urllib.request, "urlopen", side_effect=AssertionError("No download on output collision")):
                with self.assertRaises(FileExistsError):
                    materials.fetch(output, root)
            self.assertEqual((output / "source.tar.gz").read_bytes(), b"source archive bytes")

    def test_failed_fetch_retains_failure_evidence_without_a_bad_archive(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            material_fixture(root)
            output = root / "sources"
            with patch.object(materials.urllib.request, "urlopen", return_value=io.BytesIO(b"changed upstream bytes")):
                with self.assertRaises(ValueError):
                    materials.fetch(output, root)
            self.assertTrue((output / "failure.json").is_file())
            self.assertFalse((output / "source.tar.gz").exists())


def compatibility_fixture():
    images = [{"path": path, "architecture": "arm64", "platform": "macOS", "minimum_macos": minimum}
              for path, minimum in [("main", "27.2.1"), ("settings", "27.0"), ("library", "27.2")]]
    apps = [{"path": ".", "minimum_macos": "27.2.1", "requires": ["main", "library"]},
            {"path": "Settings.app", "minimum_macos": "27.2", "requires": ["settings", "library"]}]
    return images, apps


class ReleasePreflightPolicy(unittest.TestCase):
    def test_modern_and_legacy_macos_deployment_commands(self):
        modern = "Load command 0\n cmd LC_BUILD_VERSION\n cmdsize 32\n platform 1\n minos 27.2.1\n sdk 27.2\n ntools 1\n"
        self.assertEqual(preflight.deployment(modern)["minimum_macos"], "27.2.1")
        self.assertEqual(preflight.deployment(modern.replace("platform 1", "platform MACOS"))["platform"], "macOS")
        legacy = "Load command 1\n cmd LC_VERSION_MIN_MACOSX\n cmdsize 16\n version 10.15\n sdk 11.0\n"
        self.assertEqual(preflight.deployment(legacy)["minimum_macos"], "10.15")

    def test_missing_ambiguous_and_malformed_deployment_metadata_fail_closed(self):
        command = "Load command 0\n cmd LC_BUILD_VERSION\n platform 1\n minos 27.2\n sdk 27.2\n"
        for details in ["no deployment commands", command + command, command.replace("minos 27.2", "minos 0.0"), command.replace("minos 27.2", "minos 27.x"), command.replace(" sdk 27.2\n", "")]:
            with self.subTest(details=details):
                with self.assertRaises(ValueError):
                    preflight.deployment(details)

    def test_numeric_patch_version_comparison_and_per_app_closures(self):
        self.assertGreater(preflight.version("27.2.10"), preflight.version("27.2.9"))
        images, apps = compatibility_fixture()
        result = preflight.compatibility(images, apps, "arm64", "27.2.1")
        self.assertTrue(result["passed"])
        self.assertEqual(result["effective_minimum_macos"], "27.2.1")

    def test_newer_dependency_cannot_be_hidden_by_an_older_plist(self):
        images, apps = compatibility_fixture()
        images[2]["minimum_macos"] = "28.0"
        result = preflight.compatibility(images, apps, "arm64", "27.2.1")
        self.assertFalse(result["passed"])
        self.assertEqual(result["effective_minimum_macos"], "28.0.0")
        self.assertTrue(any("dependencies" in x for x in result["issues"]))

    def test_companion_minimum_must_be_covered_by_outer_app(self):
        images, apps = compatibility_fixture()
        apps[1]["minimum_macos"] = "28.0"
        result = preflight.compatibility(images, apps, "arm64", "28.0")
        self.assertFalse(result["passed"])
        self.assertTrue(any("Outer app" in x for x in result["issues"]))

    def test_older_requested_os_and_other_architecture_are_rejected(self):
        images, apps = compatibility_fixture()
        self.assertFalse(preflight.compatibility(images, apps, "arm64", "27.2")["passed"])
        self.assertFalse(preflight.compatibility(images, apps, "x86_64", "27.2.1")["passed"])
        images[2]["architecture"] = "x86_64"
        self.assertFalse(preflight.compatibility(images, apps, "arm64", "27.2.1")["passed"])

    def test_non_macos_platform_cannot_pass_same_architecture_check(self):
        images, apps = compatibility_fixture()
        images[2]["platform"] = "2"
        self.assertFalse(preflight.compatibility(images, apps, "arm64", "27.2.1")["passed"])

    def test_signed_metadata_distinguishes_adhoc_from_distribution_properties(self):
        ad_hoc = "CodeDirectory v=20400 size=100 flags=0x2(adhoc) hashes=2\nSignature=adhoc\nTeamIdentifier=not set\n"
        result = preflight.signature_metadata(ad_hoc)
        self.assertTrue(result["ad_hoc"])
        self.assertFalse(result["hardened_runtime"])
        self.assertIsNone(result["team_fingerprint"])
        developer = "CodeDirectory v=20500 size=100 flags=0x10000(runtime) hashes=2\nAuthority=Developer ID Application: Fixed Test Name\nTeamIdentifier=FIXEDTEST\nTimestamp=Fixed timestamp\n"
        result = preflight.signature_metadata(developer)
        self.assertTrue(result["developer_id_application"] and result["hardened_runtime"] and result["secure_timestamp"])
        self.assertNotIn("FIXEDTEST", json.dumps(result))
        self.assertNotIn("Fixed Test Name", json.dumps(result))
        self.assertFalse(preflight.signature_metadata("unavailable")["metadata_present"])

    def test_unreferenced_macho_resources_are_detected(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            main = root / "main"
            main.write_bytes(bytes.fromhex("cffaedfe") + b"fixed Mach-O header fixture")
            extra = root / "extra"
            extra.write_bytes(bytes.fromhex("cffaedfe") + b"unreviewed Mach-O fixture")
            (root / "notice").write_bytes(b"plain text")
            self.assertEqual(preflight.unknown_images(root, {str(main.resolve())}), ["extra"])

    def test_report_cannot_modify_bundle_or_installation_directories(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            bundle = root / "Inkora.app"
            bundle.mkdir()
            with self.assertRaises(ValueError):
                preflight.output_path(bundle, bundle / "report.json")
            installed = root / "Library/Input Methods"
            installed.mkdir(parents=True)
            with patch.object(preflight.Path, "home", return_value=root):
                with self.assertRaises(ValueError):
                    preflight.output_path(bundle, installed / "report.json")
            self.assertEqual(preflight.output_path(bundle, root / "report.json"), root.resolve() / "report.json")

    def test_local_success_never_promotes_pending_release_gates(self):
        report = {"compatibility": {"passed": True}, "release_ready": False}
        self.assertEqual(preflight.exit_status(report), 0)
        self.assertEqual(preflight.exit_status(report, require_release=True), 2)
        report["compatibility"]["passed"] = False
        self.assertEqual(preflight.exit_status(report), 2)


if __name__ == "__main__":
    unittest.main()
