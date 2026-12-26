#!/usr/bin/env python3
"""Drive native package review, settings, WebKit and rollback in a disposable profile."""
import argparse
from contextlib import closing
import json
from pathlib import Path
import shutil
import tempfile
import time
import zipfile

from package_plugin import package
from verify import Client, ROOT
from verify_app_catalog import window
from verify_market_flow import OFFICIAL_IDS, Session


def wait_for(check):
    until = time.monotonic() + 12
    while time.monotonic() < until:
        value = check()
        if value:
            return value
        time.sleep(.05)
    raise AssertionError("Timed out waiting for " + str(check))


def archive(source, output, version, *, export=True, broken=False, data_version=1):
    manifest = json.loads((source / "manifest.json").read_bytes())
    manifest.update(version=version, dataVersion=data_version)
    if not export:
        manifest["capabilities"].remove("file.export")
        del manifest["purposes"]["file.export"]
        del manifest["integration"]["locales"]["en"]["purposes"]["file.export"]
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as z:
        for path in source.iterdir():
            if path.name == "manifest.json":
                z.writestr("manifest.json", json.dumps(manifest, ensure_ascii=False))
            elif not broken or path.name != "app.js":
                z.write(path, path.name)
    return output


def verify(root, images):
    data = root / "data"
    plugin = "com.example.drafts"
    store = data / "business" / plugin
    payload = data / "plugins" / plugin / "current"
    registry = data / "registry.json"
    source = ROOT / "SDK/Examples/drafts"
    first = archive(source, root / "本地草稿.zbox", "1.0.0", export=False)
    update = archive(source, root / "update.zbox", "1.1.0")
    third = archive(source, root / "third.zbox", "1.2.0", broken=True)
    fourth = archive(source, root / "later.zbox", "1.3.0")
    same = archive(source, root / "same.zbox", "1.0.0")
    incompatible = archive(source, root / "v2.zbox", "2.0.0", data_version=2)
    other = root / "other.zbox"
    package(ROOT / "SDK/Examples/text-cleaner", other)

    def info():
        return json.loads(registry.read_bytes())[plugin]

    def review():
        return ui.request("package.review.state", "review", plugin=plugin)

    def show(file, kind):
        ui.request("package.review", path=str(file))
        wait_for(lambda: review()["kind"] or review()["issue"])
        result = review()
        assert result["kind"] == kind, result
        return result

    def confirm(button):
        ui.click("market.local.continue", dialogs=json.dumps([{"button": button}]))

    def evaluate(script):
        return ui.request("invoke", "evaluated", plugin=plugin, command="web.evaluate", script=script)["result"]

    def launch():
        ui.request("invoke", "opened", plugin=plugin)
        wait_for(lambda: evaluate("String(!document.querySelector('#draft').disabled)") == "true")

    def save(text):
        evaluate(f"""(() => {{ const d = document.querySelector('#draft'); d.value = {json.dumps(text)};
            d.dispatchEvent(new Event('input')); document.querySelector('#save').click(); return 'ok'; }})()""")
        target = store / "drafts/current.txt"
        wait_for(lambda: target.exists() and target.read_text() == text)

    with closing(Client(data, root / "host.log")) as client:
        ui = Session(client, images)
        ui.request("context", language="zh-CN", theme="light")
        assert not ui.settled()["installed"]
        show(first, "install")
        assert plugin in ui.screen("local:import", "import")
        confirm("取消")
        assert not payload.exists() and not store.exists()
        ui.click("market.local.cancel")
        wait_for(lambda: not list((data / "sessions/install").iterdir()))
        show(first, "install")
        # Swap the original file after preview. Confirmation must install the reviewed snapshot.
        original = first.read_bytes()
        first.write_bytes(other.read_bytes())
        confirm("导入")
        first.write_bytes(original)
        wait_for(lambda: review()["active"] == "false")
        assert info()["version"] == "1.0.0" and info()["enabled"]
        assert not ui.request("inspect", "metrics")["plugins"]
        assert set(ui.settled()["ids"].split(",")) == OFFICIAL_IDS
        ui.screen("details:" + plugin, "details")
        ui.request("navigate", page="home")
        ui.request("ui.click", title="本地草稿", keyCode="36")
        opened = window(client, plugin)
        launch()
        assert opened == window(client, plugin)
        assert evaluate("location.protocol") == "zbox-local:"
        print("PASS  Native review, cancel and snapshot, offline open, reuse", flush=True)
        save("保留的第一份草稿")
        ui.request("navigate", page=plugin)
        ui.screen(plugin, "settings")
        ui.click("local.preference.count")
        wait_for(lambda: evaluate("String(document.querySelector('#count').textContent === '')") == "true")
        assert json.loads((store / "settings.json").read_bytes())["web.count"] == "false"
        ui.request("ui.click", title="系统权限")
        ui.click("local.permission.storage.readText")
        ui.screen(plugin, "permissions")
        assert "storage.writeText" not in review()["granted"]
        evaluate("""window.testDenied = ''; toolbox.storage.writeText('drafts/current.txt','denied')
                    .catch(e => window.testDenied = e.code); 'ok'""")
        wait_for(lambda: evaluate("window.testDenied") == "permission_denied")
        assert (store / "drafts/current.txt").read_text() == "保留的第一份草稿"
        ui.click("local.permission.storage.readText")
        assert "storage.writeText" in review()["granted"]
        assert opened == window(client, plugin)
        evaluate("""(() => {const d = document.querySelector('#draft'); d.value += '!'; d.dispatchEvent(new Event('input')); return 'ok'})()""")
        wait_for(lambda: ui.request("plugin.inspect", "metrics", plugin=plugin)["dirty"] == "true")
        ui.request("disable", "cancelled", plugin=plugin, decision="cancel")
        ui.request("uninstall", "cancelled", plugin=plugin, decision="cancel")
        assert evaluate("document.querySelector('#draft').value") == "保留的第一份草稿!"
        evaluate("""(() => {const d = document.querySelector('#draft'); d.value = d.value.slice(0,-1); d.dispatchEvent(new Event('input')); return 'ok'})()""")
        wait_for(lambda: ui.request("plugin.inspect", "metrics", plugin=plugin)["dirty"] == "false")
        print("PASS  Typed settings, draft storage, live revoke/regrant and unsaved-close cancellation", flush=True)
        show(first, "current")
        ui.click("market.local.cancel")
        show(same, "")
        assert review()["issue"]
        ui.click("market.local.cancel")
        ui.request("package.import", "error", path=str(incompatible))
        assert opened == window(client, plugin)
        show(update, "update")
        ui.screen("local:import", "update")
        confirm("保留当前版本")
        assert opened == window(client, plugin)
        confirm("更新并沿用")
        wait_for(lambda: review()["active"] == "false")
        client.wait_absent(plugin)
        assert info()["version"] == "1.1.0" and review()["previous"] == "1.0.0"
        assert "file.export" not in review()["granted"]
        ui.request("navigate", page=plugin)
        ui.click("local.permission.file.export")
        assert "file.export" in review()["granted"]
        ui.request("package.import", "error", path=str(first))
        # A never-opened version must not replace the last good rollback point.
        ui.request("package.import", "installed", path=str(third))
        assert review()["previous"] == "1.0.0" and "file.export" not in review()["granted"]
        ui.request("invoke", "error", plugin=plugin)
        client.wait_absent(plugin)
        assert review()["previous"] == "1.0.0"
        ui.request("context", language="zh-CN", theme="dark")
        ui.request("navigate", page="details:" + plugin)
        ui.click("market.local.restore")
        ui.screen("local:restore:" + plugin, "rollback")
        ui.click("market.local.confirmRestore", dialogs=json.dumps([{"button": "恢复上一版本"}]))
        wait_for(lambda: info()["version"] == "1.0.0")
        assert not review()["previous"]
        launch()
        assert evaluate("document.querySelector('#draft').value") == "保留的第一份草稿"
        assert evaluate("document.querySelector('#count').textContent") == ""
        ui.request("package.import", "error", path=str(update))
        print("PASS  Update checks, failed first open, rollback after consecutive updates, high-water version", flush=True)
        ui.request("package.import", "installed", path=str(fourth))
        launch()
        save("新版本仍兼容")
        ui.request("disable", plugin=plugin, decision="discard")
        ui.request("package.restore", "installed", plugin=plugin)
        assert not info()["enabled"]
        assert (store / "drafts/current.txt").read_text() == "新版本仍兼容"
        ui.request("enable", plugin=plugin)
        launch()
        ui.request("uninstall", plugin=plugin, decision="discard")
        assert not review()["granted"] and not review()["previous"] and not payload.exists()
        assert (store / "drafts/current.txt").is_file()
        ui.request("package.import", "error", path=str(first))
        show(fourth, "reinstall")
        confirm("重装并沿用")
        wait_for(lambda: review()["active"] == "false")
        assert not ui.request("inspect", "metrics")["plugins"]
        ui.request("package.import", "installed", path=str(other))
        ui.request("invoke", "opened", plugin="com.example.text-cleaner")
        launch()
        assert evaluate("document.querySelector('#draft').value") == "新版本仍兼容"
        assert not (data / "business/com.example.text-cleaner/drafts").exists()
        print("PASS  Disabled rollback, retain newer draft, uninstall/reinstall and separate app storage", flush=True)
    # Simulate a damaged payload between launches.
    (payload / "app.js").write_text("throw Error('damaged')")
    with closing(Client(data, root / "repair.log")) as client:
        ui = Session(client, images)
        ui.request("invoke", "error", plugin=plugin)
        show(fourth, "repair")
        ui.request("navigate", page="my")
        ui.request("package.import", "installed", path=str(fourth))
        launch()
        assert evaluate("document.querySelector('#draft').value") == "新版本仍兼容"
        print("PASS  Integrity failure on restart, exact-archive repair with data retained", flush=True)

    # An older host that serialized the registry can remove new ownership fields.
    # Even with an unchanged transaction, no permissions may be silently carried forward.
    state = json.loads(registry.read_bytes())
    del state[plugin]["localOwner"]
    registry.write_text(json.dumps(state))
    with closing(Client(data, root / "old-host.log")) as client:
        ui = Session(client, images)
        assert not review()["granted"] and review()["adoption"] == "false"
        ui.request("invoke", "error", plugin=plugin)
        show(fourth, "repair")
        ui.click("market.local.cancel")
        ui.request("package.import", "installed", path=str(fourth))
        assert not review()["granted"]
        assert (store / "drafts/current.txt").read_text() == "新版本仍兼容"
        print("PASS  Old-host registry rewrite requires exact repair and fresh grants", flush=True)

    # A real pre-policy profile has no receipt, transaction stamp or source ZIP.
    legacy = "example.old"
    relative = "plugins/" + legacy + "/current"
    old = data / relative
    shutil.copytree(ROOT / "Tests/IntegrationSupport/local-echo", old)
    for name in ["icon.png", "icon-hover.png"]:
        shutil.copy2(source / name, old / name)
    manifest = json.loads((old / "manifest.json").read_bytes())
    manifest.update(id=legacy)
    (old / "manifest.json").write_text(json.dumps(manifest))
    state = json.loads(registry.read_bytes())
    state[legacy] = dict(installed=True, enabled=True, packagePath=relative, version=manifest["version"])
    registry.write_text(json.dumps(state))
    with closing(Client(data, root / "adoption.log")) as client:
        ui = Session(client, images)
        assert ui.request("package.review.state", "review", plugin=legacy)["adoption"] == "true"
        ui.request("invoke", "error", plugin=legacy)
        ui.request("package.adopt", "installed", plugin=legacy)
        assert "sha256" not in json.loads(registry.read_bytes())[legacy]
        ui.request("invoke", "opened", plugin=legacy)
        print("PASS  Explicit legacy adoption without inventing a ZIP digest", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--images", type=Path)
    args = parser.parse_args()
    if args.images:
        args.images.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="zbox-web-stage-a-") as folder:
        verify(Path(folder), args.images)
