#!/usr/bin/env python3
"""Integration tests and measurements against the packaged app, using synthetic screen data."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import queue
import shutil
import subprocess
import tempfile
import threading
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
APP = Path(os.environ.get("ZBOX_TEST_APP", ROOT / "build/zBox.app"))


def native_architecture():
    # Query hardware, not Python's architecture: Python may itself be under Rosetta.
    result = subprocess.run(["/usr/sbin/sysctl", "-in", "hw.optional.arm64"],
                            check=True, capture_output=True, text=True)
    return "arm64" if result.stdout.strip() == "1" else "x86_64"


def bundle_executable(app):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    return app / "Contents/MacOS" / info["CFBundleExecutable"]


def prepare_integration_probes(directory):
    shutil.copytree(APP.parent / "Development", directory, ignore=shutil.ignore_patterns("dev.web", "Bundled"))
    shutil.copytree(ROOT / "Tests/IntegrationSupport/web-probe", directory / "dev.web")


class IdleInterrupted(Exception):
    def __init__(self, samples):
        self.samples = samples


class Client:
    def __init__(self, data, log, development=None):
        # Keep the graphical tests independent of the user's saved windows and macOS crash recovery.
        command = ["/usr/bin/arch", "-" + native_architecture(), str(bundle_executable(APP)), "--background",
                   "-ApplePersistenceIgnoreState", "YES"]
        development = APP.parent / "Development" if development is None else development
        env = dict(os.environ, TOOLBOX_TESTING="1", TOOLBOX_DATA_ROOT=str(data), TOOLBOX_FIXTURES=str(development))
        self.stderr = open(log, "w")
        self.started = time.perf_counter()
        self.process = subprocess.Popen(command, env=env,
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.stderr, text=True, bufsize=1)
        self.messages = queue.Queue()
        self.events = []
        def reader():
            for line in self.process.stdout:
                try:
                    self.messages.put(json.loads(line))
                except json.JSONDecodeError:
                    self.messages.put({"action": "invalid_stdout", "values": {"line": line[:120]}})
            self.messages.put({"action": "process_exited", "values": {}})
        threading.Thread(target=reader, daemon=True).start()
        self.ready = self.messages.get(timeout=20)
        assert self.ready["action"] == "host.ready", self.ready
        self.startup_ms = (time.perf_counter() - self.started) * 1000

    def command(self, action, values=None, timeout=25):
        id = str(uuid.uuid4())
        request = {"version": 1, "id": id, "action": action, "values": values or {}}
        self.process.stdin.write(json.dumps(request, ensure_ascii=False) + "\n")
        self.process.stdin.flush()
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            message = self.messages.get(timeout=max(0.01, deadline - time.monotonic()))
            self.events.append(message)
            if message["action"] == "process_exited":
                raise ChildProcessError("Host exited during " + action)
            if message.get("id") == id:
                if message["action"] == "overlay.ready":
                    continue
                return message
        raise TimeoutError(action)

    def send_without_wait(self, action, values=None):
        id = str(uuid.uuid4())
        self.process.stdin.write(json.dumps({"version": 1, "id": id, "action": action, "values": values or {}}) + "\n")
        self.process.stdin.flush()
        return id

    def wait_absent(self, id, timeout=8):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            state = self.command("inspect")["values"]["plugins"]
            if id + ":" not in state:
                return
            time.sleep(0.1)
        raise AssertionError("Plugin still running: " + id)

    def close(self):
        if self.process.poll() is None:
            self.command("quit")
            self.process.wait(timeout=10)
        self.stderr.close()


def size(path):
    return sum(p.stat().st_size for p in path.rglob("*") if p.is_file())


def capture_evidence(client, path):
    assert client.command("ui.export", {"path": str(path)})["action"] == "ok"


def verify(client, output, iterations):
    checks = []
    def expect(message, action):
        assert message["action"] == action, message
        return message["values"]
    def invoke(plugin, command="open", **values):
        return client.command("invoke", dict(plugin=plugin, command=command, **values))
    for plugin in ("official.screenshot", "official.pin"):
        expect(client.command("install", {"plugin": plugin}), "ok")
    expect(client.command("window.open"), "opened")
    time.sleep(0.3)
    capture_evidence(client, output / "host-home.png")
    for page in ["my", "official.screenshot", "official.pin", "general"]:
        expect(client.command("navigate", {"page": page}), "ok")
        capture_evidence(client, output / (page.replace("official.", "") + ".png"))
    expect(client.command("window.close"), "ok")
    window_timings = []
    for _ in range(20):
        window_timings.append(float(expect(client.command("window.open"), "opened")["elapsedMS"]))
        expect(client.command("window.close"), "ok")
    assert client.command("inspect")["values"]["plugins"] == ""
    checks.append("Opening all settings creates no plugin process or WebView")

    for id in ["dev.native", "dev.web"]:
        expect(client.command("install", {"plugin": id}), "ok")
        expect(invoke(id), "opened")
    native_pid = client.command("plugin.inspect", {"plugin": "dev.native"})["values"]["pid"]
    expect(invoke("dev.web", "settings", confirmBeforeClosing="true"), "ok")
    expect(invoke("dev.web", "web.edit"), "edited")
    time.sleep(0.2)
    expect(client.command("disable", {"plugin": "dev.web", "decision": "cancel"}), "cancelled")
    assert client.command("plugin.inspect", {"plugin": "dev.web"})["values"]["dirty"] == "true"
    expect(client.command("context", {"theme": "dark", "language": "en"}), "ok")
    expect(invoke("dev.native", "crash"), "error")
    client.wait_absent("dev.native")
    assert client.command("plugin.inspect", {"plugin": "dev.web"})["action"] == "metrics"
    expect(invoke("dev.native"), "opened")
    assert client.command("plugin.inspect", {"plugin": "dev.native"})["values"]["pid"] != native_pid
    expect(client.command("disable", {"plugin": "dev.web", "decision": "discard"}), "ok")
    client.wait_absent("dev.web")
    expect(client.command("enable", {"plugin": "dev.web"}), "ok")
    expect(invoke("dev.web"), "opened")
    assert client.command("plugin.inspect", {"plugin": "dev.web"})["values"]["dirty"] == "false"
    for id in ["dev.native", "dev.web"]:
        expect(client.command("uninstall", {"plugin": id, "decision": "discard"}), "ok")
        client.wait_absent(id)
    checks.append("Native/Web install, on-demand launch, crash isolation, retry, dirty cancellation, discard, disable, uninstall")
    expect(client.command("context", {"theme": "light", "language": "zh-CN"}), "ok")
    fixture = expect(client.command("fixture"), "fixture.ready")
    time.sleep(0.5)
    timings = []
    try:
        for index in range(iterations):
            result = client.command("capture", {"mode": "region"}, timeout=40)
            value = expect(result, "pin.shown")
            assert (int(value["width"]), int(value["height"])) == (int(640 * float(fixture["scale"])), int(360 * float(fixture["scale"])))
            timings.append(value)
            client.wait_absent("official.screenshot")
            expect(invoke("official.pin", "pin.transform", zoom="0.9", opacity="0.8", move="true"), "ok")
            expect(invoke("official.pin", "pin.toggle"), "ok")
            expect(invoke("official.pin", "pin.toggle"), "ok")
            if index == 0:
                pin_metrics = client.command("plugin.inspect", {"plugin": "official.pin"})["values"]
            if index % 5 == 4 or index == iterations - 1:
                expect(client.command("disable", {"plugin": "official.pin"}), "ok")
                client.wait_absent("official.pin")
                expect(client.command("enable", {"plugin": "official.pin"}), "ok")
        checks.append(f"{iterations} real ScreenCaptureKit region → four annotation types → PNG → independent pin; transform and cleanup")
        # The same render/export path must populate the real pasteboard.
        result = client.command("capture", {"output": "copy"}, timeout=40)
        expect(result, "completed"); client.wait_absent("official.screenshot")
        clipboard = expect(client.command("clipboard.inspect"), "clipboard.image")
        assert clipboard["width"] == str(int(640 * float(fixture["scale"])))
        expect(invoke("official.pin", "pin.clipboard"), "pin.shown")
        expect(client.command("disable", {"plugin": "official.pin"}), "ok"); client.wait_absent("official.pin")
        # Target unavailable keeps the capture session for copy/save/cancel.
        expect(client.command("capture", {"mode": "region"}, timeout=40), "pin.unavailable")
        assert client.command("plugin.inspect", {"plugin": "official.screenshot"})["action"] == "metrics"
        expect(client.command("disable", {"plugin": "official.screenshot"}), "ok"); client.wait_absent("official.screenshot")
        expect(client.command("enable", {"plugin": "official.screenshot"}), "ok")
        expect(client.command("enable", {"plugin": "official.pin"}), "ok")
        checks.append("PNG clipboard output and independent clipboard pin; disabled pin preserves capture session")
        saved = output / "annotated-capture.png"
        expect(client.command("capture", {"output": "save", "testSavePath": str(saved)}, timeout=40), "completed")
        client.wait_absent("official.screenshot")
        assert saved.read_bytes()[:8] == b"\x89PNG\r\n\x1a\n"
        expect(client.command("capture", {"mode": "window", "windowID": fixture["windowNumber"]}, timeout=40), "pin.shown")
        expect(client.command("disable", {"plugin": "official.pin"}), "ok"); client.wait_absent("official.pin")
        expect(client.command("enable", {"plugin": "official.pin"}), "ok"); client.wait_absent("official.screenshot")
        checks.append("Explicit PNG save and real desktop-independent window capture → pin")
        expect(client.command("capture", {"mode": "display", "annotate": "false"}, timeout=40), "pin.shown")
        full_pin_metrics = client.command("plugin.inspect", {"plugin": "official.pin"})["values"]
        expect(client.command("disable", {"plugin": "official.pin"}), "ok"); client.wait_absent("official.pin")
        expect(client.command("enable", {"plugin": "official.pin"}), "ok")
        client.wait_absent("official.screenshot")
        checks.append("Full-display capture → pin → complete process cleanup")
        cancelled_id = client.send_without_wait("capture", {"mode": "region"})
        stop_id = client.send_without_wait("disable", {"plugin": "official.screenshot"})
        expect(client.command("capture", {"mode": "region"}), "error")
        client.wait_absent("official.screenshot")
        state = client.command("inspect")["values"]
        assert "official.screenshot:" not in state["plugins"], state
        time.sleep(0.3)
        assert "official.pin:" not in client.command("inspect")["values"]["plugins"]
        expect(client.command("enable", {"plugin": "official.screenshot"}), "ok")
        assert any(event.get("id") == cancelled_id and event["action"] == "cancelled" for event in client.events)
        assert any(event.get("id") == stop_id and event["action"] == "ok" for event in client.events)
        checks.append("Disable during screenshot startup cancels pending action, waits for exit, and creates no late pin")
    finally:
        client.command("fixture.close")
    expect(client.command("window.open"), "opened")
    host_metrics = client.command("inspect")["values"]
    assert host_metrics["plugins"] == "", host_metrics
    assert host_metrics["sessionFiles"] == "0", host_metrics
    expect(client.command("window.close"), "ok")
    return {"checks": checks, "fixture": fixture, "captures": timings, "mainWindowMS": window_timings, "pinMetrics": pin_metrics,
            "fullDisplayPinMetrics": full_pin_metrics, "hostAfter": host_metrics, "events": client.events}


def idle(client, seconds, stabilize):
    print(f"Stabilizing {stabilize}s, then idle measurement {seconds}s", flush=True)
    time.sleep(stabilize)
    samples = []
    deadline = time.monotonic() + seconds
    while True:
        values = client.command("inspect")["values"]
        samples.append(values)
        if values["plugins"] != "":
            raise IdleInterrupted(samples)
        if time.monotonic() >= deadline:
            break
        time.sleep(min(5, max(0, deadline - time.monotonic())))
    return samples


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--iterations", type=int, default=10)
    parser.add_argument("--idle-seconds", type=int, default=600)
    parser.add_argument("--stabilize-seconds", type=int, default=60)
    parser.add_argument("--idle-rounds", type=int, default=3)
    parser.add_argument("--output", type=Path, default=ROOT / "measurements/raw/latest")
    parser.add_argument("--ui-only", action="store_true")
    parser.add_argument("--idle-only", action="store_true", help="Reuse matching integration results in --output; repeat idle rounds only")
    args = parser.parse_args()
    output = args.output.resolve(); output.mkdir(parents=True, exist_ok=True)
    report = {"build": json.loads((ROOT / "dist/build-metadata.json").read_text()), "idle": [],
              "environment": {"os": subprocess.check_output(["sw_vers"], text=True),
                              "machine": "Apple M4 / 32 GB; capture-session geometry is recorded by the native fixture", "timezone": "Asia/Shanghai"},
              "protocol": vars(args) | {"output": str(output)}}
    if args.idle_only:
        previous = json.loads((output / "results.json").read_text())
        assert previous["build"]["hostSHA256"] == report["build"]["hostSHA256"]
        assert "integration" in previous
        report = previous
        report["idle"] = []
        report["protocol"] = vars(args) | {"output": str(output)}
    report.setdefault("interruptions", [])
    try:
        with tempfile.TemporaryDirectory(prefix="zbox-verification-") as directory:
            temporary = Path(directory)
            data = temporary / "data"
            development = None
            if not args.ui_only and not args.idle_only:
                development = temporary / "Development"
                prepare_integration_probes(development)
            client = Client(data, output / "app.stderr.log", development=development)
            try:
                if not args.idle_only:
                    report["startupMS"] = client.startup_ms
                    report["defaultManagedBytes"] = size(data)
                    report["defaultCompleteLogicalBytes"] = size(APP) + size(data)
                if args.ui_only:
                    client.command("window.open"); time.sleep(1); capture_evidence(client, output / "host-welcome.png")
                else:
                    if not args.idle_only:
                        report["integration"] = verify(client, output, args.iterations)
                        print("Integration passed:", report["integration"]["checks"], flush=True)
                    for index in range(args.idle_rounds):
                        for attempt in range(3):
                            client.close(); client = Client(temporary / f"idle-{index}-{attempt}", output / f"idle-{index}-{attempt}.stderr.log")
                            try:
                                samples = idle(client, args.idle_seconds, args.stabilize_seconds)
                            except IdleInterrupted as error:
                                report["interruptions"].append({"round": index + 1, "attempt": attempt + 1, "samples": error.samples})
                                print(f"Round {index + 1} interrupted by a tool action; recorded and restarting", flush=True)
                                if attempt == 2:
                                    raise
                                continue
                            report["idle"].append(samples)
                            (output / "results.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
                            print(f"Idle round {index + 1} completed", flush=True)
                            break
            finally:
                client.close()
    finally:
        (output / "results.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print("Results:", output / "results.json", flush=True)


if __name__ == "__main__":
    main()
