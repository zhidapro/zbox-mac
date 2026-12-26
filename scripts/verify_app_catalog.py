#!/usr/bin/env python3
"""Exercise every settings page and Web home entry in a disposable local market profile."""
import argparse
from contextlib import closing
import hashlib
import json
import subprocess
from pathlib import Path
import tempfile
import time

from verify import APP, ROOT, Client
from verify_market_flow import OFFICIAL_IDS, Session


SETTINGS_ENTRIES = {"official." + name for name in
                    ("capture-pin", "switch", "layout", "clipboard", "reply", "input-source")}


def check_settings(ui, manifests):
    for language, theme, basic in [("zh-CN", "light", "基础设置"), ("en", "dark", "Basic settings")]:
        ui.request("context", language=language, theme=theme)
        ui.request("navigate", page="home")
        tiles = ui.request("ui.launcher", "launcher")["ids"].split(",")
        assert len(tiles) == len(manifests) and set(tiles) == manifests.keys(), tiles
        for plugin in manifests:
            ui.request("navigate", page=plugin)
            assert ui.request("statistics.inspect", "statistics")["page"] == plugin
            state = ui.request("ui.settings.state", "settings")
            groups = state["categories"].split(",")
            assert basic in groups and state["selected"] in groups, (plugin, state)
            for group in groups:
                ui.request("ui.section", title=group)
                selected = ui.request("ui.settings.state", "settings")["selected"]
                assert selected == group, (plugin, group, selected)
        running = ui.request("inspect", "metrics")["plugins"]
        assert not running, running
        print("PASS", len(manifests), "settings pages and section navigation", language, theme, flush=True)


def home(ui, manifest, keyboard):
    ui.request("window.open", "opened")
    ui.request("navigate", page="home")
    ui.request("ui.search", query=manifest["name"])
    assert manifest["id"] in ui.request("ui.launcher", "launcher")["ids"].split(","), manifest["id"]
    ui.request("ui.click", title=manifest["name"], **({"keyCode": "36"} if keyboard else {}))


def check_disabled(ui, manifests):
    ui.request("context", language="zh-CN", theme="light")
    for plugin in manifests:
        ui.request("disable", plugin=plugin, decision="discard")
    ui.request("navigate", page="home")
    visible = ui.request("ui.launcher", "launcher")["ids"].split(",")
    assert set(visible) == SETTINGS_ENTRIES, visible
    for plugin, manifest in manifests.items():
        if plugin in SETTINGS_ENTRIES:
            for keyboard in (False, True):
                home(ui, manifest, keyboard)
                assert ui.request("statistics.inspect", "statistics")["page"] == plugin, plugin
        ui.request("invoke", "error", plugin=plugin, command="open")
        ui.request("plugin.inspect", "absent", plugin=plugin)
        assert ui.request("shortcut.inspect", "shortcut", key=plugin)["registered"] == "false"
    for plugin in manifests:
        ui.request("enable", plugin=plugin)
    print("PASS  Disabled actions, shortcut removal and settings-only home entries", flush=True)


def window(client, plugin):
    deadline = time.monotonic() + 10
    while True:
        reply = client.command("plugin.inspect", {"plugin": plugin})
        state = reply["values"]
        if reply["action"] == "metrics" and state.get("windows") == "1":
            return state["pid"], state["windowNumber"]
        assert time.monotonic() < deadline, (plugin, reply)
        time.sleep(.05)


def check_web(ui, plugin, translate):
    def js(body):
        script = """(() => {
            const el = id => document.getElementById(id);
            function enter(id, value) {
                el(id).value = value;
                el(id).dispatchEvent(new Event('input', {bubbles:true}));
            }
        """ + body + "})()"
        return ui.request("invoke", "evaluated", plugin=plugin, command="web.evaluate", script=script)["result"]

    def wait(expression, timeout=10):
        deadline = time.monotonic() + timeout
        while js("return String(Boolean(" + expression + "))") != "true":
            assert time.monotonic() < deadline, (plugin, expression)
            time.sleep(.05)

    wait("document.readyState === 'complete' && document.body.innerText.length > 0")
    if plugin == "official.json":
        assert js(r"""enter('input', '{"n": 9007199254740993, "a": 1}'); el('compact').click();
                      return el('result').textContent;""") == '{"n":9007199254740993,"a":1}'
        assert "第 3 列" in js(r"""enter('input','"\\q"'); el('format').click(); return el('status').textContent;""")
    elif plugin == "official.sql":
        for mode in ["format", "compact", "clean"]:
            assert js("""enter('input','SELECT 1 * FROM t'); el('%s').click(); el('locate').click();
                         const e=el('input'); return e.value.slice(e.selectionStart,e.selectionEnd);""" % mode) == "FROM"
            assert "COUNT(*)" in js("""enter('input','SELECT COUNT(*) FROM t'); el('%s').click();
                                       return el('result').textContent;""" % mode)
    elif plugin == "official.diff":
        js(r"""enter('left','A\nold'); enter('right','A\nnew');""")
        wait("el('mergeButtons').children.length === 2")
        js("el('mergeButtons').firstElementChild.click();")
        wait("el('left').value === el('right').value && !el('mergeButtons').children.length")
    elif plugin == "official.calendar":
        wait("el('year').options.length === 199")
        assert js("""const m=el('month').value; el('next').click();
                     const changed=el('month').value!==m; el('previous').click();
                     return String(changed && el('month').value===m);""") == "true"
    elif plugin == "official.image-workbench":
        js("""window.checkImages = 'working';
            (async () => {
                const c=document.createElement('canvas'); c.width=10; c.height=100;
                const ctx=c.getContext('2d');ctx.fillStyle='red';ctx.fillRect(0,0,10,100);
                const blob=await new Promise(resolve=>c.toBlob(resolve));
                await addFiles([new File([blob], '$&{序号}.png', {type:'image/png'})]);
                const item=items[0];
                async function dimensions(settings) {
                    const output=await runImageWorker('resize',[item],settings);
                    const bitmap=await createImageBitmap(output[0].blob);
                    const result=bitmap.width+'x'+bitmap.height;
                    bitmap.close();
                    return result;
                }
                const percent=await dimensions({...defaults(),resizeMode:'percent',percent:1});
                document.querySelector('[data-tool="resize"]').click();
                enter('height','1');
                const fields=el('width').value+'x'+el('height').value;
                const preview=el('preview').width+'x'+el('preview').height;
                const pixels=await dimensions(preparedOptions());
                for (const [tool,params,width,height,mime] of [
                    ['compress',{mode:'target',target:5},10,100,'image/jpeg'],
                    ['crop',{ratio:1},10,10,'image/png'],
                    ['watermark',{text:'Z'},10,100,'image/png'],
                    ['flip',{rotation:90},100,10,'image/png'],
                    ['stitch',{gap:2},10,202,'image/jpeg'],
                    ['convert',{format:'webp'},10,100,'image/webp'],
                    ['grid',{ratio:1},10,10,'image/png'],
                    ['collage',{shape:'heart'},1200,600,'image/jpeg']
                ]) {
                    const batch=['stitch','collage'].includes(tool)?[item,item]:[item];
                    const outputs=await runImageWorker(tool,batch,{...defaults(),...params});
                    if(outputs.length!==(tool==='grid'?9:1)) throw Error(tool+' count');
                    let area=0;
                    for(const {blob} of outputs) {
                        if(blob.type!==mime) throw Error(tool+' '+blob.type);
                        const bitmap=await createImageBitmap(blob);
                        if(tool!=='grid' && (bitmap.width!==width || bitmap.height!==height))
                            throw Error(tool+' '+bitmap.width+'x'+bitmap.height);
                        area+=bitmap.width*bitmap.height;
                        bitmap.close();
                    }
                    if(area!==width*height) throw Error(tool+' area');
                }
                window.checkImages=[percent,fields,preview,pixels,nameFor(item,0)].join(' ');
            })().catch(e=>window.checkImages=String(e));""")
        wait("window.checkImages !== 'working'", 30)
        result = js("return window.checkImages;")
        assert result == "1x1 1x1 1x1 1x1 $&{序号}_01.png", result
    elif plugin == "official.translator":
        js("enter('input','Hello world');")
        wait("!el('translate').disabled")
        if translate:
            js("el('translate').click();")
            wait("document.querySelector('#results article p:not(.error)')?.innerText.includes('世界')", 35)
    elif plugin == "official.timestamp":
        wait("el('stamp').value && el('stampNow').textContent")
    elif plugin == "official.wechat-editor":
        wait("typeof WechatRenderer !== 'undefined'")
        wait("el('folderPath').textContent.endsWith('/ZBox/ZBox-official.wechat-editor')")


def restore_baseline(data, market):
    """Recreate an installed 2.0.5 library from exact distributed archives, without install-time changes."""
    baseline = json.loads((ROOT / "Tests/IntegrationSupport/official-2.0.5.json").read_bytes())
    assert len(baseline) == 24
    registry = {}
    for plugin, record in baseline.items():
        version = record["manifest"]["version"]
        relative = f"plugins/{plugin}/current"
        archive = market / "packages" / plugin / (version + ".zbox")
        assert hashlib.sha256(archive.read_bytes()).hexdigest() == record["sha256"], archive
        target = data / relative
        target.mkdir(parents=True)
        subprocess.run(["/usr/bin/ditto", "-x", "-k", str(archive), str(target)], check=True)
        assert json.loads((target / "manifest.json").read_bytes()) == record["manifest"]
        registry[plugin] = dict(installed=True, enabled=True, version=version, packagePath=relative, sha256=record["sha256"])
        business = data / "business" / plugin
        business.mkdir(parents=True)
        (business / "sentinel").write_text(plugin)
        # An existing profile can explicitly opt out of clipboard collection and background work.
        if plugin == "official.clipboard":
            registry[plugin]["clipboardCollectionApproved"] = False
        if plugin == "official.input-source":
            (business / "settings.json").write_text('{"automaticSwitching":"false"}')
    (data / "registry.json").write_text(json.dumps(registry))
    return registry


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live-translation", action="store_true", help="Translate the public sample 'Hello world'")
    parser.add_argument("--previous-market", type=Path,
                        help="Use the frozen 2.0.5 apps/macos directory as an existing installation")
    args = parser.parse_args()
    if not __debug__:
        parser.error("Assertions must be enabled")
    with tempfile.TemporaryDirectory(prefix="zbox-catalog-regression-") as tmp:
        root = Path(tmp)
        data = root / "data"
        before = restore_baseline(data, args.previous_market) if args.previous_market else None
        with closing(Client(data, root / "host.log")) as client:
            ui = Session(client, None)
            ids = ui.settled()["ids"].split(",")
            assert len(ids) == len(OFFICIAL_IDS) and set(ids) == OFFICIAL_IDS, ids
            if before:
                # Keep the historical library as-is. A new listing must not install on startup.
                assert before.keys() <= OFFICIAL_IDS
                ids = [plugin for plugin in ids if plugin in before]
            manifests = {}
            for plugin in ids:
                if before:
                    path = data / before[plugin]["packagePath"] / "manifest.json"
                else:
                    ui.request("install", plugin=plugin)
                    path = APP.parent / "Development/Bundled" / plugin / "manifest.json"
                manifests[plugin] = json.loads(path.read_bytes())
            if before:
                assert json.loads((data / "registry.json").read_bytes()) == before
                assert not (data / "local-packages").exists()
                print("PASS  24 previous official archives loaded without registry changes", flush=True)
            ui.request("window.open", "opened")
            check_settings(ui, manifests)
            check_disabled(ui, manifests)
            for plugin, manifest in manifests.items():
                if manifest["runtime"] != "web":
                    continue
                home(ui, manifest, False)
                opened = window(client, plugin)
                check_web(ui, plugin, args.live_translation)
                home(ui, manifest, True)
                assert opened == window(client, plugin), plugin
                ui.request("disable", plugin=plugin, decision="discard")
                client.wait_absent(plugin)
                print("PASS", plugin, "WebKit, mouse and Return, window reuse, disable", flush=True)

        if before:
            for plugin in before:
                assert (data / "business" / plugin / "sentinel").read_text() == plugin
            assert not (data / "local-packages").exists()


if __name__ == "__main__":
    main()
