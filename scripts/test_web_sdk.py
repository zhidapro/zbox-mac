"""Offline authoring regression tests. No host UI, network service or installed profile needed."""
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import zipfile

from package_plugin import package

ROOT = Path(__file__).resolve().parents[1]


class SDKTests(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.TemporaryDirectory(prefix="zbox-sdk-")
        self.addCleanup(self.work.cleanup)
        self.root = Path(self.work.name)
        self.example = self.root / "demo"
        self.archive = self.root / "整理.zbox"

    def command(self, *args, expect=0):
        result = subprocess.run([ROOT / "scripts/zbox", *args, "--json"], cwd=self.root, text=True, capture_output=True)
        self.assertEqual(result.returncode, expect, result.stdout + result.stderr)
        return json.loads(result.stdout)

    def test_external_working_directory_reproducible_pack_and_diagnostics(self):
        self.command("create", "demo", "--web")
        self.assertTrue((self.example / "icon.png").is_file())
        with self.subTest("target too old"):
            error = self.command("validate", "demo", "--host-version", "2.0.4", expect=1)["error"]
            self.assertEqual(error["code"], "incompatible_host")
        assets = self.example / "assets"
        assets.mkdir()
        (assets / "中文.txt").write_text("离线")
        first = self.command("pack", "demo", "--output", self.archive)
        self.assertFalse(first["publisherVerified"])
        with zipfile.ZipFile(self.archive) as archive:
            self.assertEqual(archive.read("assets/中文.txt").decode(), "离线")
        (self.example / "index.html").touch()
        self.assertEqual(first["sha256"], package(self.example, self.archive)["sha256"])
        self.assertEqual(self.command("inspect", self.archive)["manifest"]["schemaVersion"], 3)
        original = self.archive.read_bytes()
        (self.example / "extra.dylib").write_bytes(b"bad")
        result = self.command("pack", "demo", "--output", self.archive, expect=1)
        self.assertEqual(result["error"]["field"], "extra.dylib")
        self.assertEqual(self.archive.read_bytes(), original)

    def test_one_archive_per_example_for_both_targets(self):
        for name in ("text-cleaner", "drafts"):
            source = ROOT / "SDK/Examples" / name
            result = self.command("pack", source, "--output", self.archive)
            original = self.archive.read_bytes()
            for platform, minimum in (("macos", "2.0.5"), ("windows-x86_64", "1.1.2")):
                report = self.command("validate", self.archive, "--target", platform)
                self.assertEqual(report["sha256"], result["sha256"])
                self.assertEqual(report["minimumHostVersion"], minimum)
                self.assertEqual(self.archive.read_bytes(), original)
            failure = self.command("validate", self.archive, "--target", "windows-x86_64",
                                   "--host-version", "1.1.1", expect=1)
            self.assertEqual(failure["error"]["code"], "incompatible_host")

    def test_single_platform_and_invalid_portable_path(self):
        self.command("create", "demo", "--web")
        unsafe = self.example / "AUX.txt"
        unsafe.write_text("test")
        self.assertEqual(self.command("validate", "demo", expect=1)["error"]["code"], "invalid_path")
        unsafe.unlink()
        file = self.example / "manifest.json"
        config = json.loads(file.read_bytes())
        config.pop("platformVersions")
        for platform, minimum, wrong in (("macos", "2.0.5", "windows-x86_64"),
                                         ("windows-x86_64", "1.1.2", "macos")):
            config.update(platforms=[platform], minimumHostVersion=minimum)
            file.write_text(json.dumps(config))
            self.command("validate", "demo", "--target", platform)
            issue = self.command("validate", "demo", "--target", wrong, expect=1)["error"]
            self.assertEqual(issue["code"], "unsupported_platform")

    def test_v2_package_checks_actions_with_actual_importer(self):
        shutil.copytree(ROOT / "Tests/IntegrationSupport/local-echo", self.example)
        for name in ("icon.png", "icon-hover.png"):
            shutil.copy2(ROOT / "SDK/Examples/text-cleaner" / name, self.example)
        path = self.example / "manifest.json"
        manifest = json.loads(path.read_bytes())
        manifest.update(minimumHostVersion="999.0.0", publisher="legacy", web={"bridgeVersion": "legacy"})
        path.write_text(json.dumps(manifest))
        package(self.example, self.archive)
        previous = self.archive.read_bytes()
        manifest["actions"] = []
        path.write_text(json.dumps(manifest))
        with self.assertRaisesRegex(ValueError, "invalid_action"):
            package(self.example, self.archive)
        self.assertEqual(self.archive.read_bytes(), previous)


if __name__ == "__main__":
    unittest.main()
