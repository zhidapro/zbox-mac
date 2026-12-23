#!/usr/bin/env python3
"""Exercise the two SDK archives in a fresh Mac profile without repacking them."""
import argparse
from contextlib import closing
from hashlib import sha256
import json
from pathlib import Path
import tempfile

from verify import Client
from verify_app_catalog import window
from verify_local_web import wait_for
from verify_market_flow import Session


def verify(root, folder, images):
    data = root / "data"
    with closing(Client(data, root / "host.log")) as client:
        ui = Session(client, images)
        ui.request("context", language="zh-CN", theme="light")
        assert not ui.settled()["installed"]
        for name in ("text-cleaner", "drafts"):
            plugin = "com.example." + name
            path = folder / (name + ".zbox")
            digest = sha256(path.read_bytes()).hexdigest()

            def review():
                return ui.request("package.review.state", "review", plugin=plugin)

            def evaluate(script):
                return ui.request("invoke", "evaluated", plugin=plugin,
                                  command="web.evaluate", script=script)["result"]

            ui.request("package.review", path=str(path))
            wait_for(lambda: review()["kind"] or review()["issue"])
            assert review()["kind"] == "install", review()
            assert plugin in ui.screen("local:import", name + "-import")
            ui.click("market.local.continue", dialogs=json.dumps([{"button": "导入"}]))
            wait_for(lambda: review()["active"] == "false")
            state = json.loads((data / "registry.json").read_bytes())[plugin]
            assert state["enabled"] and state["sha256"] == digest, state
            ui.screen("details:" + plugin, name + "-details")
            ui.request("invoke", "opened", plugin=plugin)
            opened = window(client, plugin)
            assert evaluate("String(window.toolbox.bridgeVersion)") == "1"
            if name == "text-cleaner":
                result = evaluate(r"""(() => {
                    const input = document.querySelector('#input');
                    input.value = '  A  \n\n\n  B ';
                    input.dispatchEvent(new Event('input'));
                    return document.querySelector('#result').value;
                })()""")
                assert result == "A\n\nB", result
            else:
                wait_for(lambda: evaluate("String(!document.querySelector('#draft').disabled)") == "true")
                evaluate("""(() => {
                    const draft = document.querySelector('#draft');
                    draft.value = '跨平台测试';
                    draft.dispatchEvent(new Event('input'));
                    document.querySelector('#save').click();
                    return 'ok';
                })()""")
                saved = data / "business" / plugin / "drafts/current.txt"
                wait_for(lambda: saved.is_file() and saved.read_text() == "跨平台测试")
            ui.request("invoke", "opened", plugin=plugin)
            assert opened == window(client, plugin)
            assert sha256(path.read_bytes()).hexdigest() == digest
            print(f"PASS  {plugin} {state['version']} sha256={digest}", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, help="Folder with the two trusted SDK example .zbox files")
    parser.add_argument("--images", type=Path)
    args = parser.parse_args()
    if args.images:
        args.images = args.images.resolve()
        args.images.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as temp:
        verify(Path(temp), args.folder.resolve(), args.images)
