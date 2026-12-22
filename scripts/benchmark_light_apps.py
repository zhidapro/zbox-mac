#!/usr/bin/env python3
"""Time local Debug light apps in an isolated profile. No screen/audio capture or live feed requests."""
import argparse
from contextlib import closing
import json
import os
from pathlib import Path
from statistics import median
import tempfile
import time
from unittest.mock import patch
import uuid

from verify import APP, Client, ROOT
from verify_market_flow import Session
from verify_native_tools import notes_fixture
from verify_network_assistant import samples


# Exercise startup and IPC only where opening would capture the display, fetch feeds or switch input.
INSPECT_ONLY = {"screenshot", "capture-pin", "colorpicker", "hot-news", "input-source"}
WEB = {"diff", "json", "sql", "timestamp", "translator", "wechat-editor", "image-workbench", "calendar"}


def web_workload(ui, plugin):
    def evaluate(script):
        return ui.request("invoke", "evaluated", plugin=plugin, command="web.evaluate", script=script)["result"]
    source = (ROOT / "Tests/light-app-performance.js").read_text()
    evaluate(source.replace("__APP_ID__", json.dumps(plugin)))
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        result = json.loads(evaluate("JSON.stringify(window.benchmarkResult)"))
        if result is not None:
            if "error" in result:
                raise AssertionError((plugin, result))
            return result
        time.sleep(.04)
    raise TimeoutError(plugin)


def measure(ui, plugin, rounds, idle, web):
    short = plugin.split(".")[1]
    command = "inspect" if short in INSPECT_ONLY else "open"
    expected = "metrics" if command == "inspect" else "pin.empty" if short == "pin" else "opened"
    report = {"command": command}
    for i in range(rounds):
        ui.request("plugin.inspect", "metrics" if short == "clipboard" else "absent", plugin=plugin)
        response = ui.request("invoke", expected, plugin=plugin, command=command)
        report.setdefault("startMS", []).append(float(response["elapsedMS"]))
        first = ui.request("plugin.inspect", "metrics", plugin=plugin)
        warm = ui.request("invoke", "ok" if short == "recording" else expected, plugin=plugin, command=command)
        report.setdefault("repeatMS", []).append(float(warm["elapsedMS"]))
        last = ui.request("plugin.inspect", "metrics", plugin=plugin)
        assert first["pid"] == last["pid"] and first.get("windowNumber") == last.get("windowNumber"), plugin
        if i == rounds - 1 and idle:
            time.sleep(.5)
            start = ui.request("plugin.inspect", "metrics", plugin=plugin)
            time.sleep(idle)
            end = ui.request("plugin.inspect", "metrics", plugin=plugin)
            cpu = float(end["cpuSeconds"]) - float(start["cpuSeconds"])
            elapsed = float(end["uptimeMS"]) - float(start["uptimeMS"])
            # Process only. WebKit content runs separately.
            report["idleCPUPercent"] = round(cpu * 100000 / elapsed, 2)
            report["footprintMiB"] = round(int(end["footprintBytes"]) / 2**20, 1)
        if web and short in WEB:
            report.setdefault("webMS", []).append(web_workload(ui, plugin))
        ui.request("disable", plugin=plugin, decision="discard")
        ui.client.wait_absent(plugin)
        if i + 1 < rounds:
            ui.request("enable", plugin=plugin)
    return report


def benchmark(root, args):
    data = root / "data"
    notes_fixture(root / "notes")
    fixture = root / "network.json"
    fixture.write_text(json.dumps(samples()))
    with patch.dict(os.environ, TOOLBOX_TEST_CLIPBOARD="zbox.perf." + uuid.uuid4().hex,
                    TOOLBOX_NOTES_TEST_SOURCE=str(root / "notes"), TOOLBOX_NETWORK_FIXTURE=str(fixture)):
        with closing(Client(data, root / "install.log")) as client:
            ui = Session(client, None)
            catalog = ui.settled()["ids"].split(",")
            ids = ["official." + name for name in args.only] if args.only else sorted(catalog)
            assert set(ids) <= set(catalog) and len(ids) == len(set(ids))
            for plugin in ids:
                ui.request("install", plugin=plugin)
        if "official.clipboard" in ids:
            # As in verify_native_tools, model prior consent only for the private test board.
            registry = data / "registry.json"
            states = json.loads(registry.read_bytes())
            states["official.clipboard"]["clipboardCollectionApproved"] = True
            registry.write_text(json.dumps(states))
        if "official.calendar" in ids:
            folder = data / "business/official.calendar/calendar-data"
            folder.mkdir(parents=True, exist_ok=True)
            (folder / "checks.json").write_text(json.dumps({y: time.time() - 978307200 + 3600 for y in range(2024, 2100)}))
        with closing(Client(data, root / "host.log")) as client:
            ui = Session(client, None)
            ui.request("context", language="zh-CN", theme="light")
            ui.request("window.open", "opened")
            settings = {plugin: [] for plugin in ids}
            for _ in range(args.rounds):
                for plugin in ids:
                    ui.request("navigate", page="home")
                    start = time.perf_counter()
                    ui.request("navigate", page=plugin)
                    settings[plugin].append((time.perf_counter() - start) * 1000)
                    assert ui.request("statistics.inspect", "statistics")["page"] == plugin
            ui.request("window.close")
            running = ui.request("inspect", "metrics")["plugins"]
            if "official.clipboard" in ids:
                # Clipboard monitoring starts with the host. Measure its panel separately.
                ids.remove("official.clipboard")
                ids.insert(0, "official.clipboard")
                assert running.startswith("official.clipboard:") and "," not in running, running
            else:
                assert not running, running
            results = {}
            for plugin in ids:
                report = measure(ui, plugin, args.rounds, args.idle, args.web)
                report["settingsMS"] = settings[plugin]
                results[plugin] = report
                print(plugin, report["command"], {k: round(median(v), 2) if k in ("startMS", "repeatMS", "settingsMS") else v
                                                  for k, v in report.items() if k != "command"}, flush=True)
            assert not ui.request("inspect", "metrics")["plugins"]
            return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--idle", type=float, default=1, help="Idle sample in seconds, 0 to skip")
    parser.add_argument("--only", nargs="+", help="Short IDs, e.g. diff sql")
    parser.add_argument("--web", action="store_true", help="Also time WebKit interaction workloads")
    parser.add_argument("--output", type=Path)
    options = parser.parse_args()
    if not __debug__ or options.rounds < 1 or options.idle < 0:
        parser.error("Enable assertions, use positive rounds and non-negative idle time")
    if not APP.with_suffix(".app.dSYM").exists() or not (APP.parent / "apps/macos/catalog.json").is_file():
        parser.error("Set ZBOX_TEST_APP to a local Debug build with its adjacent market")
    with tempfile.TemporaryDirectory(prefix="zbox-bench-") as directory:
        results = benchmark(Path(directory).resolve(), options)
    if options.output:
        options.output.write_text(json.dumps(results, indent=2) + "\n")
