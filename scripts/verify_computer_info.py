#!/usr/bin/env python3
"""Exercise Computer Info through the Debug host, using synthetic snapshots and a private pasteboard."""
import argparse
from contextlib import closing
import json
import os
from pathlib import Path
import shutil
import tempfile
import time
from unittest.mock import patch

from package_plugin import package
from verify import APP, ROOT, Client

PLUGIN = "official.computer-info"


def verify(root, screenshots):
    data = root / "data"
    registry = data / "registry.json"
    settings = data / "business" / PLUGIN / "settings.json"
    bundled = APP.parent / "Development/Bundled" / PLUGIN
    manifest = json.loads((bundled / "manifest.json").read_text())
    version = manifest["version"]
    assert manifest["runtime"] == "native" and not manifest.get("background")
    assert set(manifest["capabilities"]) == {"clipboard.writeText", "settings.read", "settings.open"}
    sample = json.loads((ROOT / "Tests/IntegrationSupport/computer-info.json").read_text())
    fixture = root / "snapshot.json"
    fixture.write_text(json.dumps(sample))
    hardware = sample["hardware"]
    wifi = sample["network"]["interfaces"][0]
    ip = wifi["ipv4"]
    sensitive = [hardware["computerName"], hardware["serialNumber"], hardware["hostName"],
                 ip, wifi["ipv6"], wifi["mask"], wifi["gateway"], wifi["mac"], *wifi["dns"],
                 *(vol["name"] for vol in sample["storage"]["volumes"])]
    hidden = json.dumps([s for s in sensitive if s])

    def start(log):
        with patch.dict(os.environ, TOOLBOX_COMPUTER_FIXTURE=str(fixture)):
            return closing(Client(data, root / log))

    def state():
        return json.loads(registry.read_text())[PLUGIN]

    def expect(operation, expected="ok", /, **values):
        reply = client.command(operation, values)
        assert reply["action"] == expected, (operation, values, reply)
        return reply["values"]

    def invoke(command, expected="ok", plugin=PLUGIN, **values):
        return expect("invoke", expected, plugin=plugin, command=command, **values)

    def evaluate(script, plugin=PLUGIN):
        return invoke("computer.evaluate", "evaluated", plugin=plugin, script=script)["result"]

    def wait(predicate, label):
        deadline = time.monotonic() + 10
        while not predicate():
            assert time.monotonic() < deadline, label
            time.sleep(.05)

    def check(condition, plugin=PLUGIN):
        wait(lambda: evaluate(f"String(Boolean({condition}))", plugin) == "true", condition)

    def click(action, parent=""):
        evaluate(f"""document.querySelector('{parent}[data-act="{action}"]').click()""")

    def assert_copy(text):
        wait(lambda: invoke("computer.copied", "copied")["text"] == text, "private pasteboard")

    def capture(name):
        if screenshots:
            screenshots.mkdir(exist_ok=True, parents=True)
            check("document.querySelector('#toast').hidden && Array.from(document.images).every(img => img.complete && img.naturalWidth)")
            invoke("computer.snapshot", "exported", path=str(screenshots.resolve() / (name + ".png")))

    def launch(**options):
        expect("window.open", "opened")
        expect("navigate", page="home")
        expect("ui.search", query="电脑信息")
        assert PLUGIN in expect("ui.launcher", "launcher")["ids"].split(",")
        expect("ui.click", title="电脑信息", **options)
        wait(lambda: expect("plugin.inspect", "metrics", plugin=PLUGIN).get("ready") == "true", "ready")
        check("!busy && snapshot.hardware && snapshot.storage && snapshot.network")
        metrics = expect("plugin.inspect", "metrics", plugin=PLUGIN)
        assert metrics["windows"] == "1" and metrics["title"] == "电脑信息"
        return metrics["pid"], metrics["windowNumber"]

    def fixture_refresh(snapshot, condition, parent=""):
        wait(lambda: expect("plugin.inspect", "metrics", plugin=PLUGIN)["busy"] == "false", "native reader")
        fixture.write_text(json.dumps(snapshot))
        click("refresh", parent)
        check("!busy && (" + condition + ")")

    with start("host.log") as client:
        expect("install", plugin=PLUGIN)
        assert state()["installed"] and state()["enabled"] and state()["version"] == version
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        expect("context", theme="light", language="zh-CN")
        window = launch()
        check("tab === 'overview' && !masked && document.documentElement.dataset.theme === 'light'")
        check("document.body.innerText.includes(snapshot.hardware.computerName) && "
              "document.body.innerText.includes(snapshot.hardware.cpu) && document.body.innerText.includes(snapshot.network.interfaces[0].ipv4)")
        check("document.querySelector('#content').scrollHeight <= document.querySelector('#content').clientHeight || innerHeight < 653")
        capture("overview")
        assert launch(keyCode="36") == window
        assert_copy("")
        evaluate(f"""document.querySelector('[data-act="copy"][data-value="{ip}"]').click()""")
        assert_copy(ip)
        check(f"{hidden}.every(s => !summary().includes(s)) && summary().includes(snapshot.hardware.cpu)")
        content = evaluate("summary()")
        click("preview")
        check("document.querySelector('dialog').open && document.querySelector('dialog pre').textContent === summary()")
        check("document.querySelector('dialog pre').scrollHeight <= document.querySelector('dialog pre').clientHeight || innerHeight < 653")
        capture("summary")
        click("dismiss")
        assert_copy(ip)
        click("summary")
        assert_copy(content)
        click("tab:system")
        check("!revealSerial && !document.body.innerHTML.includes(snapshot.hardware.serialNumber)")
        click("serial")
        check("revealSerial && document.body.innerText.includes(snapshot.hardware.serialNumber)")
        click("mask")
        for page in ("system", "hardware", "storage", "network", "overview"):
            click("tab:" + page)
            check(f"tab === '{page}' && masked && !revealSerial && {hidden}.every(s => !document.body.innerHTML.includes(s))")
        capture("masked")
        click("mask")
        for page in ("system", "hardware", "storage", "network"):
            click("tab:" + page)
            check(f"tab === '{page}' && !masked && !revealSerial")
            capture(page)

        wired = dict(name="en5", kind="ethernet", isPrimary=True, ipv4="10.0.0.36", mask="255.255.255.0",
                     gateway="10.0.0.1", dns=["10.0.0.1"], method="DHCP", mac="02:00:00:00:05:36", mtu=1500)
        dual = dict(sample, network=dict(interfaces=[wired, dict(wifi, isPrimary=False)]))
        fixture_refresh(dual, "document.body.innerText.includes('10.0.0.36') && document.body.innerText.includes('Wi-Fi')")
        capture("dual")
        fixture_refresh(dict(sample, network=dict(interfaces=[])),
                        f"document.body.innerText.includes('未找到本机 IP') && !document.body.innerHTML.includes('{ip}')")
        capture("no-address")
        fixture_refresh(sample, f"document.body.innerText.includes('{ip}')", ".fullstate ")
        click("tab:overview")
        desktop = dict(hardware, architecture="x86_64", model="Mac mini", modelIdentifier="Macmini8,1",
                       computerName="<em>Studio</em> " + "A" * 64, battery=None, cpu="Intel Core i7",
                       performanceCores=None, efficiencyCores=None, physicalCores=6, memoryBytes=16 * 1024**3,
                       gpus=[dict(name="Intel UHD Graphics 630", unified=True)],
                       displays=[dict(hardware["displays"][-1], main=True)])
        ipv6 = dict(wifi, ipv4=None, method=None, mask=None, gateway="fe80::1", dns=["2001:db8::1"],
                    ipv6="2001:db8:abcd:ef01:2345:6789:abcd:1234")
        fixture_refresh(dict(sample, hardware=desktop, network=dict(interfaces=[ipv6])),
                        "snapshot.hardware.architecture === 'x86_64' && document.body.innerText.includes(snapshot.network.interfaces[0].ipv6)")
        check("""document.querySelector('h1').textContent === snapshot.hardware.computerName && !document.querySelector('h1 em')
              && document.querySelector('.machine img').src.endsWith('#stand') && !summary().includes('统一内存')
              && !summary().includes(snapshot.network.interfaces[0].ipv6) && !summary().includes(snapshot.hardware.computerName)""")
        capture("desktop-ipv6")
        check("document.querySelector('.big .value').textContent === snapshot.network.interfaces[0].ipv6")
        click("copy", ".big ")
        assert_copy(ipv6["ipv6"])
        click("tab:system")
        check("!document.body.innerText.includes('电池与电源')")
        click("tab:overview")
        failed = dict(sample, hardware=dict(hardware, graphicsFailed=True, gpus=[], displays=[]))
        fixture_refresh(failed, "document.body.innerText.includes('未能读取') && document.body.innerText.includes(snapshot.hardware.cpu)")
        capture("graphics-failed")
        fixture_refresh(sample, "!snapshot.hardware.graphicsFailed && summary().includes('GPU')", ".empty ")
        fixture_refresh({}, """document.querySelector('.fullstate') && document.querySelector('[data-act="summary"]').disabled
                            && document.querySelector('[data-act="preview"]').disabled && !document.querySelector('[data-act="copy"]')""")
        capture("unavailable")
        fixture_refresh(sample, "snapshot.hardware && snapshot.network && snapshot.storage", ".fullstate ")
        for theme, language in [("dark", "zh-CN"), ("dark", "en"), ("light", "en"), ("system", "zh-CN"), ("light", "zh-CN")]:
            expect("context", theme=theme, language=language)
            appearance = "['dark','light'].includes(document.documentElement.dataset.theme)" if theme == "system" else (
                f"document.documentElement.dataset.theme === '{theme}'")
            check(f"{appearance} && document.documentElement.lang === '{language}' && !busy")
            title = "Computer Info" if language == "en" else "电脑信息"
            assert expect("plugin.inspect", "metrics", plugin=PLUGIN)["title"] == title
            capture(f"overview-{theme}-{language}")
        frame = invoke("window.placement.test", "window.frame")
        invoke("window.placement.test", "window.frame", operation="set", **dict(frame, width="780"))
        expect("context", theme="light", language="en")
        check("innerWidth === 780 && document.documentElement.lang === 'en'")
        for page in ("system", "hardware", "storage", "network", "overview"):
            click("tab:" + page)
            check("""document.documentElement.scrollWidth <= innerWidth &&
                     document.querySelector('#content').scrollWidth <= document.querySelector('#content').clientWidth""")
        capture("compact-en")
        invoke("window.placement.test", "window.frame", operation="set", **frame)
        expect("context", theme="light", language="zh-CN")
        check("document.documentElement.lang === 'zh-CN'")
        print("PASS  Home entries, reuse, private clipboard, masked fields, network, retry, languages and appearance", flush=True)

        invoke("window.chrome.test", "window.chrome", click="settings")
        wait(lambda: expect("ui.settings.state", "settings")["categories"].split(",") == ["基础设置", "应用快捷键"], "settings")
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["configured"] == "false"
        expect("shortcut.bind", plugin=PLUGIN, code="90", flags="1835008")
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["registered"] == "true"
        expect("ui.click", identifier="computer-info.hideSensitive")
        prefs = json.loads(settings.read_text())
        assert prefs["hideSensitive"] == "true"
        check("!masked")
        invoke("computer.close")
        client.wait_absent(PLUGIN)
        launch()
        check("masked")
        expect("disable", plugin=PLUGIN)
        client.wait_absent(PLUGIN)
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["registered"] == "false"

    # Simulate an older installed version without changing signed app contents.
    path = data / state()["packagePath"] / "manifest.json"
    path.write_text(json.dumps(dict(manifest, version="0.0.1")))
    records = json.loads(registry.read_text())
    records[PLUGIN]["version"] = "0.0.1"
    registry.write_text(json.dumps(records))
    with start("restart.log") as client:
        assert state()["version"] == "0.0.1" and not state()["enabled"]
        expect("install", plugin=PLUGIN)
        assert state()["version"] == version and not state()["enabled"]
        assert json.loads(expect("actions.invoke", "error", plugin=PLUGIN, action="open")["json"])["code"] == "unavailable"
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        expect("enable", plugin=PLUGIN)
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["registered"] == "true"
        launch(keyCode="36")
        check("masked")
        expect("uninstall", plugin=PLUGIN)
        client.wait_absent(PLUGIN)
        assert not state()["installed"] and json.loads(settings.read_text()) == prefs
        expect("install", plugin=PLUGIN)
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        launch()
        check("masked")
        invoke("computer.close")
        client.wait_absent(PLUGIN)

        # Ordinary imports reserve official.* IDs. Exercise the same payload with a temporary ID.
        source = root / "independent"
        shutil.copytree(bundled, source)
        independent = "example.computer-info"
        (source / "manifest.json").write_text(json.dumps(dict(manifest, id=independent, name="电脑信息导入测试")))
        archive = root / "computer-info.zbox"
        package(source, archive)
        expect("package.import", "installed", path=str(archive))
        expect("plugin.inspect", "absent", plugin=independent)
        invoke("open", "opened", plugin=independent)
        check(f"!busy && !masked && document.body.innerText.includes('{ip}')", independent)
        expect("uninstall", plugin=independent)
        client.wait_absent(independent)
    print("PASS  Computer Info", version, "settings, close, disable, upgrade, reinstall and independent import")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--screenshots", type=Path)
    args = parser.parse_args()
    if not __debug__:
        parser.error("Assertions must be enabled")
    with tempfile.TemporaryDirectory(prefix="zbox-computer-info-") as tmp:
        verify(Path(tmp), args.screenshots)
