"""End-to-end release checks using only temporary keys, Web assets and local files."""
from html.parser import HTMLParser
import io
import json
import os
from pathlib import Path
import stat
import tempfile
import unittest
from unittest.mock import patch
from urllib.parse import unquote, urlsplit
import zipfile

import build
import compare_market
import market
from package_plugin import package, package_official
from reissue_market import reissue
from verify_market import verify_icons, verify_market, verify_remote


class MarketTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)

    def test_official_packaging_is_separate_and_reproducible(self):
        plugin = "official.wechat-editor"
        build.stage_plugins(self.root, "debug", "-", {plugin})
        source = self.root / "Development/Bundled" / plugin
        archive = self.root / "公众号排版.zbox"
        with self.assertRaisesRegex(ValueError, "保留命名空间"):
            package(source, archive)
        with self.assertRaisesRegex(ValueError, "ID"):
            package_official(source, archive, "official.json")
        with self.assertRaisesRegex(ValueError, ".zbox"):
            package_official(source, archive.with_suffix(".zhplugin"), plugin)
        first = package_official(source, archive, plugin)
        (source / ".DS_Store").write_bytes(b"Finder")
        os.utime(source / "index.html", (1700000000, 1700000000))
        self.assertEqual(first, package_official(source, archive, plugin))
        with zipfile.ZipFile(archive) as reader:
            self.assertNotIn(".DS_Store", reader.namelist())
            self.assertIn("archive.manage", json.loads(reader.read("manifest.json"))["capabilities"])

    def test_manifest_paths_must_match_files_in_the_archive(self):
        build.stage_plugins(self.root, "debug", "-", {"official.json"})
        source = self.root / "Development/Bundled/official.json"
        archive = self.root / "示例.zbox"
        path = source / "manifest.json"
        manifest = json.loads(path.read_text())
        manifest.update(id="sample.reader", entry="页面/首页.html")
        (source / "页面").mkdir()
        (source / manifest["entry"]).write_text("<p>示例</p>")
        (source / "._icon.png").write_bytes(b"metadata")
        path.write_text(json.dumps(manifest))
        package(source, archive)
        with zipfile.ZipFile(archive) as reader:
            self.assertIn(manifest["entry"], reader.namelist())
        original = archive.read_bytes()
        for fields in [
            {"entry": "./index.html"}, {"entry": "页面//首页.html"},
            {"entry": "页面/../index.html"}, {"entry": str(source / "index.html")},
            {"icon": "./icon.png"}, {"hoverIcon": "._icon.png"},
            {"appearanceIcons": {"minimal": {"icon": "icon.png", "hoverIcon": "./icon-hover.png"}}},
            {"appearanceIcons": []}, {"appearanceIcons": {"minimal": None}},
            {"appearanceIcons": {"bad name": {"icon": "icon.png", "hoverIcon": "icon-hover.png"}}},
        ]:
            with self.subTest(fields=fields):
                path.write_text(json.dumps({**manifest, **fields}))
                with self.assertRaises(ValueError):
                    package(source, archive)
                self.assertEqual(archive.read_bytes(), original)

    def test_web_packages_include_local_entry_page_dependencies(self):
        apps = {"official." + page.parent.name for page in (build.ROOT / "WebTools").glob("*/index.html")}
        self.assertTrue(apps)
        build.stage_plugins(self.root, "debug", "-", apps)
        for app in sorted(apps):
            with self.subTest(app=app):
                source = self.root / "Development/Bundled" / app
                archive = self.root / (app + ".zbox")
                package_official(source, archive, app)
                with zipfile.ZipFile(archive) as reader:
                    manifest = json.loads(reader.read("manifest.json"))
                    self.assertNotIn("appearanceIcons", manifest)
                    self.assertNotIn("skin.css", reader.namelist())
                    verify_icons(reader, manifest, build.ART / "tools/png")
                    entry = Path(manifest["entry"])
                    page = EntryPage()
                    page.feed(reader.read(str(entry)).decode())
                    page.close()
                    self.assertTrue(page.dependencies)
                    for dependency in page.dependencies:
                        self.assertGreater(reader.getinfo(str(entry.parent / dependency)).file_size, 0)

    def test_old_catalog_icons_are_checked_without_obsolete_host_assets(self):
        manifest = {"id": "official.json", "icon": "icon.png", "hoverIcon": "icon-hover.png"}
        legacy = {"icon": "old/icon.png", "hoverIcon": "old/icon-hover.png"}
        manifest["appearanceIcons"] = {"old": legacy}
        tools = build.ART / "tools/png"
        with zipfile.ZipFile(io.BytesIO(), "w") as archive:
            for field, name in [("icon", "json"), ("hoverIcon", "json-hover")]:
                archive.write(tools / (name + "-120.png"), manifest[field])
                archive.write(tools / (name + "-120.png"), legacy[field])
            verify_icons(archive, manifest, tools)
            legacy["hoverIcon"] = "missing.png"
            with self.assertRaisesRegex(ValueError, "Missing package icon"):
                verify_icons(archive, manifest, tools)
            archive.writestr(legacy["hoverIcon"], b"truncated")
            with self.assertRaisesRegex(ValueError, "Invalid package icon"):
                verify_icons(archive, manifest, tools)

    def test_signed_update_reuses_only_unchanged_releases(self):
        versions = {name: build.PLUGIN_VERSIONS[name] for name in ("official.json", "official.diff")}
        listings = {name: market.LISTINGS[name] for name in ("json", "diff")}
        key = self.root / "private.key"
        market.sign_command("generate", key)
        self.assertEqual(stat.S_IMODE(key.stat().st_mode), 0o600)

        def assemble(output, serial, expected, base=None):
            output.mkdir()

            def stage(ids):
                self.assertEqual(ids, expected)
                build.stage_plugins(output, "debug", "-", ids)

            with patch.object(market, "LISTINGS", listings), patch.object(build, "PLUGIN_VERSIONS", versions):
                payload = market.assemble(output, versions, stage, private_key=key, serial=serial, base_catalog=base)
                result = verify_market(output / "apps", output / "public.key")
            self.assertEqual(result["serial"], serial)
            self.assertEqual(result["pluginVersions"], versions)
            self.assertFalse(any((output / "apps").rglob("*.key")))
            return payload["releases"]

        initial = self.root / "initial"
        old = assemble(initial, 1, set(versions))
        catalog = initial / "apps/macos/catalog.json"
        public = initial / "public.key"
        envelope = json.loads(catalog.read_bytes())
        envelope["signature"] = "AA=="
        with self.assertRaisesRegex(ValueError, "invalidSignature"):
            market.verified_catalog(json.dumps(envelope).encode(), public)
        with self.assertRaisesRegex(ValueError, "序号"):
            market.reuse_releases(catalog, public, 1, versions, self.root / "stale")

        versions["official.diff"] = "2.1.0"
        updated = assemble(self.root / "updated", 2, {"official.diff"}, catalog)
        self.assertEqual(updated[0], old[0])
        self.assertNotEqual(updated[1]["sha256"], old[1]["sha256"])
        restored = reissue(self.root / "restored", self.root / "updated/apps/macos/catalog.json",
                           catalog, {"official.diff"}, key, 3)
        self.assertEqual(restored["serial"], 3)
        self.assertEqual(restored["releases"], old)
        package = initial / "apps" / market.package_path(old[0]["manifest"])
        package.write_bytes(b"truncated")
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            market.reuse_releases(catalog, public, 3, versions, self.root / "invalid")

    def test_old_release_sizes_ignore_apple_double_metadata(self):
        archive = io.BytesIO()
        prefix = "zBox.app/Contents/Resources/Bundled/"
        with zipfile.ZipFile(archive, "w") as output:
            output.writestr(prefix + "._official.json", b"metadata")
            output.writestr(prefix + "official.json/._index.html", b"metadata")
            output.writestr(prefix + "official.json/index.html", b"abc")
        with zipfile.ZipFile(archive) as reader:
            sizes = dict(compare_market.old_packages(reader))
            self.assertEqual(compare_market.expanded(reader), 3)
            self.assertEqual(sizes["official.json"][1], 3)

    def test_beta_releases_are_isolated_from_production(self):
        app = "official.json"
        key = self.root / "beta.key"
        versions = {app: build.PLUGIN_VERSIONS[app]}
        market.sign_command("generate", key)
        with patch.object(market, "LISTINGS", {"json": market.LISTINGS["json"]}):
            def stage(ids):
                build.stage_plugins(self.root, "debug", "-", ids)

            with self.assertRaisesRegex(ValueError, "persistent"):
                market.assemble(self.root, versions, stage, private_key=None, serial=1, beta=True)
            beta = market.assemble(self.root, versions, stage, private_key=key, serial=1, beta=True)
            folder = self.root / "apps/beta"
            catalog = folder / "macos/catalog.json"
            public = self.root / "public.key"
            self.assertEqual(market.verified_catalog(catalog.read_bytes(), public), beta)
            self.assertFalse((self.root / "apps/macos").exists())
            entry = beta["releases"][0]
            self.assertTrue(entry["screenshots"][0].startswith(market.BETA_COS + "/assets/screenshots/"))
            market.verify_package(folder / market.package_path(entry["manifest"]), entry, origin=market.BETA_COS)
            with self.assertRaisesRegex(ValueError, "下载地址"):
                market.reuse_releases(catalog, public, 2, versions, self.root / "production")
            reused = market.reuse_releases(catalog, public, 2, versions, self.root / "next", origin=market.BETA_COS)
            self.assertEqual(reused[app], entry)

    @patch.object(market, "LISTINGS", {"json": market.LISTINGS["json"]})
    def test_copied_catalog_reuses_package_and_signs_new_bucket_urls(self):
        app = "official.json"
        versions = {app: build.PLUGIN_VERSIONS[app]}
        key, public = self.root / "private.key", self.root / "public.key"
        market.sign_command("generate", key)
        public.write_bytes(market.sign_command("public", key))
        build.stage_plugins(self.root, "debug", "-", {app})
        apps = self.root / "apps"
        old = market.make_release(build.ROOT / "assets/readme", self.root / "Development/Bundled" / app,
                                  apps, versions[app], 1797919908, origin=market.LEGACY_COS)
        market.write_catalog(self.root, key, 1797919908, [old])
        catalog = apps / "macos/catalog.json"
        host = self.root / "host"
        host.mkdir()
        market.stage_published(host, versions, catalog, public)
        self.assertEqual((host / "apps/macos/catalog.json").read_bytes(), catalog.read_bytes())

        output = self.root / "next"
        output.mkdir()
        market.assemble(output, versions, self.assertFalse, private_key=key, serial=1797919909, base_catalog=catalog)
        signed = (output / "apps/macos/catalog.json").read_bytes()
        entry = json.loads(market.sign_command("verify", public, signed))["releases"][0]
        origin = "https://zbox-1311786908.cos.ap-guangzhou.myqcloud.com/apps"
        self.assertEqual(entry["downloadURL"], f"{origin}/macos/packages/{app}/{versions[app]}.zbox")
        self.assertEqual(entry["screenshots"], [f"{origin}/assets/screenshots/{app}/{versions[app]}.jpeg"])
        self.assertEqual(entry["sha256"], old["sha256"])
        market.write_catalog(self.root, key, 1797919909, [old])
        with self.assertRaisesRegex(ValueError, "下载地址"):
            market.stage_published(host, versions, catalog, public)

    @patch.object(market, "LISTINGS", {"json": market.LISTINGS["json"]})
    def test_cos_host_pins_published_catalog_without_reissuing_it(self):
        versions = {"official.json": build.PLUGIN_VERSIONS["official.json"]}
        published = self.root / "published"
        published.mkdir()
        payload = market.assemble(published, versions,
                                  lambda ids: build.stage_plugins(published, "debug", "-", ids),
                                  private_key=None, serial=7)
        catalog = published / "apps/macos/catalog.json"
        public = published / "public.key"
        output = self.root / "host"
        output.mkdir()
        with self.assertRaisesRegex(ValueError, "IDs and versions"):
            market.stage_published(output, {"official.json": "0.0.0"}, catalog, public)
        with patch.object(market.time, "time", return_value=payload["expiresAt"]):
            with self.assertRaisesRegex(ValueError, "validity period"):
                market.stage_published(output, versions, catalog, public)
        self.assertFalse((output / "apps").exists())
        self.assertEqual(market.stage_published(output, versions, catalog, public), payload)
        self.assertEqual((output / "public.key").read_bytes(), public.read_bytes())
        for item in (published / "apps").rglob("*"):
            if item.is_file():
                self.assertEqual((output / item.relative_to(published)).read_bytes(), item.read_bytes())

    @patch("verify_market.urllib.request.build_opener")
    def test_packages_and_screenshots_allow_any_cache_policy(self, opener):
        response = opener.return_value.open.return_value.__enter__.return_value
        response.status = 200
        manifest = {"id": "official.diff", "version": "1.0.0"}
        for relative in (market.package_path(manifest), market.screenshot_path(manifest)):
            file = self.root / relative.name
            file.write_bytes(b"release")
            response.url = f"{market.COS}/{relative}"
            for policy in (None, "no-store", "public, max-age=3600"):
                with self.subTest(path=relative, policy=policy):
                    response.headers = {} if policy is None else {"Cache-Control": policy}
                    response.read.return_value = file.read_bytes()
                    verify_remote(file, relative)
                    response.read.return_value = b"changed"
                    with self.assertRaisesRegex(ValueError, "content"):
                        verify_remote(file, relative)

    @patch("verify_market.urllib.request.build_opener")
    def test_public_verification_checks_anonymous_get_body_and_cache(self, opener):
        file = self.root / "catalog.json"
        file.write_bytes(b"signed")
        relative = "macos/catalog.json"
        fetch = opener.return_value.open
        response = fetch.return_value.__enter__.return_value
        response.url = market.COS + "/" + relative
        response.status = 200
        response.headers = {"Cache-Control": "public, max-age=60"}
        response.read.return_value = file.read_bytes()
        verify_remote(file, relative)
        request = fetch.call_args.args[0]
        self.assertEqual(request.get_method(), "GET")
        self.assertFalse(request.has_header("Authorization"))
        for headers in ({}, {"Cache-Control": "max-age=3600"}):
            response.headers = headers
            with self.assertRaisesRegex(ValueError, "Cache-Control"):
                verify_remote(file, relative)
        response.read.return_value = b"truncated"
        with self.assertRaisesRegex(ValueError, "content"):
            verify_remote(file, relative)


class EntryPage(HTMLParser):
    def __init__(self):
        super().__init__()
        self.dependencies = set()

    def handle_starttag(self, tag, attrs):
        attribute = {"script": "src", "link": "href", "img": "src"}.get(tag)
        value = dict(attrs).get(attribute)
        if value:
            url = urlsplit(value)
            if url.path and not url.scheme and not url.netloc:
                self.dependencies.add(unquote(url.path))


if __name__ == "__main__":
    unittest.main()
