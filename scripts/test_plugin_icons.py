import plistlib
import re
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import build


class PluginIconTests(unittest.TestCase):
    def test_dynamic_toolbar_glyphs_are_packaged(self):
        known = {item.stem for item in (build.ART / "ui").glob("*.svg")}
        for product in ["ScreenshotPlugin", "PromptLibraryPlugin", "HotNewsPlugin"]:
            with self.subTest(product=product), tempfile.TemporaryDirectory() as directory:
                target = Path(directory) / "ui"
                build.ui_artwork(product, target)
                source = "\n".join(file.read_text() for file in (build.ROOT / "Sources" / product).glob("*.swift"))
                literals = set(re.findall(r'"([a-z-]+)"', source))
                self.assertLessEqual(known & literals, {item.stem for item in target.glob("*.svg")})

    def test_discover_catalog_has_all_glyph_assets(self):
        source = (build.ROOT / "Sources/ZboxHost/HostTools.swift").read_text()
        catalog = re.search(r"let catalog = \[(.*?)\]\n", source, re.S)
        self.assertIsNotNone(catalog)
        glyphs = re.findall(r'\bicon: "([^"]+)"', catalog.group(1))
        self.assertTrue(glyphs)
        for glyph in glyphs:
            for suffix in ("-120.png", "-hover-120.png"):
                with self.subTest(glyph=glyph, suffix=suffix):
                    self.assertTrue((build.ART / "tools/png" / (glyph + suffix)).is_file())

    def test_shared_executables_get_their_own_home_icon_and_version(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            binaries = root / ".build/debug"
            binaries.mkdir(parents=True)
            original_run = build.run

            def run(*args, **kwargs):
                if args[:2] == ("xcrun", "swift-stdlib-tool"):
                    return subprocess.CompletedProcess(args, 0)
                return original_run(*args, **kwargs)

            for plugin, executable, icon in [
                ("official.screenshot", "ScreenshotPlugin", "capture"),
                ("official.capture-pin", "ScreenshotPlugin", "pin"),
                ("official.clipboard", "UtilityPlugin", "clipboard"),
                ("official.reply", "UtilityPlugin", "reply"),
            ]:
                with self.subTest(plugin=plugin):
                    folder = root / plugin
                    folder.mkdir()
                    (binaries / executable).write_bytes(b"fixture executable")
                    manifest = {}
                    build.add_icons(folder, manifest, icon)
                    with patch.object(build, "ROOT", root), patch.object(build, "run", side_effect=run):
                        app = build.bundle(executable, executable, "com.zhida.prototype." + plugin.split(".")[1], folder, root, "debug", plugin_id=plugin)
                    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
                    glyphs = app / "Contents/Resources/VisualIdentity/ui"
                    for glyph in ["settings", "folder", "copy", "close", "trash"]:
                        self.assertEqual((glyphs / f"{glyph}.svg").read_bytes(),
                                         (build.ART / f"ui/{glyph}.svg").read_bytes())
                    if executable == "UtilityPlugin":
                        self.assertFalse((glyphs / "recorder.svg").exists())
                    self.assertEqual(info["CFBundleShortVersionString"], build.PLUGIN_VERSIONS[plugin])
                    icon_file = app / "Contents/Resources" / (info["CFBundleIconFile"] + ".icns")
                    extracted = folder / "extracted.iconset"
                    build.run("iconutil", "-c", "iconset", str(icon_file), "-o", str(extracted))
                    expected = folder / "expected.png"
                    build.run("sips", "-z", "128", "128", str(folder / manifest["icon"]), "--out", str(expected), stdout=subprocess.DEVNULL)
                    # BMP removes PNG metadata differences; compare decoded rendered pixels.
                    for source, output in [(expected, folder / "expected.bmp"), (extracted / "icon_128x128.png", folder / "actual.bmp")]:
                        build.run("sips", "-s", "format", "bmp", str(source), "--out", str(output), stdout=subprocess.DEVNULL)
                    expected_bmp = bytearray((folder / "expected.bmp").read_bytes())
                    actual_bmp = bytearray((folder / "actual.bmp").read_bytes())
                    # iconutil drops DPI metadata; it does not affect dimensions or pixels.
                    expected_bmp[38:46] = actual_bmp[38:46] = bytes(8)
                    self.assertEqual(expected_bmp, actual_bmp)


if __name__ == "__main__":
    unittest.main()
