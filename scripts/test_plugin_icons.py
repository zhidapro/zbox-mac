import plistlib
import re
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import build
import optimize_artwork


class PluginIconTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.host_source = "\n".join(file.read_text() for module in ("ZboxHost", "ToolboxUI")
                                    for file in (build.ROOT / "Sources" / module).rglob("*.swift"))

    def test_host_ui_contains_only_referenced_glyphs(self):
        # Include tool-name fallbacks and dynamic glyphs from menus and rows.
        known = {file.stem for file in (build.ART / "ui").glob("*.svg")}
        glyphs = known.intersection(re.findall(r'"([a-z-]+)"', self.host_source))
        glyphs.update(name.lower() for name in re.findall(r'repositoryButton\("([A-Za-z]+)"', self.host_source))
        groups = re.findall(r':\s*glyph\s*=\s*"([a-z-]+)"', self.host_source)
        glyphs.update("settings-groups/" + name for name in groups)
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "ui"
            build.ui_artwork("zBox", target)
            actual = {file.relative_to(target).as_posix() for file in target.rglob("*.svg")}
            self.assertEqual(actual, {f"{glyph}.svg" for glyph in glyphs})
            # The editor still needs its own copies in the separate screenshot app.
            editor = Path(directory) / "editor"
            build.ui_artwork("ScreenshotPlugin", editor)
            for glyph in ("mosaic", "ellipse", "ocr", "undo"):
                self.assertNotIn(f"{glyph}.svg", actual)
                self.assertEqual((editor / f"{glyph}.svg").read_bytes(), (build.ART / f"ui/{glyph}.svg").read_bytes())

    def test_dynamic_toolbar_glyphs_are_packaged(self):
        known = {item.stem for item in (build.ART / "ui").glob("*.svg")}
        for product in ["ScreenshotPlugin", "PromptLibraryPlugin", "HotNewsPlugin"]:
            with self.subTest(product=product), tempfile.TemporaryDirectory() as directory:
                target = Path(directory) / "ui"
                build.ui_artwork(product, target)
                source = "\n".join(file.read_text() for file in (build.ROOT / "Sources" / product).glob("*.swift"))
                # The host's move.svg shares a name with the editor drag state,
                # cursor identifier and prompt library test command. Keep checking
                # every other occurrence, including actual references to that icon.
                for non_icon in ('dragKind == "move"', 'dragKind = selection.contains(anchor) ? "move"',
                                 'name: canMove ? "move"', 'input["move"]'):
                    source = source.replace(non_icon, "")
                literals = set(re.findall(r'"([a-z-]+)"', source))
                self.assertLessEqual(known & literals, {item.stem for item in target.glob("*.svg")})

    def catalog_glyphs(self):
        source = (build.ROOT / "Sources/ZboxHost/HostTools.swift").read_text()
        catalog = re.search(r"let catalog = \[(.*?)\]\n", source, re.S)
        self.assertIsNotNone(catalog)
        glyphs = re.findall(r'\bicon: "([^"]+)"', catalog.group(1))
        self.assertTrue(glyphs)
        return glyphs

    def test_host_brand_and_catalog_icons(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            binaries = root / ".build/debug"
            (binaries / "ZIPFoundation_ZIPFoundation.bundle").mkdir(parents=True)
            (binaries / "zBox").write_bytes(b"fixture executable")
            dependency = root / ".build/checkouts/ZIPFoundation"
            dependency.mkdir(parents=True)
            (dependency / "LICENSE").write_text("fixture license")
            (root / "AppIcon.icns").write_bytes(b"fixture icon")
            with patch.object(build, "ROOT", root), patch.object(build, "run"):
                app = build.bundle("zBox", "zBox", "com.zhida.prototype.host", root, root, "debug")
            artwork = app / "Contents/Resources/VisualIdentity"
            brand = set(re.findall(r'"brand/([^"]+\.png)"', self.host_source))
            self.assertEqual({file.name for file in (artwork / "brand").iterdir()}, brand)
            expected = {glyph + suffix for glyph in self.catalog_glyphs() for suffix in ("-120.png", "-hover-120.png")}
            self.assertEqual({file.name for file in (artwork / "tools").iterdir()}, expected)

    def test_release_system_icon_keeps_every_scale_and_uses_full_size_original(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = build.ART / "tools/png/hot-news-120.png"
            master = build.ART / "tools/png/hot-news-1024.png"
            before, after = root / "original.icns", root / "release.icns"
            build.app_icon(source, before)
            build.app_icon(source, after, master=master, optimize=True)
            self.assertLess(after.stat().st_size, before.stat().st_size)
            for file in (before, after):
                build.run("iconutil", "-c", "iconset", str(file), "-o", str(file.with_suffix(".iconset")))
            expected = {f"icon_{size}x{size}{scale}.png" for size in (16, 32, 128, 256, 512) for scale in ("", "@2x")}
            self.assertEqual({file.name for file in after.with_suffix(".iconset").iterdir()}, expected)
            optimize_artwork.verify_pixels([
                (master if name == "icon_512x512@2x.png" else before.with_suffix(".iconset") / name,
                 after.with_suffix(".iconset") / name) for name in sorted(expected)
            ])

    def test_failed_pixel_check_leaves_uncompressed_icon_intact(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "AppIcon.icns"
            build.app_icon(build.ART / "tools/png/capture-120.png", path)
            original = path.read_bytes()
            with patch.object(optimize_artwork, "verify_pixels", side_effect=ValueError("mismatch")):
                with self.assertRaisesRegex(ValueError, "mismatch"):
                    optimize_artwork.compress_icns(path)
            self.assertEqual(path.read_bytes(), original)
            self.assertEqual(list(path.parent.iterdir()), [path])

    def test_discover_catalog_has_all_glyph_assets(self):
        for glyph in self.catalog_glyphs():
            with self.subTest(glyph=glyph), tempfile.TemporaryDirectory() as directory:
                folder = Path(directory)
                manifest = {}
                build.add_icons(folder, manifest, glyph)
                self.assertEqual(manifest, {"schemaVersion": 2, "icon": "icon.png", "hoverIcon": "icon-hover.png"})
                self.assertEqual({file.name for file in folder.iterdir()}, {"icon.png", "icon-hover.png"})
                for suffix in ("", "-hover"):
                    self.assertTrue((build.ART / "tools/svg" / (glyph + suffix + ".svg")).is_file())
                    self.assertEqual((folder / ("icon" + suffix + ".png")).read_bytes(),
                                     (build.ART / "tools/png" / (glyph + suffix + "-120.png")).read_bytes())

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
