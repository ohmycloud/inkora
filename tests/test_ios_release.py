"""iOS distribution policy and failure tests; no real signing or installation."""
import contextlib
import datetime as dt
import hashlib
import io
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import ios_release as release

NOW = dt.datetime(2026, 12, 7, tzinfo=dt.timezone.utc)
CERT = b"fixture certificate A"
OTHER_CERT = b"fixture certificate B"
CERT_HASH = hashlib.sha1(CERT).hexdigest().upper()


def profile(bundle="dev.inkora.ios", cert=CERT, team="TEAM000001", prefix="PREFIX0001"):
    return release.Profile(Path(bundle + ".mobileprovision"), b"fixture CMS", {
        "UUID": bundle, "Platform": ["iOS"], "TeamIdentifier": [team],
        "ApplicationIdentifierPrefix": [prefix], "DeveloperCertificates": [cert],
        "ExpirationDate": dt.datetime(2099, 1, 1), "ProvisionedDevices": ["device-1"],
        "Entitlements": {"application-identifier": prefix + "." + bundle,
            "com.apple.developer.team-identifier": team, "get-task-allow": True,
            "keychain-access-groups": [prefix + ".*"], "com.apple.security.application-groups": ["group.unused"]}})


def device(identifier="id-1", udid="device-1", reality="physical", state="connected"):
    return {"identifier": identifier, "properties": {
        "hardware": {"udid": udid, "platform": "iOS", "reality": reality},
        "state": {"name": identifier, "developerModeStatus": {"enabled": {"mode": 1}}},
        "software": {"osVersionNumber": {"stringValue": "27.2.1"}},
        "connection": {"state": state, "pairingState": "paired"}}}


class ProvisioningPolicy(unittest.TestCase):
    def test_prefix_is_independent_of_team_and_capabilities_are_not_copied(self):
        entitlements = release.profile_entitlements(profile(), "dev.inkora.ios", "device-1", now=NOW)
        self.assertEqual(entitlements, {"application-identifier": "PREFIX0001.dev.inkora.ios",
            "com.apple.developer.team-identifier": "TEAM000001", "get-task-allow": True})

    def test_expired_wrong_bundle_device_platform_and_team_are_refused(self):
        cases = [lambda d: d.update(ExpirationDate=dt.datetime(2026, 12, 6)),
                 lambda d: d.update(Platform=["OSX"]),
                 lambda d: d.update(ProvisionedDevices=["other-device"]),
                 lambda d: d["Entitlements"].update({"application-identifier": "PREFIX0001.other.app"}),
                 lambda d: d["Entitlements"].update({"com.apple.developer.team-identifier": "WRONGTEAM0"}),
                 lambda d: d.update(ProvisionsAllDevices=True),
                 lambda d: d.update(ProvisionedDevices=[])]
        for mutate in cases:
            candidate = profile()
            mutate(candidate.data)
            with self.subTest(data=candidate.data), self.assertRaises(ValueError):
                release.profile_entitlements(candidate, "dev.inkora.ios", "device-1", now=NOW)

    def test_only_terminal_component_wildcard_is_accepted(self):
        candidate = profile("dev.inkora.*")
        release.profile_entitlements(candidate, "dev.inkora.ios", now=NOW)
        with self.assertRaises(ValueError):
            release.profile_entitlements(candidate, "dev.other.ios", now=NOW)
        candidate.data["Entitlements"]["application-identifier"] = "PREFIX0001.dev.*.ios"
        with self.assertRaises(ValueError):
            release.profile_entitlements(candidate, "dev.inkora.ios", now=NOW)

    def resolve(self, app, keyboard, available=None, flags=()):
        args = release.parser().parse_args(["deploy", *flags])
        files = {app.path: app, keyboard.path: keyboard}
        with patch.object(release, "identities", return_value=available or {CERT_HASH: "Fixture"}), \
             patch.object(release, "profile_paths", side_effect=[[app.path], [keyboard.path]]), \
             patch.object(release, "load_profile", side_effect=files.__getitem__):
            return release.signing_plan(args, {"udid": "device-1"})

    def test_both_profiles_must_allow_same_valid_certificate_and_team(self):
        app, keyboard = profile(), profile("dev.inkora.ios.keyboard")
        cert, selected = self.resolve(app, keyboard)
        self.assertEqual(cert, CERT_HASH)
        self.assertEqual([p for p, _ in selected], [app, keyboard])
        for bad in (profile("dev.inkora.ios.keyboard", cert=OTHER_CERT),
                    profile("dev.inkora.ios.keyboard", team="TEAM000002")):
            with self.assertRaises(ValueError):
                self.resolve(app, bad)

    def test_multiple_signing_certificates_require_explicit_selection(self):
        app, keyboard = profile(), profile("dev.inkora.ios.keyboard")
        app.data["DeveloperCertificates"].append(OTHER_CERT)
        keyboard.data["DeveloperCertificates"].append(OTHER_CERT)
        available = {CERT_HASH: "Fixture A", hashlib.sha1(OTHER_CERT).hexdigest().upper(): "Fixture B"}
        with self.assertRaisesRegex(ValueError, "ambiguous"):
            self.resolve(app, keyboard, available)


class DevicePolicy(unittest.TestCase):
    def test_current_and_legacy_shapes(self):
        current = device()
        expected = release.normalized_device(current)
        legacy = {"identifier": "id-1", "hardwareProperties": current["properties"]["hardware"],
                  "deviceProperties": {"name": "id-1", "osVersionNumber": "27.2.1", "developerModeStatus": "enabled"},
                  "connectionProperties": {"tunnelState": "connected", "pairingState": "paired"}}
        self.assertEqual(release.normalized_device(legacy), expected)

    def test_simulators_excluded_multiple_devices_refused(self):
        data = {"result": {"devices": [device(reality="simulated"), device()]}}
        self.assertEqual(release.choose_device(data)["identifier"], "id-1")
        data["result"]["devices"].append(device("id-2", "device-2"))
        with self.assertRaisesRegex(ValueError, "exactly one"):
            release.choose_device(data)
        self.assertEqual(release.choose_device(data, "device-2")["identifier"], "id-2")

    def test_unknown_udid_unpaired_and_older_os_are_refused(self):
        for change in (lambda p: p["hardware"].update(udid=""),
                       lambda p: p["connection"].update(pairingState="unpaired"),
                       lambda p: p["software"].update(osVersionNumber={"stringValue": "16.6"})):
            candidate = device()
            change(candidate["properties"])
            with self.assertRaises(ValueError):
                release.choose_device({"result": {"devices": [candidate]}})


class PackagingAndBoundaries(unittest.TestCase):
    def test_unsigned_package_and_build_only_never_touch_signing_or_device(self):
        for command in (["package"], ["deploy", "--build-only"]):
            with self.subTest(command=command), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                source = root / "Source.app"
                keyboard = source / "PlugIns/InkoraKeyboard.appex"
                keyboard.mkdir(parents=True)
                for bundle in (source, keyboard):
                    (bundle / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "original",
                        "CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "1"}))
                evidence = root / "zig-out/ios-iphoneos/build-report.json"
                evidence.parent.mkdir(parents=True)
                evidence.write_text("{}")
                for name in ("tools/ios_release.py", "scripts/package_ios.sh", "scripts/deploy_ios_device.sh"):
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(b"fixture automation input")
                with patch.object(release, "ROOT", root), \
                     patch.object(release, "build", return_value=(source, {"source_sha256": {}})), \
                     patch.object(release, "discover_device") as discover, \
                     patch.object(release, "signing_plan") as plan, \
                     patch.object(release, "provision") as provision, patch.object(release, "sign") as sign, \
                     patch.object(release, "install") as install, contextlib.redirect_stdout(io.StringIO()):
                    self.assertEqual(release.main(command), 0)
                    for operation in (discover, plan, provision, sign, install):
                        operation.assert_not_called()
                reports = list((root / "zig-out/ios-dist").glob("*/release-report.json"))
                self.assertEqual(len(reports), 1)
                report = json.loads(reports[0].read_text())
                self.assertFalse(report["signed"])
                self.assertFalse(report["installed"])
                self.assertFalse(report["launched"])

    def test_nested_signing_order_and_minimal_entitlements(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            app = work / "Inkora.app"
            keyboard = app / "PlugIns/InkoraKeyboard.appex"
            keyboard.mkdir(parents=True)
            a, k = profile(), profile("dev.inkora.ios.keyboard")
            plan = (CERT_HASH, [(p, release.profile_entitlements(p, b)) for p, b in zip((a, k), release.bundle_ids("dev.inkora.ios"))])
            commands = []
            def captured(command, **kwargs):
                return plistlib.dumps(plan[1][1 if command[-1] == keyboard else 0][1])
            with patch.object(release, "run", side_effect=lambda cmd, log: commands.append(cmd)), \
                 patch.object(release, "capture", side_effect=captured):
                release.sign(app, work, plan)
            signs = [c for c in commands if "--sign" in c]
            self.assertEqual([c[-1] for c in signs], [keyboard, app])
            self.assertTrue(all("--generate-entitlement-der" in c and "--deep" not in c for c in signs))
            self.assertEqual((keyboard / "embedded.mobileprovision").read_bytes(), k.raw)
            self.assertIn("--deep", commands[-1])

    def test_cached_build_rejects_changed_source_and_extra_product_files(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            core = root / "core.zig"
            core.write_bytes(b"original core")
            output = root / "zig-out/ios-iphoneos"
            app = output / "Inkora.app"
            app.mkdir(parents=True)
            binary = app / "Inkora"
            binary.write_bytes(b"reported product")
            report = {"sdk": "iphoneos", "signed": False,
                      "source_sha256": {"core.zig": release.sha(core)},
                      "product_sha256": {"Inkora": release.sha(binary)}}
            (output / "build-report.json").write_text(json.dumps(report))
            with patch.object(release, "ROOT", root), patch.object(release, "source_paths", return_value=[core]), \
                 patch.object(release, "verify_app"):
                self.assertEqual(release.verify_built_product()[0], app)
                core.write_bytes(b"changed core")
                with self.assertRaisesRegex(ValueError, "hash differs"):
                    release.verify_built_product()
                core.write_bytes(b"original core")
                (app / "unreported").write_bytes(b"extra")
                with self.assertRaisesRegex(ValueError, "inventory differs"):
                    release.verify_built_product()

    def test_provisioning_build_covers_both_targets_without_registering_or_installing(self):
        args = release.parser().parse_args(["deploy", "--team", "TEAM000001", "--bundle-id", "org.example.inkora"])
        with patch.object(release, "run") as run:
            release.provision(args, Path("work"), release.normalized_device(device()), {"resources": "resources"})
            command = run.call_args.args[0]
            self.assertIn("-allowProvisioningUpdates", command)
            self.assertIn("INKORA_APP_BUNDLE_ID=org.example.inkora", command)
            self.assertIn("INKORA_KEYBOARD_BUNDLE_ID=org.example.inkora.keyboard", command)
            self.assertNotIn("-allowProvisioningDeviceRegistration", command)
            self.assertNotIn("install", command)

    def test_staging_preserves_source_and_archive_contains_both_bundles(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "Source.app"
            keyboard = source / "PlugIns/InkoraKeyboard.appex"
            keyboard.mkdir(parents=True)
            for bundle in (source, keyboard):
                (bundle / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "original",
                    "CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "1"}))
                executable = bundle / "Binary"
                executable.write_bytes(b"fixture executable")
                executable.chmod(0o755)
            work = root / "work"
            work.mkdir()
            app = release.stage(source, work, release.bundle_ids("org.example.inkora"))
            self.assertEqual(plistlib.loads((source / "Info.plist").read_bytes())["CFBundleIdentifier"], "original")
            self.assertEqual(plistlib.loads((app / "PlugIns/InkoraKeyboard.appex/Info.plist").read_bytes())["CFBundleIdentifier"], "org.example.inkora.keyboard")
            ipa = release.archive(app, work, False)
            with zipfile.ZipFile(ipa) as archive:
                self.assertIsNone(archive.testzip())
                self.assertIn("Payload/Inkora.app/PlugIns/InkoraKeyboard.appex/Binary", archive.namelist())
                self.assertEqual(archive.getinfo("Payload/Inkora.app/Binary").external_attr >> 16 & 0o777, 0o755)
            with self.assertRaises(FileExistsError):
                release.archive(app, work, False)

    def test_read_only_check_never_builds_renews_signs_installs_or_writes(self):
        with patch.object(release, "discover_device", return_value=release.normalized_device(device())), \
             patch.object(release, "signing_plan", side_effect=ValueError("missing profiles")), \
             patch.object(release, "new_work") as work, patch.object(release, "build") as build, \
             patch.object(release, "provision") as provision, patch.object(release, "sign") as sign, \
             patch.object(release, "install") as install, contextlib.redirect_stdout(io.StringIO()), \
             contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(release.main(["deploy", "--check"]), 1)
            for operation in (work, build, provision, sign, install):
                operation.assert_not_called()

    def test_check_and_build_only_cannot_request_provisioning_updates(self):
        for mode in ("--check", "--build-only"):
            with patch.object(release, "discover_device") as discover, \
                 contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(release.main(["deploy", mode, "--allow-provisioning-updates"]), 1)
                discover.assert_not_called()

    def test_disconnected_device_cannot_be_installed(self):
        with patch.object(release, "run") as run:
            with self.assertRaises(ValueError):
                release.install(Path("Unused.app"), Path("unused"),
                    release.normalized_device(device(state="disconnected")), True, {})
            run.assert_not_called()

    def test_install_success_is_retained_when_launch_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            report = {"installed": False, "launched": False, "bundle_ids": ["dev.inkora.ios"]}
            with patch.object(release, "run", side_effect=[None, subprocess.CalledProcessError(1, "launch")]):
                with self.assertRaises(subprocess.CalledProcessError):
                    release.install(work / "Inkora.app", work, release.normalized_device(device()), True, report)
            result = json.loads((work / "release-report.json").read_text())
            self.assertTrue(result["installed"])
            self.assertFalse(result["launched"])

    def test_unmarked_output_and_previous_runs_are_preserved(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(release, "ROOT", Path(directory)):
            output = Path(directory) / "zig-out/ios-dist"
            output.mkdir(parents=True)
            existing = output / "previous.ipa"
            existing.write_bytes(b"previous bytes")
            with self.assertRaisesRegex(ValueError, "unmarked"):
                release.new_work()
            self.assertEqual(existing.read_bytes(), b"previous bytes")
            (output / ".inkora-ios-dist.json").write_text(json.dumps({"format": 1, "kind": "Inkora iOS packaging and deployment"}))
            first, second = release.new_work(), release.new_work()
            self.assertNotEqual(first, second)
            self.assertEqual(existing.read_bytes(), b"previous bytes")


if __name__ == "__main__":
    unittest.main()
