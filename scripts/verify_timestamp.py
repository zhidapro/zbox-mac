#!/usr/bin/env python3
"""Run the Unix timestamp light app in WebKit with a disposable host profile."""
import argparse
from contextlib import closing
import json
from pathlib import Path
import shutil
import tempfile
import time

from package_plugin import package
from verify import APP, Client


PLUGIN = "official.timestamp"


def verify(root):
    data = root / "data"
    registry = data / "registry.json"
    settings = data / "business" / PLUGIN / "settings.json"
    bundled = APP.parent / "Development/Bundled" / PLUGIN
    version = json.loads((bundled / "manifest.json").read_text())["version"]

    def state(plugin=PLUGIN):
        return json.loads(registry.read_text())[plugin]

    def expect(operation, expected="ok", **values):
        reply = client.command(operation, values)
        assert reply["action"] == expected, (operation, values, reply)
        return reply["values"]

    def invoke(command, expected, plugin=PLUGIN, **values):
        return expect("invoke", expected, plugin=plugin, command=command, **values)

    def js(script, plugin=PLUGIN):
        source = "(() => { const $ = id => document.getElementById(id); " + script + " })()"
        return invoke("web.evaluate", "evaluated", plugin, script=source)["result"]

    def wait(condition, plugin=PLUGIN):
        deadline = time.monotonic() + 8
        while js(f"return String(Boolean({condition}))", plugin) != "true":
            assert time.monotonic() < deadline, (plugin, condition, js("return document.body.innerText", plugin))
            time.sleep(0.05)

    def enter(field, text):
        js(f"const input = $({json.dumps(field)}); input.value = {json.dumps(text)}; "
           "input.dispatchEvent(new Event('input', {bubbles: true}));")

    def launch(**options):
        expect("window.open", "opened")
        expect("navigate", page="home")
        expect("ui.search", query="timestamp")
        assert PLUGIN in expect("ui.launcher", "launcher")["ids"].split(",")
        expect("ui.click", title="Unix时间戳", **options)
        # Inspect before invoking test commands, which themselves can start a process.
        deadline = time.monotonic() + 8
        while True:
            reply = client.command("plugin.inspect", {"plugin": PLUGIN})
            if reply["action"] == "metrics" and reply["values"].get("windows") == "1":
                metrics = reply["values"]
                break
            assert time.monotonic() < deadline, reply
            time.sleep(0.05)
        wait("$('stamp')?.value && $('stampNow').textContent")
        return metrics["pid"], metrics["windowNumber"]

    with closing(Client(data, root / "host.log")) as client:
        expect("install", plugin=PLUGIN)
        assert state()["installed"] and state()["enabled"] and state()["version"] == version
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        expect("context", theme="light", language="zh-CN")
        window = launch()
        js("$('pause').click(); document.querySelector('[data-live=ms]').click(); $('fill').click()")
        wait("$('stamp').value.length === 13 && $('stamp').value === $('stampNow').textContent")
        js("document.querySelector('[data-mode=code]').click(); $('codeUnit').value = 'ms'; "
           "$('codeUnit').dispatchEvent(new Event('change'))")
        wait("!$('code').hidden && $('examples').querySelector('code').textContent === 'Date.now()'")
        js("document.querySelector('[data-mode=single]').click(); document.querySelector('[data-live=s]').click(); "
           "$('fill').click(); $('pause').click()")
        enter("dateText", "2023-11-14T22:13:20Z")
        wait("$('stamp').value === '1700000000'")
        repeated = launch(keyCode="36")
        assert repeated == window, (window, repeated)
        wait("$('stamp').value === '1700000000'")
        invoke("window.chrome.test", "window.chrome", click="settings")
        categories = expect("ui.settings.state", "settings")["categories"].split(",")
        assert set(categories) == {"基础设置", "应用快捷键"}, categories
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["configured"] == "false"
        expect("ui.popup", identifier="timestamp.timeZone", value="UTC")
        expect("ui.popup", identifier="timestamp.unit", value="ms")
        prefs = json.loads(settings.read_text())
        assert prefs["timeZone"] == "UTC" and prefs["unit"] == "ms", prefs
        invoke("web.window", "window", close="true")
        client.wait_absent(PLUGIN)
        expect("disable", plugin=PLUGIN)

    # Simulate a disabled previous installation in the disposable profile only.
    manifest = data / state()["packagePath"] / "manifest.json"
    manifest.write_text(json.dumps(dict(json.loads(manifest.read_text()), version="0.0.1")))
    records = json.loads(registry.read_text())
    records[PLUGIN]["version"] = "0.0.1"
    registry.write_text(json.dumps(records))
    with closing(Client(data, root / "restart.log")) as client:
        assert state()["version"] != version and not state()["enabled"]
        expect("install", plugin=PLUGIN)
        assert state()["version"] == version and not state()["enabled"]
        assert json.loads(expect("actions.invoke", "error", plugin=PLUGIN, action="open")["json"])["code"] == "unavailable"
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        expect("enable", plugin=PLUGIN)
        launch(keyCode="36")
        wait("$('unit').value === 'ms' && $('stamp').value.length === 13")
        js("$('stamp').value = '1000'; $('stamp').dispatchEvent(new InputEvent('input', {inputType:'insertFromPaste'}))")
        wait("$('unit').value === 'ms' && $('dateText').value === '1970-01-01 00:00:01.000'")
        js("$('stamp').value = '1700000000'; $('stamp').dispatchEvent(new InputEvent('input', {inputType:'insertFromPaste'}))")
        wait("$('unit').value === 's' && $('dateText').value === '2023-11-14 22:13:20'")
        enter("stamp", "1700000000123")
        wait("$('dateText').value === '2023-11-14 22:13:20.123'")
        enter("dateText", "2026-02-30 12:00:00")
        wait("!$('stamp').value && $('copyAll').disabled && !$('empty').hidden")
        js("document.querySelector('[data-mode=batch]').click()")
        js("$('batchInput').value = Array(10001).fill('0').join('\\n'); $('batchInput').dispatchEvent(new Event('input'))")
        wait("$('switch').disabled && $('copyBatch').disabled && $('batchInput').value.split('\\n').length === 10001")
        # An edit near the end of a multi-block conversion must not reset either pane.
        js("const input = $('batchInput'); input.value = Array(1001).fill('123').join('\\n'); "
           "input.dispatchEvent(new Event('input'))")
        wait("!$('copyBatch').disabled && $('out').querySelectorAll('.outLine').length === 1001")
        js("$('batchInput').scrollTop = 28000")
        wait("$('out').scrollTop === 28000 && $('out').querySelector('.outLine:last-child button svg')")
        js("const input = $('batchInput'); input.setRangeText('456', 3900, 3903); "
           "input.dispatchEvent(new Event('input'))")
        wait("!$('copyBatch').disabled && $('out').scrollTop === 28000 && $('batchInput').scrollTop === 28000 "
             "&& $('out').querySelectorAll('.outLine')[975].querySelector('button svg')")
        enter("batchInput", "2023-11-14T22:13:20Z")
        js("$('switch').click()")
        wait("$('batchInput').value === '2023-11-14T22:13:20Z' && $('out').textContent.includes('1700000000000')")
        js("$('switch').click()")
        batch = "1700000000\n\ninvalid\n1700000000123"
        enter("batchInput", batch)
        wait("!$('locate').hidden && $('out').textContent.includes('2023-11-14 22:13:20.123')")
        js("$('locate').click()")
        wait("$('batchInput').value.slice($('batchInput').selectionStart, $('batchInput').selectionEnd) === 'invalid'")
        js("$('switch').click()")
        wait("$('batchInput').value.includes('\\n\\n\\n2023-11-14 22:13:20.123')")
        js("$('switch').click()")
        wait(f"$('batchInput').value === {json.dumps(batch)}")
        js("$('timeZone').click(); $('search').value = 'America/New_York'; "
           "$('search').dispatchEvent(new Event('input')); $('zoneOptions').querySelector('button').click()")
        enter("batchInput", "1730611800\n1730615400")
        wait("$('out').textContent.includes('01:30:00 -04:00') && $('out').textContent.includes('01:30:00 -05:00')")
        js("$('switch').click()")
        wait("$('out').textContent.includes('1730611800000') && $('out').textContent.includes('1730615400000')")
        js("$('switch').click()")
        enter("batchInput", batch)
        for theme, language, text in [("dark", "en", "Batch"), ("light", "zh-CN", "批量转换")]:
            expect("context", theme=theme, language=language)
            wait(f"document.documentElement.dataset.theme === '{theme}' && !document.documentElement.hasAttribute('data-skin')"
                 f" && document.querySelector('[data-mode=batch]').textContent === '{text}'"
                 f" && !$('batch').hidden && $('batchInput').value === {json.dumps(batch)}")
        expect("disable", plugin=PLUGIN, decision="cancel")
        client.wait_absent(PLUGIN)
        expect("uninstall", plugin=PLUGIN)
        assert not state()["installed"] and json.loads(settings.read_text()) == prefs
        expect("install", plugin=PLUGIN)
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        launch()
        wait("$('unit').value === 'ms' && !$('batchInput').value")
        expect("disable", plugin=PLUGIN)
        client.wait_absent(PLUGIN)

        # Standalone imports reserve the official.* namespace. Exercise a copy of the actual payload.
        source, archive = root / "payload", root / "timestamp.zbox"
        shutil.copytree(bundled, source)
        path = source / "manifest.json"
        plugin = "example.timestamp"
        metadata = dict(json.loads(path.read_text()), id=plugin)
        path.write_text(json.dumps(metadata))
        package(source, archive)
        expect("package.import", "installed", path=str(archive))
        before = state(plugin)
        expect("plugin.inspect", "absent", plugin=plugin)
        invoke("open", "opened", plugin)
        wait("$('stamp')?.value", plugin)
        path.write_text(json.dumps(dict(metadata, version="999.0.0", minimumHostVersion="999.0.0")))
        package(source, archive)
        failure = expect("package.import", "error", path=str(archive))
        assert "999.0.0" in failure["message"] and state(plugin) == before, failure
        expect("plugin.inspect", "metrics", plugin=plugin)
        expect("uninstall", plugin=plugin)
        client.wait_absent(plugin)
    return version


if __name__ == "__main__":
    argparse.ArgumentParser(description=__doc__, epilog="Set ZBOX_TEST_APP for a non-default build.").parse_args()
    with tempfile.TemporaryDirectory(prefix="zbox-timestamp-") as directory:
        result = verify(Path(directory))
    print(json.dumps({"status": "passed", "app": str(APP), "plugin": PLUGIN, "version": result}))
