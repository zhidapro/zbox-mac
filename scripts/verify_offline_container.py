#!/usr/bin/env python3
"""Run a WebContainer against synthetic offline pages and a loopback-only observation socket."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import select
import shutil
import socket
import subprocess
import tempfile
import time
import uuid

from verify import APP, ROOT, bundle_executable


def policy_for(folder, business, manifest):
    records = []
    for path in sorted(folder.iterdir()):
        data = path.read_bytes()
        records.append(f"{path.name}\0{len(data)}\0{hashlib.sha256(data).hexdigest()}\n")
    return dict(pluginID=manifest["id"], root=folder.as_uri(), businessRoot=business.as_uri(),
                session=str(uuid.uuid4()), generation=str(uuid.uuid4()), revision=1,
                granted=manifest["capabilities"], expires=time.time() - 978307200 + 1800,
                indexDigest=hashlib.sha256("".join(records).encode()).hexdigest())


def verify(executable, schema, listener, temporary, broken=False):
    folder, business = temporary / "resources", temporary / "data"
    folder.mkdir()
    business.mkdir()
    icon = ROOT / "assets/visual-identity/tools/png/json-120.png"
    for filename in ["icon.png", "icon-hover.png"]:
        shutil.copy2(icon, folder / filename)
    permissions = ["storage.readText", "storage.writeText", "settings.read", "clipboard.writeText", "settings.open"]
    manifest = dict(id="example.offline", schemaVersion=schema, version="1.0.0", hostProtocol=1,
                    name="Offline container probe", platforms=["macos"], minimumHostVersion="2.0.5",
                    icon="icon.png", hoverIcon="icon-hover.png", capabilities=permissions, runtime="web",
                    entry="index.html", web=dict(storageDirectories=["drafts"]))
    if schema == 3:
        manifest.update(publisher={"name": "Synthetic test"}, purposes={key: "Local test" for key in permissions},
                        integration={"settings": [dict(key="trim", title="Trim", type="boolean", group="basic", default=True)]})
        manifest["web"]["bridgeVersion"] = 1
    (folder / "manifest.json").write_text(json.dumps(manifest))
    (folder / "index.html").write_text(
        '<!doctype html><link rel="stylesheet" href="local.css"><h1>Probe</h1>'
        '<textarea></textarea><script type="module" src="main.js"></script>')
    (folder / "local.css").write_text("h1 { font-size: 27px; }")
    (folder / "value.js").write_text("export const title = 'loaded';")
    (folder / "main.js").write_text("""
        import {title} from './value.js';
        window.statusResult = {title};
        const gateway = 'http://127.0.0.1:PORT/';
        const result = window.statusResult;
        toolbox.lifecycle.ready();
        document.querySelector('textarea').addEventListener('input', () => toolbox.lifecycle.setDirty(true));
        const test = (name, request) => request.then(value => result[name] = value)
          .catch(err => result[name] = err.code || 'refused');
        toolbox.capabilities.onChanged(v => result.changed = v);
        toolbox.settings.onChanged(v => result.updated = v);
        toolbox.lifecycle.onOpen(() => result.opens = (result.opens || 0) + 1);
        test('settings', toolbox.settings.get());
        test('caps', toolbox.capabilities.get());
        test('storage', toolbox.storage.writeText('drafts/demo.txt','draft').then(() => toolbox.storage.readText('drafts/demo.txt')));
        test('noGesture', toolbox.settings.open());
        test('network', toolbox.network.fetch(gateway));
        test('archive', toolbox.archive.list());
        test('fetch', fetch(gateway + 'direct'));
        const link = document.createElement('link');
        link.rel = 'preconnect'; link.href = gateway; document.head.append(link);
        const picture = new Image();
        picture.src = gateway + 'image'; document.body.append(picture);
        const script = document.createElement('script');
        script.src = gateway + 'script'; document.body.append(script);
        result.restricted = !window.RTCPeerConnection && !window.WebSocket && !navigator.clipboard;
    """.replace("PORT", str(listener.getsockname()[1])))
    if broken:
        (folder / "main.js").unlink()
    policy = policy_for(folder, business, manifest)
    stamp = temporary / "stamp"
    policy.update(authorizationFile=stamp.as_uri())
    stamp.write_text(f"{policy['session'].upper()}/1")
    env = dict(os.environ, TOOLBOX_TESTING="1", TOOLBOX_WINDOW_STATE_DIRECTORY=str(business / "window-state"))
    process = subprocess.Popen([str(executable), "-ApplePersistenceIgnoreState", "YES"], env=env, bufsize=0,
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    try:
        def receive():
            assert select.select([process.stdout], [], [], 15)[0], "container timed out"
            line = process.stdout.readline()
            assert line, "container exited"
            return json.loads(line)

        def command(action, expected=None, **values):
            identifier = str(uuid.uuid4())
            data = dict(id=identifier, version=1, action=action, values=values)
            process.stdin.write((json.dumps(data) + "\n").encode())
            if expected:
                reply = receive()
                assert reply.get("id") == identifier and reply["action"] == expected, (action, reply)
                return reply["values"]

        def send_policy():
            packet = base64.b64encode(json.dumps(policy).encode()).decode()
            command("web.policy", "web.policy.accepted", version="1", policy=packet)

        def evaluate(script):
            return command("web.evaluate", "evaluated", script=script)["result"]

        ready = receive()
        assert ready["action"] == "ready" and ready["values"]["localWebPolicy"] == "1"
        send_policy()
        command("context", theme="dark", language="en")
        command("settings", "ok", trim="false", confirmBeforeClosing="true", **{"credential.private": "private"})
        if broken:
            reply = command("open", "error", root=str(folder))
            assert reply["code"] == "bridge_unavailable", reply
            return
        command("open", "opened", root=str(folder))
        time.sleep(.6)
        state = command("inspect", "metrics")
        assert state["pageReady"] == state["initialized"] == "true", state
        values = json.loads(evaluate("JSON.stringify(window.statusResult || {})"))
        assert values.get("title") == "loaded" and values.get("opens") == 1, values
        assert evaluate("getComputedStyle(document.querySelector('h1')).fontSize") == "27px"
        assert values["storage"] == "draft" and values["noGesture"] == "permission_denied", values
        assert values["network"] == values["archive"] == "unsupported_capability" and values["restricted"], values
        assert values["fetch"] == "refused" and sorted(values["caps"]) == sorted(permissions), values
        assert "credential.private" not in values["settings"]
        if schema == 3:
            assert values["settings"] == {"trim": False}, values
        command("settings", "ok", trim="true", confirmBeforeClosing="true")
        command("open", "opened", root=str(folder))
        if schema == 3:
            assert evaluate("JSON.stringify(window.statusResult.updated)") == '{"trim":true}'
        assert evaluate("window.statusResult.opens") == "2"
        command("web.edit", "edited")
        assert command("prepareClose", "close.prepared", decision="cancel") == {"allowed": "false"}
        stamp.write_text(f"{policy['session'].upper()}/2")
        evaluate("toolbox.storage.writeText('drafts/demo.txt', 'new').catch(e => window.stale = e.code); null")
        time.sleep(.1)
        assert evaluate("window.stale") == "permission_revoked"
        policy.update(revision=2, granted=[])
        send_policy()
        evaluate("toolbox.storage.readText('drafts/demo.txt').catch(e => window.denied = e.code); null")
        time.sleep(.2)
        assert evaluate("window.denied") == "permission_denied"
        assert evaluate("JSON.stringify(window.statusResult.changed)") == "[]"
        assert (business / "drafts/demo.txt").read_text() == "draft"
        assert not select.select([listener], [], [], .2)[0], "unexpected loopback connection"
        command("stop", "ok")
        assert process.wait(timeout=5) == 0
    finally:
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--container", type=Path, help="WebContainer executable; defaults to the one in ZBOX_TEST_APP")
    args = parser.parse_args()
    executable = args.container or bundle_executable(APP / "Contents/Resources/Components/WebContainer.app")
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        for version in (1, 2, 3):
            with tempfile.TemporaryDirectory(prefix="zbox-offline-test-") as temp:
                verify(executable, version, listener, Path(temp).resolve())
                print(f"Web v{version}: local modules, settings, storage, denied requests, revocation and reuse passed")
        with tempfile.TemporaryDirectory(prefix="zbox-offline-broken-") as temp:
            verify(executable, 3, listener, Path(temp).resolve(), broken=True)
            print("Missing entry script was rejected")
    print("No loopback connection from fetch, script, image or preconnect")


if __name__ == "__main__":
    main()
