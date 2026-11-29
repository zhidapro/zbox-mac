import io
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import build


class BuildVersionTests(unittest.TestCase):
    def test_debug_automatically_uses_compatible_version_without_downgrading(self):
        for minimum, source, override, expected in [
            ("0.8.0", "0.7.7", None, "0.8.0"),
            ("0.8.0", "0.9.0", None, "0.9.0"),
            ("0.8.0", "0.7.7", "0.8.1", "0.8.1"),
            ("0.9.0", "0.8.6", None, "0.9.0"),
            ("0.9.0", "0.9.1", None, "0.9.1"),
            ("0.9.0", "0.8.6", "0.9.1", "0.9.1"),
        ]:
            arguments = ["build.py", "--configuration", "Debug"]
            if override:
                arguments += ["--development-version", override]
            with self.subTest(minimum=minimum, source=source, override=override), patch.object(build, "HOST_VERSION", source), \
                 patch.object(build, "MINIMUM_BUNDLED_HOST_VERSION", minimum), \
                 patch.object(sys, "argv", arguments), patch.object(build, "signing_identity", return_value="-"), \
                 patch.object(build, "run", side_effect=RuntimeError("compilation reached")):
                # Stop before invoking Swift or writing bundles; exercise the actual Xcode CLI entry.
                with self.assertRaisesRegex(RuntimeError, "compilation reached"):
                    build.main()
                self.assertEqual(build.HOST_VERSION, expected)

    def test_release_still_requires_an_explicit_compatible_release_version(self):
        for arguments in [["--configuration", "release"],
                          ["--configuration", "release", "--development-version", "0.8.0"],
                          ["--configuration", "debug", "--development-version", "0.7.7"]]:
            with self.subTest(arguments=arguments), patch.object(build, "HOST_VERSION", "0.7.7"), \
                 patch.object(sys, "argv", ["build.py"] + arguments), patch.object(sys, "stderr", io.StringIO()), \
                 patch.object(build, "run") as run:
                with self.assertRaises(SystemExit) as error:
                    build.main()
                self.assertEqual(error.exception.code, 2)
                run.assert_not_called()


class BuildSigningTests(unittest.TestCase):
    def test_microphone_entitlement_covers_responsible_host_and_recorders(self):
        # TCC attributes Process-launched recorder requests to the host.
        for name in ["zBox", "AudioRecorderPlugin", "RecordingPlugin", "UtilityPlugin"]:
            with self.subTest(app=name), tempfile.TemporaryDirectory() as folder:
                entitlements = {}

                def run(*args, **kwargs):
                    if "--entitlements" in args:
                        path = Path(args[args.index("--entitlements") + 1])
                        entitlements.update(plistlib.loads(path.read_bytes()))

                with patch.object(build, "run", side_effect=run):
                    build.sign(Path(folder) / (name + ".app"), "release", "A" * 40)
                self.assertEqual(entitlements.get("com.apple.security.device.audio-input", False),
                                 name != "UtilityPlugin")

    def test_notes_automation_entitlement_is_limited_to_host_and_notes_app(self):
        for name in ["zBox", "NotesExportPlugin", "UtilityPlugin"]:
            with self.subTest(app=name), tempfile.TemporaryDirectory() as folder:
                entitlements = {}
                def run(*args, **kwargs):
                    if "--entitlements" in args:
                        entitlements.update(plistlib.loads(Path(args[args.index("--entitlements") + 1]).read_bytes()))
                with patch.object(build, "run", side_effect=run):
                    build.sign(Path(folder) / (name + ".app"), "release", "A" * 40)
                self.assertEqual(entitlements.get("com.apple.security.automation.apple-events", False), name != "UtilityPlugin")

    def test_responsible_host_bundle_declares_microphone_purpose(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            binaries = root / ".build/debug"
            binaries.mkdir(parents=True)
            (binaries / "zBox").write_bytes(b"fixture executable")
            (binaries / "ZIPFoundation_ZIPFoundation.bundle").mkdir()
            dependency = root / ".build/checkouts/ZIPFoundation"
            dependency.mkdir(parents=True)
            (dependency / "LICENSE").write_text("fixture license")
            (root / "AppIcon.icns").write_bytes(b"fixture icon")
            with patch.object(build, "ROOT", root), patch.object(build, "run"):
                app = build.bundle("zBox", "zBox", "com.zhida.prototype.host", root, root, "debug")
            info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
            self.assertTrue(info.get("NSMicrophoneUsageDescription"))
            self.assertTrue(info.get("NSAppleEventsUsageDescription"))

    def test_release_cannot_silently_use_ad_hoc(self):
        with self.assertRaises(ValueError):
            build.signing_identity("release", None, False)
        with self.assertRaises(ValueError):
            build.signing_identity("release", "certificate", True)
        self.assertEqual(build.signing_identity("release", None, True), "-")
        self.assertEqual(build.signing_identity("debug", None, False), "-")

    @patch.object(build, "run")
    def test_release_requires_developer_id_and_pins_exact_certificate(self, run):
        digest = "A" * 40
        name = "Developer ID Application: Fixture (TEAM)"
        run.return_value = subprocess.CompletedProcess([], 0, stdout=f'1) {digest} "{name}"\n')
        self.assertEqual(build.signing_identity("release", name, False), digest)
        self.assertEqual(build.signing_identity("release", digest, False), digest)
        run.return_value.stdout = f'1) {digest} "Apple Development: Fixture (TEAM)"\n'
        with self.assertRaises(ValueError):
            build.signing_identity("release", digest, False)
        with self.assertRaises(ValueError):
            build.signing_identity("release", "missing", False)

    @patch.object(build, "run")
    def test_nested_code_and_bundle_use_same_certificate(self, run):
        with tempfile.TemporaryDirectory() as folder:
            app = Path(folder) / "Fixture.app"
            frameworks = app / "Contents/Frameworks"
            frameworks.mkdir(parents=True)
            (frameworks / "libFixture.dylib").touch()
            build.sign(app, "release", "A" * 40)
        commands = [call.args for call in run.call_args_list if "--sign" in call.args]
        self.assertEqual(len(commands), 2)
        for command in commands:
            self.assertEqual(command[command.index("--sign") + 1], "A" * 40)
            self.assertIn("--timestamp", command)
            self.assertNotIn("--deep", command)


if __name__ == "__main__":
    unittest.main()
