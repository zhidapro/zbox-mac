#!/usr/bin/env python3
"""Exercise the signed local or COS beta market in disposable app and data directories."""
import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import plistlib
import shutil
import tempfile
import time

import verify
import market

OFFICIAL_IDS = {"official." + slug for slug in market.LISTINGS}


class Session:
    def __init__(self, client, images):
        self.client = client
        self.images = images

    def request(self, action, expected="ok", **values):
        reply = self.client.command(action, values)
        if reply["action"] != expected:
            raise AssertionError((action, values, reply["action"], reply["values"].get("message")))
        return reply["values"]

    def click(self, identifier, **values):
        self.request("ui.click", identifier=identifier, **values)

    def settled(self):
        deadline = time.monotonic() + 180
        while time.monotonic() < deadline:
            state = self.request("market.inspect", "market")
            if not state["active"] and state["refreshing"] == "false":
                return state
            time.sleep(.05)
        raise TimeoutError("Market did not settle")

    def screen(self, page, name=None):
        state = self.request("ui.snapshot", "snapshot")
        assert state["page"] == page, (state["page"], page)
        if self.images and name:
            self.request("ui.export", path=str(self.images / (name + ".png")))
        return state["text"]


@contextmanager
def session(data, images):
    client = verify.Client(data, data.with_suffix(".log"))
    try:
        ui = Session(client, images)
        ui.request("context", language="zh-CN", theme="light")
        ui.request("window.open", "opened")
        ui.settled()
        yield ui
    finally:
        client.close()


def check(root, images, beta_catalog=None):
    data = root / "fresh"
    mirror = beta_catalog.parent if beta_catalog else root / "apps/macos"
    registry = data / "registry.json"
    pin = "official.pin"
    clipboard = "official.clipboard"
    recommended = {"official.screenshot", "official.recording", clipboard}

    def package(app):
        return next((mirror / "packages" / app).glob("*.zbox"))

    with session(data, images) as ui:
        if beta_catalog:
            ui.request("market.refresh")
        state = ui.settled()
        assert set(state["ids"].split(",")) == OFFICIAL_IDS and not state["installed"] and not state["error"], state
        if beta_catalog:
            embedded = verify.APP / "Contents/Resources/Market/catalog.json"
            if beta_catalog.read_bytes() != embedded.read_bytes():
                assert (data / "market/catalog.json").read_bytes() == beta_catalog.read_bytes()
        assert "已选 3 款" in ui.screen("welcome", "welcome")
        ui.click("welcome.pick.official.pin")
        ui.click("welcome.all")
        assert "已选 4 款" in ui.screen("welcome", "welcome-all")
        ui.click("welcome.all")
        ui.click("welcome.clear")
        assert "已选 0 款" in ui.screen("welcome")
        ui.click("welcome.skip")
        assert "添加你的第一款轻应用" in ui.screen("home", "empty")
        assert not ui.settled()["installed"] and json.loads(registry.read_bytes()) == {}
    with session(data, images) as ui:
        assert ui.settled()["welcome"] == "false"
        ui.request("ui.search", query="贴图", focus="true")
        assert "贴图展示" in ui.screen("home", "search")
        ui.click("market.install." + pin)
        assert ui.settled()["installed"] == pin, ui.settled()
        assert ui.request("ui.launcher", "launcher")["ids"] == pin
        ui.request("navigate", page="discover")
        ui.screen("discover", "discover")
        ui.click("details.official.screenshot")
        ui.screen("details:official.screenshot", "details")
        ui.request("navigate", page="my")
        ui.screen("my", "my")
        saved = data / "business" / pin / "example.txt"
        saved.parent.mkdir(exist_ok=True, parents=True)
        saved.write_text("preserved")
        for choice in ("取消", "卸载"):
            ui.click("market.more." + pin, item="卸载轻应用", dialogs=json.dumps([{"button": choice}]))
            assert ui.settled()["installed"] == (pin if choice == "取消" else "")
        assert saved.read_text() == "preserved"
    with session(data, images) as ui:
        ui.screen("home")
        assert not ui.settled()["installed"]
        ui.request("install", plugin=pin)
        assert saved.read_text() == "preserved"
        for ext in (".zbox", ".zhplugin"):
            imported = root / ("外部导入" + ext)
            shutil.copyfile(package(pin), imported)
            ui.request("package.import", "error", path=str(imported))
    print("PASS  Welcome, skip, restart, home search, details, uninstall, reinstall and reserved IDs", flush=True)

    data = root / "recommended"
    registry = data / "registry.json"
    if beta_catalog:
        check_beta(data, images, beta_catalog, recommended)
        return
    broken = package(clipboard)
    original = broken.read_bytes()
    broken.write_bytes(original[:-1] + bytes([original[-1] ^ 1]))
    with session(data, images) as ui:
        ui.click("welcome.install")
        state = ui.settled()
        assert state["failed"] == clipboard and set(state["installed"].split(",")) == recommended - {clipboard}, state
        ui.screen("welcome", "retry")
        broken.write_bytes(original)
        ui.click("welcome.install")
        assert set(ui.settled()["installed"].split(",")) == recommended
        assert not ui.request("inspect", "metrics")["plugins"]
        ui.screen("home", "home")
        ui.request("disable", plugin=clipboard)
        ui.request("enable", plugin=clipboard)
        assert not ui.request("inspect", "metrics")["plugins"]
        assert json.loads(registry.read_bytes())[clipboard]["clipboardCollectionApproved"] is False
        ui.request("navigate", page="my")
        ui.screen("my", "recommended")
        ui.request("context", language="en", theme="dark")
        ui.request("navigate", page="discover")
        ui.screen("discover", "discover-dark")
        ui.request("navigate", page="home")
        ui.screen("home", "home-dark")
        ui.request("disable", plugin=clipboard)
    print("PASS  Corrupt archive, partial batch success, retry and explicit clipboard consent", flush=True)

    previous = json.loads(registry.read_bytes())
    for app in recommended:
        previous[app]["version"] = "0.1.0"
        path = data / previous[app]["packagePath"] / "manifest.json"
        manifest = json.loads(path.read_bytes())
        manifest["version"] = "0.1.0"
        path.write_text(json.dumps(manifest))
    registry.write_text(json.dumps(previous))
    catalog = mirror / "catalog.json"
    catalog.rename(mirror / "offline")
    with session(data, images) as ui:
        state = ui.settled()
        assert state["error"] and set(state["updates"].split(",")) == recommended, state
        assert json.loads(registry.read_bytes()) == previous
        (mirror / "offline").rename(catalog)
        ui.request("market.refresh")
        assert not ui.settled()["error"]
        ui.request("navigate", page="my")
        ui.screen("my", "updates")
        broken.write_bytes(b"truncated")
        ui.click("market.updates")
        state = ui.settled()
        assert state["updates"] == state["failed"] == clipboard, state
        assert json.loads(registry.read_bytes())[clipboard] == previous[clipboard]
        broken.write_bytes(original)
        ui.click("market.update." + clipboard)
        assert not ui.settled()["updates"]
        assert not json.loads(registry.read_bytes())[clipboard]["enabled"]
        ui.request("window.close")
        for app in state["ids"].split(","):
            if app not in recommended:
                ui.request("install", plugin=app)
        assert set(ui.settled()["installed"].split(",")) == OFFICIAL_IDS
        assert not ui.request("inspect", "metrics")["plugins"]
    shutil.rmtree(mirror)
    with session(data, images) as ui:
        state = ui.settled()
        assert set(state["installed"].split(",")) == OFFICIAL_IDS and not state["updates"] and state["error"]
        assert not ui.request("inspect", "metrics")["plugins"]
    print(f"PASS  Offline catalog, individual and batch updates, rollback, {len(OFFICIAL_IDS)} installs and offline restart")


def check_beta(data, images, catalog, recommended):
    # Only the signed host is copied next to the disposable profile. Every install uses HTTPS.
    assert not (verify.APP.parent / "apps").exists()
    payload = market.verified_catalog(catalog.read_bytes(), verify.APP / "Contents/Resources/Market/public.key")
    expected = {r["manifest"]["id"]: r for r in payload["releases"]}
    assert expected.keys() == OFFICIAL_IDS and all(r["downloadURL"].startswith(market.BETA_COS + "/") for r in expected.values())
    with session(data, images) as ui:
        ui.click("welcome.install")
        state = ui.settled()
        assert not state["error"] and set(state["installed"].split(",")) == recommended, state
        ui.screen("home", "home")
        ui.request("navigate", page="my")
        ui.screen("my", "recommended")
        ui.request("window.close")
        for app in sorted(expected.keys() - recommended):
            ui.request("install", plugin=app)
        state = ui.settled()
        assert not state["failed"] and set(state["installed"].split(",")) == expected.keys(), state
        assert not ui.request("inspect", "metrics")["plugins"]
    registry = json.loads((data / "registry.json").read_bytes())
    for app, release in expected.items():
        assert registry[app]["sha256"] == release["sha256"], app
        assert registry[app]["version"] == release["manifest"]["version"], app
    with session(data, images) as ui:
        state = ui.settled()
        assert not state["error"] and not state["updates"] and set(state["installed"].split(",")) == expected.keys(), state
        ui.request("navigate", page="my")
        ui.screen("my", "all-installed")
    print(f"PASS  COS revision {payload['serial']}, recommended installs, {len(expected)} hashes and versions, restart", flush=True)


def check_upgrade(root, old_app, beta=False):
    """Simulate a pre-market library, never reading the user's installed data."""
    data = root / "upgrade"
    previous = {}
    sources = old_app / "Contents/Resources/Bundled"
    for path in sources.glob("official.*/manifest.json"):
        manifest = json.loads(path.read_bytes())
        app = manifest["id"]
        relative = f"plugins/{app}/current"
        shutil.copytree(path.parent, data / relative, symlinks=True)
        # Keep privacy-sensitive background services off in the test profile.
        enabled = app not in {"official.clipboard", "official.daily-reminder", "official.input-source", "official.layout"}
        previous[app] = dict(installed=True, enabled=enabled, packagePath=relative, version=manifest["version"])
        store = data / "business" / app
        store.mkdir(parents=True)
        (store / "sentinel").write_text(app)
    assert len(previous) == 24, "Expected the full pre-market 1.1.2 app bundle"
    registry = data / "registry.json"
    registry.write_text(json.dumps(previous))
    preferences = data / "preferences.json"
    mirror = root / "apps/macos"
    if not beta:
        mirror.rename(root / "unavailable")
    with session(data, None) as ui:
        state = ui.settled()
        assert state["welcome"] == "false" and bool(state["error"]) == (not beta), state
        assert set(state["installed"].split(",")) == set(previous)
        assert json.loads(registry.read_bytes()) == previous
        assert not ui.request("inspect", "metrics")["plugins"]
        ui.screen("home")
    prefs = json.loads(preferences.read_bytes())
    prefs["order"] = sorted(previous, reverse=True)
    prefs["shortcuts"].pop("official.screenshot", None)
    preferences.write_text(json.dumps(prefs))
    if not beta:
        (root / "unavailable").rename(mirror)
    with session(data, None) as ui:
        assert set(ui.settled()["updates"].split(",")) == set(previous)
        ui.request("navigate", page="my")
        ui.click("market.updates")
        ui.request("window.close")
        state = ui.settled()
        assert not state["updates"] and not state["failed"], state
        assert not ui.request("inspect", "metrics")["plugins"]
    current = json.loads(registry.read_bytes())
    for app, old in previous.items():
        assert current[app]["enabled"] == old["enabled"] and current[app]["version"] != old["version"]
        assert (data / "business" / app / "sentinel").read_text() == app
    after = json.loads(preferences.read_bytes())
    assert after["order"][:24] == prefs["order"]
    assert after["shortcuts"] == prefs["shortcuts"]
    print("PASS  Pre-market 1.1.2 and 24 upgrades with data, enablement, order and shortcuts retained", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--images", type=Path)
    parser.add_argument("--beta-catalog", type=Path, help="Expected published apps/beta/macos/catalog.json for live COS tests")
    parser.add_argument("--legacy-app", type=Path, help="Optional complete pre-market 1.1.2 zBox.app")
    args = parser.parse_args()
    if args.images:
        args.images = args.images.resolve()
        args.images.mkdir(parents=True, exist_ok=True)
    source = verify.APP.resolve()
    info = plistlib.loads((source / "Contents/Info.plist").read_bytes())
    beta = args.beta_catalog is not None
    if bool(info.get("ZBoxBetaMarket")) != beta or bool(info.get("ZBoxLocalMarket")) == beta:
        parser.error("Choose a local ad-hoc host or a Release Beta host with --beta-catalog")
    with tempfile.TemporaryDirectory(prefix="zbox-market-") as folder:
        root = Path(folder)
        verify.APP = root / source.name
        shutil.copytree(source, verify.APP, symlinks=True)
        if not beta:
            shutil.copytree(source.parent / "apps", root / "apps")
        if args.legacy_app:
            check_upgrade(root, args.legacy_app.resolve(), beta)
        check(root, args.images, args.beta_catalog)


if __name__ == "__main__":
    main()
