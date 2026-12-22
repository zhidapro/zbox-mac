#!/usr/bin/env python3
"""Exercise the native light app and WebKit renderer with a temporary host profile and offline fixtures."""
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
from verify import APP, Client

PLUGIN = "official.network-assistant"


def samples():
    china = dict(ip="203.0.113.24", location="中国 · 上海", isp="中国电信", asn="AS4134", ms=28)
    global_exit = dict(ip="198.51.100.62", location="日本 · 东京", isp="IIJ", asn="AS2497", ms=86)
    other = dict(ip="2001:db8:1234:0:21::6821", location="美国 · 洛杉矶", isp="Example", asn="AS64500", ms=123)
    local = dict(ip="192.168.1.28", kind="wifi", interface="en0", mask="255.255.255.0", gateway="192.168.1.1")
    results = dict(v4=china, local=dict(ip=local["ip"], local=local), s0=china, s1=dict(china, ms=33),
                   s2=global_exit, s3=dict(global_exit, ms=97))
    for index, ms in enumerate([18, 32, 24, 39, 113, 94, 82, 151]):
        results[f"l{index}"] = dict(ms=ms)
    sites = Path(__file__).resolve().parents[1] / "Sources/NetworkAssistantPlugin/Resources/sites.json"
    for index, row in enumerate(json.loads(sites.read_text())):
        route = china if row["g"] == "国内" else other if row["type"] == "AI" else global_exit
        if row["domain"] == "chatgpt.com":
            route = global_exit
        if row["domain"] == "grok.com":
            route = dict(other, ip="2001:db8:1234:0:21::68ac")
        results[row["id"]] = dict(route, ms=route["ms"] + index % 37)
    return results


def verify(root, screenshots):
    data = root / "data"
    registry = data / "registry.json"
    settings = data / "business" / PLUGIN / "settings.json"
    bundled = APP.parent / "Development/Bundled" / PLUGIN
    version = json.loads((bundled / "manifest.json").read_text())["version"]
    fixture = root / "samples.json"
    fixture.write_text(json.dumps(samples()))

    def state():
        return json.loads(registry.read_text())[PLUGIN]

    def expect(operation, expected="ok", **values):
        reply = client.command(operation, values)
        assert reply["action"] == expected, (operation, values, reply)
        return reply["values"]

    def invoke(command, expected, **values):
        return expect("invoke", expected, plugin=PLUGIN, command=command, **values)

    def evaluate(script):
        return invoke("network.evaluate", "evaluated", script=script)["result"]

    def check(condition):
        deadline = time.monotonic() + 8
        while evaluate(f"String(Boolean({condition}))") != "true":
            assert time.monotonic() < deadline, condition
            time.sleep(0.05)

    def click(action):
        evaluate(f"""document.querySelector('[data-act="{action}"]').click()""")

    def capture(name):
        if screenshots:
            screenshots.mkdir(exist_ok=True, parents=True)
            invoke("network.snapshot", "exported", path=str(screenshots.resolve() / (name + ".png")))

    def launch(**options):
        expect("window.open", "opened")
        expect("navigate", page="home")
        expect("ui.search", query="网络助手")
        assert PLUGIN in expect("ui.launcher", "launcher")["ids"].split(",")
        expect("ui.click", title="网络助手", **options)
        deadline = time.monotonic() + 8
        while True:
            metrics = expect("plugin.inspect", "metrics", plugin=PLUGIN)
            if metrics["windows"] == "1" and metrics["ready"] == "true":
                break
            assert time.monotonic() < deadline, metrics
            time.sleep(0.05)
        check("started && sites.length === 100")
        return metrics["pid"], metrics["windowNumber"]

    def start(log):
        with patch.dict(os.environ, TOOLBOX_NETWORK_FIXTURE=str(fixture)):
            return closing(Client(data, root / log))

    with start("host.log") as client:
        expect("install", plugin=PLUGIN)
        assert state()["installed"] and state()["enabled"] and state()["version"] == version
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        expect("context", theme="light", skin="clear-sky", language="zh-CN")
        window = launch()
        check("tab === 'home' && !page().batch && !page().results.size && !privacy.ip")
        capture("welcome")
        click("run")
        click("stop")
        check("page().stopped && !page().batch && !page().results.size")
        click("run")
        check("page().results.size === 14 && page().results.get('v4').ip === '203.0.113.24'")
        check("""document.querySelector('.linkrow[data-host="x.com"]').innerText.includes('X/Twitter')
                 && !report().includes('jsDelivr') && document.querySelectorAll('.linkrow').length === 8""")
        check("document.querySelector('.addr.local').innerText.includes('Wi-Fi') && !document.querySelector('.addr.v6')")
        check("['192.168.1.28','en0','255.255.255.0','192.168.1.1'].every(s => document.body.innerText.includes(s) && report().includes(s))")
        capture("overview")
        assert launch(keyCode="36") == window
        check("page().results.size === 14")
        fixture.write_text(json.dumps(dict(samples(), local=dict(error="noLocalIP"))))
        click("run")
        check("!page().batch && page().results.get('local').error === 'noLocalIP' && !report().includes('192.168.1.28')")
        check("page().results.get('v4').ip === '203.0.113.24'")
        capture("local-unavailable")
        fixture.write_text(json.dumps(samples()))
        click("retry:local")
        check("!page().batch && report().includes('192.168.1.28') && page().results.size === 14")
        offline = {key: dict(error="offline") for key in samples()}
        offline["local"] = dict(ip="10.0.0.12", local=dict(ip="10.0.0.12", kind="ethernet", interface="en3"))
        fixture.write_text(json.dumps(offline))
        click("run")
        check("!page().batch && document.body.innerText.includes('10.0.0.12') && document.body.innerText.includes('无法连接网络')")
        check("document.body.innerText.includes('以太网') && !report().includes('192.168.1.1')")
        capture("offline")
        fixture.write_text(json.dumps(samples()))
        click("run")
        check("!page().batch && report().includes('192.168.1.28')")
        click("menu")
        click("hide:0")
        check("privacy.ip && !/203\\.0|198\\.51|192\\.168|255\\.255/.test(document.body.innerHTML + report())")
        click("menu")
        click("hide:0")
        click("split")
        check("!page().results.size && !page().batch && visibleSites().length === 100")
        timing = json.loads(evaluate("JSON.stringify(sites.filter(s => s.timingOnly).map(s => s.id))"))
        assert len(timing) <= 65
        check("sites.filter(s => s.g === '国内' && !s.timingOnly).length >= 17")
        check("document.body.innerText.includes('仅测连通性')")
        replies = samples()
        for key in timing:
            replies[key] = dict(ms=replies[key]["ms"], error="noIP")
        replies["r14"] = dict(error="noIP", ms=45)
        replies["r6"] = dict(error="timeout")
        fixture.write_text(json.dumps(replies))
        click("group:社交社区")
        evaluate("$('region').value='国际'; $('region').dispatchEvent(new Event('change',{bubbles:true}))")
        evaluate("$('search').value='twitter'; $('search').dispatchEvent(new Event('input',{bubbles:true}))")
        check("visibleSites().length === 1 && visibleSites()[0].domain === 'x.com'")
        click("run")
        check("page().results.size === 1 && report().includes('x.com')")
        click("reset")
        click("run")
        check("page().results.size === 100 && document.querySelectorAll('.routecard').length === 4")
        check("['2001:db8:1234:0:21::6821','2001:db8:1234:0:21::68ac','IPv4','IPv6'].every(s => "
              "document.querySelector('#sitetable').textContent.includes(s) && report().includes(s))")
        check("!report().includes('192.168.1.28')")
        check("report().includes('请求超时') && report().includes('未返回 IP') && report().includes('仅测连通性')")
        capture("sites")
        click("group:AI")
        evaluate("$('region').value='国际'; $('region').dispatchEvent(new Event('change',{bubbles:true}))")
        check("visibleSites().some(s => s.domain === 'claude.ai') && visibleSites().some(s => s.domain === 'chatgpt.com')")
        capture("dual-stack")
        click("hide:0")
        check("!/(2001:db8|198\\.51|203\\.0)/.test(document.body.innerHTML + report())")
        click("hide:0")
        click("reset")
        evaluate("$('region').value='国内'; $('region').dispatchEvent(new Event('change',{bubbles:true}))")
        check("visibleSites().length === 42 && report().includes('perfops.byte-test.com') && report().includes('dns-detect.alicdn.com')")
        check("report().includes('搜狗') && report().includes('仅测连通性') && !report().includes('x.com  ')")
        capture("domestic")
        click("reset")
        click("route:0")
        check("visibleSites().length > 1 && visibleSites().every(s => s.g === '国内' && !s.timingOnly)")
        click("reset")
        click("group:异常")
        check("visibleSites().length === 1 && visibleSites()[0].id === 'r6'")
        fixture.write_text(json.dumps({"r6": dict(error="noIP", ms=108)}))
        click("retry:all")
        check("!page().batch && visibleSites().length === 100 && !report().includes('请求超时') && report().includes('未返回 IP')")
        fixture.write_text(json.dumps(samples()))
        click("home")
        for theme, skin, language in [("dark", "clear-sky", "zh-CN"), ("dark", "minimal", "en"),
                                      ("light", "lavender", "zh-CN"), ("light", "rose-white", "zh-CN")]:
            expect("context", theme=theme, skin=skin, language=language)
            check(f"document.documentElement.dataset.theme === '{theme}' && document.documentElement.dataset.skin === '{skin}'"
                  f" && document.documentElement.lang === '{language}' && page().results.size === 14")
            capture("overview-" + skin)
        invoke("window.chrome.test", "window.chrome", click="settings")
        categories = expect("ui.settings.state", "settings")["categories"].split(",")
        assert categories == ["基础设置", "应用快捷键"], categories
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["configured"] == "false"
        expect("shortcut.bind", plugin=PLUGIN, code="90", flags="1835008")
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["registered"] == "true"
        expect("ui.popup", identifier="network-assistant.timeout", value="10")
        for key in ("autoCheck", "hideIP"):
            expect("ui.click", identifier="network-assistant." + key)
        prefs = json.loads(settings.read_text())
        assert all(prefs[k] == v for k, v in dict(timeout="10", autoCheck="true", hideIP="true").items()), prefs
        check("privacy.ip && !page().batch && !/192\\.168|255\\.255/.test(document.body.innerHTML + report())")
        click("split")
        click("run")
        invoke("network.close", "ok")
        client.wait_absent(PLUGIN)
        expect("disable", plugin=PLUGIN)
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["registered"] == "false"

    # A disabled installation must stay disabled after a bundled update.
    manifest = data / state()["packagePath"] / "manifest.json"
    manifest.write_text(json.dumps(dict(json.loads(manifest.read_text()), version="0.0.1")))
    records = json.loads(registry.read_text())
    records[PLUGIN]["version"] = "0.0.1"
    registry.write_text(json.dumps(records))
    with start("restart.log") as client:
        assert state()["version"] != version and not state()["enabled"]
        expect("install", plugin=PLUGIN)
        assert state()["version"] == version and not state()["enabled"]
        assert json.loads(expect("actions.invoke", "error", plugin=PLUGIN, action="open")["json"])["code"] == "unavailable"
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        expect("enable", plugin=PLUGIN)
        assert expect("shortcut.inspect", "shortcut", plugin=PLUGIN)["registered"] == "true"
        launch(keyCode="36")
        check("privacy.ip && page().results.size === 14 && !pages.split.results.size && !pages.split.batch")
        click("split")
        click("run")
        expect("disable", plugin=PLUGIN)
        client.wait_absent(PLUGIN)
        expect("uninstall", plugin=PLUGIN)
        assert not state()["installed"] and json.loads(settings.read_text()) == prefs
        expect("install", plugin=PLUGIN)
        expect("plugin.inspect", "absent", plugin=PLUGIN)
        launch()
        check("privacy.ip && page().results.size === 14 && !pages.split.results.size")
        invoke("network.close", "ok")
        client.wait_absent(PLUGIN)

        # Package imports reserve official.* IDs. Exercise the actual app and resources under a temporary ID.
        source = root / "independent"
        shutil.copytree(bundled, source)
        path = source / "manifest.json"
        independent = "example.network-assistant"
        path.write_text(json.dumps(dict(json.loads(path.read_text()), id=independent, name="网络助手导入测试")))
        archive = root / "network-assistant.zbox"
        package(source, archive)
        expect("package.import", "installed", path=str(archive))
        expect("plugin.inspect", "absent", plugin=independent)
        expect("invoke", "opened", plugin=independent, command="open")
        result = expect("invoke", "evaluated", plugin=independent, command="network.evaluate",
                        script="String(started && sites.length === 100 && !page().batch)")
        assert result["result"] == "true"
        expect("uninstall", plugin=independent)
        client.wait_absent(independent)
    print("Network Assistant", version, "GUI checks passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--screenshots", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="zbox-network-") as tmp:
        verify(Path(tmp), args.screenshots)
