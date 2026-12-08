"""Deployment policy regressions; never install on a real Android device."""
import contextlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import android_release as release
import build_android as builder

DEVICES = "List of devices attached\nphone-a device product:fixture model:Phone\n"
BADGING = """package: name='dev.inkora.android' versionCode='2' versionName='0.1.1-dev'
sdkVersion:'29'
targetSdkVersion:'36'
launchable-activity: name='dev.inkora.android.SetupActivity' label='Inkora'
native-code: 'arm64-v8a'
"""


class DevicePolicy(unittest.TestCase):
    def test_one_authorized_phone_is_selected_and_emulators_are_excluded(self):
        output = DEVICES + "emulator-5554 device\nphone-b unauthorized\nphone-c offline\n"
        self.assertEqual(release.choose_device(output), {"serial": "phone-a", "state": "device"})

    def test_multiple_phones_require_exact_serial(self):
        output = DEVICES + "phone-b device\n"
        with self.assertRaisesRegex(ValueError, "--device"):
            release.choose_device(output)
        self.assertEqual(release.choose_device(output, "phone-b")["serial"], "phone-b")
        with self.assertRaises(ValueError):
            release.choose_device(output, "phone")

    def test_offline_unauthorized_missing_and_malformed_devices_are_refused(self):
        for state in ("offline", "unauthorized", "recovery"):
            with self.subTest(state=state), self.assertRaisesRegex(ValueError, state):
                release.choose_device("phone-a " + state, "phone-a")
        for output in ("List of devices attached\n", "emulator-5554 device\n", "bad;command device\n"):
            with self.subTest(output=output), self.assertRaises(ValueError):
                release.choose_device(output)

    def discover(self, api="36", abis="arm64-v8a,armeabi-v7a", emulator=""):
        values = {"ro.build.version.sdk": api, "ro.product.cpu.abilist": abis, "ro.kernel.qemu": emulator}
        commands = []
        def run(command, **kwargs):
            commands.append(command)
            return DEVICES if command[1] == "devices" else values[command[-1]]
        with patch.object(release, "run", side_effect=run):
            result = release.discover_device(Path("adb"), None)
        self.assertTrue(all(c[1:4] == ["-s", "phone-a", "shell"] for c in commands[1:]))
        return result

    def test_live_api_abi_and_emulator_properties_are_checked(self):
        self.assertEqual(self.discover()["api"], 36)
        for kwargs in ({"api": "28"}, {"api": "unknown"}, {"abis": "x86_64"}, {"emulator": "1"}):
            with self.subTest(kwargs=kwargs), self.assertRaises(ValueError):
                self.discover(**kwargs)


class ToolchainPolicy(unittest.TestCase):
    def test_existing_native_report_discovers_sdk_ndk_and_trimmed_jdk(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sdk, prefix = root / "sdk", root / "native"
            ndk = sdk / "ndk/28.2.13676358"
            files = [ndk / "build/cmake/android.toolchain.cmake", ndk / "source.properties",
                sdk / "platforms/android-33-ext4/android.jar", sdk / "platforms/android-9/android.jar"]
            files += [sdk / "openjdk/bin" / n for n in ("java", "javac", "keytool")]
            files += [sdk / "build-tools/33.0.1" / n for n in ("aapt2", "zipalign", "lib/d8.jar", "lib/apksigner.jar")]
            for path in files:path.parent.mkdir(parents=True, exist_ok=True);path.touch()
            (ndk / "toolchains/llvm/prebuilt/darwin-x86_64/sysroot").mkdir(parents=True)
            prefix.mkdir()
            (prefix / "native-report.json").write_text(json.dumps({"ndk": str(ndk)}))
            with patch.dict(release.os.environ, {}, clear=True):
                args = release.parser().parse_args(["--native-prefix", str(prefix)])
                tc = release.toolchain(args)
            self.assertEqual(tc["sdk"], sdk.resolve())
            self.assertEqual(tc["platform"], "android-33-ext4")
            self.assertEqual(tc["build_tools"], "33.0.1")
            self.assertEqual(tc["signer"][1], "-jar")
            args.sdk = root / "missing"
            with self.assertRaises(ValueError):release.toolchain(args)

    def test_source_inventory_includes_shared_core_and_new_files(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            files = ["src/core/app.zig", "src/engines/rime/rime.h", "src/platform/android/jni.c",
                     "android/AndroidManifest.xml", "third_party/licenses/license.txt"]
            for name in files:
                path = root / name;path.parent.mkdir(parents=True, exist_ok=True);path.touch()
            with patch.object(builder, "ROOT", root), patch.object(builder, "SOURCES", {}):
                before = set(builder.source_paths())
                added = root / "src/core/added.zig";added.touch()
                self.assertEqual(set(builder.source_paths()) - before, {added})
            self.assertEqual({str(p.relative_to(root)) for p in before}, set(files))


class IntegrityPolicy(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.source = self.root / "core.zig"
        self.source.write_bytes(b"current core")
        self.apk = self.root / "Inkora.apk"
        self.apk.write_bytes(b"signed fixture APK")
        manifest = self.root / "android/AndroidManifest.xml"
        manifest.parent.mkdir()
        manifest.write_text('<manifest xmlns:android="http://schemas.android.com/apk/res/android" android:versionCode="2"/>')
        self.report = {"format": 2, "kind": "Inkora Android debug APK", "apk_sha256": release.sha(self.apk),
                       "source_sha256": {"core.zig": release.sha(self.source)}}
        self.save()
        self.tc = dict(java=self.root / "jdk", tools=self.root / "tools", signer=["apksigner"])
        self.stack = contextlib.ExitStack()
        self.addCleanup(self.stack.close)
        self.stack.enter_context(patch.object(release, "ROOT", self.root))
        self.stack.enter_context(patch.object(release, "source_paths", return_value=[self.source]))
        self.commands = []
        def run(command, *args, **kwargs):
            self.commands.append(command)
            return BADGING if "badging" in command else "verified"
        self.stack.enter_context(patch.object(release, "run", side_effect=run))

    def save(self):
        self.apk.with_suffix(".json").write_text(json.dumps(self.report))

    def verify(self):
        return release.verify_apk(self.apk, self.tc, self.root)

    def test_current_apk_signature_alignment_and_actual_metadata_are_verified(self):
        self.assertEqual(self.verify(), self.report)
        self.assertEqual(self.commands[0][1:4], ["verify", "--verbose", "--print-certs"])
        self.assertIn("16384", self.commands[1])

    def test_changed_source_and_new_source_inventory_are_refused(self):
        self.source.write_bytes(b"changed core")
        with self.assertRaisesRegex(ValueError, "Source hash"):
            self.verify()
        self.source.write_bytes(b"current core")
        added = self.root / "new.zig"
        added.write_bytes(b"new source")
        with patch.object(release, "source_paths", return_value=[self.source, added]), self.assertRaisesRegex(ValueError, "inventory"):
            self.verify()
        self.assertEqual(self.commands, [])

    def test_modified_apk_old_report_and_unexpected_source_keys_are_refused(self):
        for mutate in (lambda d: d.update(apk_sha256="wrong"), lambda d: d.update(format=1),
                       lambda d: d["source_sha256"].update({"../outside": "unread"})):
            original = json.loads(json.dumps(self.report))
            mutate(self.report)
            self.save()
            with self.assertRaises(ValueError):
                self.verify()
            self.report = original
        self.assertEqual(self.commands, [])

    def test_wrong_package_version_abi_and_launcher_are_refused(self):
        for a, b in (("dev.inkora.android'", "other.app'"), ("versionCode='2'", "versionCode='1'"),
                     ("arm64-v8a", "x86_64"), ("sdkVersion:'29'", "sdkVersion:'28'"),
                     ("targetSdkVersion:'36'", "targetSdkVersion:'33'"), ("SetupActivity", "OtherActivity")):
            with patch.object(release, "run", return_value=BADGING.replace(a, b)), self.assertRaises(ValueError):
                self.verify()


class InstallationPolicy(unittest.TestCase):
    def exercise(self, launch=True, failure=None):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            report = {"installed": False, "launched": False}
            commands = []
            def run(command, *args, **kwargs):
                commands.append(command)
                if "install" in command:
                    if failure == "install":return "Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]"
                    return "Performing Streamed Install\nSuccess\n"
                if "path" in command:return "package:/data/app/fixture/base.apk\n"
                if failure == "launch":return "Error: Activity not started"
                return "Starting: Intent\nStatus: ok\nActivity: dev.inkora.android/.SetupActivity\n"
            with patch.object(release, "run", side_effect=run):
                if failure:
                    with self.assertRaises(ValueError):
                        release.install("adb", {"serial": "phone-a"}, work / "Inkora.apk", work, report, launch)
                else:
                    release.install("adb", {"serial": "phone-a"}, work / "Inkora.apk", work, report, launch)
            retained = json.loads((work / "release-report.json").read_text())
            return commands, retained

    def test_update_install_uses_one_serial_and_launches_only_setup(self):
        commands, report = self.exercise()
        self.assertTrue(report["installed"] and report["launched"])
        self.assertTrue(all(c[1:3] == ["-s", "phone-a"] for c in commands))
        self.assertEqual(commands[0][3:5], ["install", "-r"])
        self.assertEqual(commands[-1][3:], ["shell", "am", "start", "-W", "-n", release.ACTIVITY])
        for forbidden in ("uninstall", "clear", "ime", "settings", "-g", "-d"):
            self.assertFalse(any(forbidden in command for command in commands))

    def test_no_launch_only_installs_and_queries_package(self):
        commands, report = self.exercise(launch=False)
        self.assertTrue(report["installed"])
        self.assertFalse(report["launched"])
        self.assertEqual(len(commands), 2)

    def test_launch_failure_preserves_confirmed_installation(self):
        commands, report = self.exercise(failure="launch")
        self.assertTrue(report["installed"])
        self.assertFalse(report["launched"])

    def test_install_failure_never_launches_uninstalls_or_retries(self):
        commands, report = self.exercise(failure="install")
        self.assertEqual(len(commands), 1)
        self.assertFalse(report["installed"] or report["launched"])
        self.assertIn("not yet confirmed", report["installation_status"])


class CommandBoundaries(unittest.TestCase):
    def test_check_never_builds_verifies_or_installs(self):
        with patch.object(release, "toolchain", return_value={"sdk": Path("sdk")}), \
             patch.object(release, "required", return_value=Path("adb")), \
             patch.object(release, "discover_device", return_value={"serial": "phone-a", "api": 36}), \
             patch.object(release, "build") as build, patch.object(release, "verify_apk") as verify, \
             patch.object(release, "install") as install, contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(release.main(["--check"]), 0)
            for operation in (build, verify, install):operation.assert_not_called()

    def test_build_only_never_invokes_adb_and_retains_unique_products(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            apk = root / "fixture.apk"
            apk.write_bytes(b"fixture")
            for name in ("tools/android_release.py", "scripts/deploy_android_device.sh"):
                path = root / name;path.parent.mkdir(parents=True, exist_ok=True);path.write_bytes(b"automation")
            with patch.object(release, "ROOT", root), patch.object(release, "toolchain", return_value={}), \
                 patch.object(release, "discover_device") as discover, patch.object(release, "install") as install, \
                 patch.object(release, "build", return_value=apk), \
                 patch.object(release, "verify_apk", return_value={"source_sha256": {}}), \
                 contextlib.redirect_stdout(io.StringIO()):
                for _ in range(2):self.assertEqual(release.main(["--build-only"]), 0)
                discover.assert_not_called();install.assert_not_called()
            reports = list((root / "zig-out/android-dist").glob("*/release-report.json"))
            self.assertEqual(len(reports), 2)
            self.assertTrue(all(not json.loads(p.read_text())["installed"] for p in reports))

    def test_unavailable_device_fails_before_build(self):
        with patch.object(release, "toolchain", return_value={"sdk": Path("sdk")}), \
             patch.object(release, "required", return_value=Path("adb")), \
             patch.object(release, "discover_device", side_effect=ValueError("offline")), \
             patch.object(release, "build") as build, contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(release.main([]), 1)
            build.assert_not_called()

    def test_explicit_apk_requires_install_only(self):
        with patch.object(release, "toolchain") as tools, contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(release.main(["--apk", "arbitrary.apk"]), 1)
            tools.assert_not_called()

    def test_install_only_stages_a_copy_and_never_runs_a_builder(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            apk = root / "cached.apk";apk.write_bytes(b"previous signed APK")
            apk.with_suffix(".json").write_text("{}")
            for name in ("tools/android_release.py", "scripts/deploy_android_device.sh"):
                path = root / name;path.parent.mkdir(parents=True, exist_ok=True);path.write_bytes(b"automation")
            with patch.object(release, "ROOT", root), patch.object(release, "toolchain", return_value={"sdk": root}), \
                 patch.object(release, "required", return_value=Path("adb")), \
                 patch.object(release, "discover_device", return_value={"serial": "phone-a", "api": 36}), \
                 patch.object(release, "run") as run, patch.object(release, "install") as install, \
                 patch.object(release, "verify_apk", return_value={"source_sha256": {}}) as verify, \
                 contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(release.main(["--install-only", "--apk", str(apk)]), 0)
                run.assert_not_called()
                staged = verify.call_args.args[0]
                self.assertNotEqual(staged, apk)
                self.assertEqual(staged.read_bytes(), apk.read_bytes())
                self.assertEqual(install.call_args.args[2], staged)
                self.assertEqual(apk.read_bytes(), b"previous signed APK")

    def test_unmarked_output_is_refused_before_build_or_install(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "zig-out/android-dist").mkdir(parents=True)
            with patch.object(release, "ROOT", root), patch.object(release, "toolchain", return_value={}), \
                 patch.object(release, "build") as build, patch.object(release, "install") as install, \
                 contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(release.main(["--build-only"]), 1)
                build.assert_not_called();install.assert_not_called()

    def test_builder_uses_safe_arm64_core_before_packaging_without_fetch(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            args = release.parser().parse_args(["--build-only"])
            tc = dict(prefix=work / "native", ndk=Path("ndk"), sdk=Path("sdk"), java=Path("jdk"),
                      sysroot=Path("sysroot"), platform="android-33-ext4", build_tools="33.0.1")
            calls = []
            def run(command, *args, **kwargs):
                calls.append(command)
                return "0.17.1\n" if command[1] == "version" else ""
            with patch.object(release, "run", side_effect=run), patch.object(release, "verify_native"), \
                 contextlib.redirect_stdout(io.StringIO()):
                release.build(args, tc, work)
            self.assertTrue(any("build_android_native.py" in str(c[1]) for c in calls))
            self.assertIn("-Doptimize=safe", calls[-2])
            self.assertIn("-Dtarget=aarch64-linux-android.29", calls[-2])
            self.assertIn("--core-library", calls[-1])
            self.assertFalse(any("--fetch" in c for c in calls))

    def test_timeout_retains_partial_output(self):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "install.log"
            error = subprocess.TimeoutExpired(["adb"], 1, output=b"Performing install\n")
            with patch.object(release.subprocess, "run", side_effect=error), self.assertRaises(subprocess.TimeoutExpired):
                release.run(["adb"], log, timeout=1)
            self.assertEqual(log.read_text(), "Performing install\n")


if __name__ == "__main__":
    unittest.main()
