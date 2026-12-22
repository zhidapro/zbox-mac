#!/usr/bin/env python3
"""Exercise single-file imports and action routing in the packaged host, using disposable data."""
import argparse
import json
from pathlib import Path
import platform
import shutil
import tempfile
import time
import uuid
import zipfile

from package_plugin import package
from verify import APP, Client, ROOT, native_architecture


def main():
    parser = argparse.ArgumentParser(description=__doc__, epilog="Set ZBOX_TEST_APP for a non-default build.")
    parser.parse_args()
    native_fixture = APP.parent / "Development/dev.native"
    if not native_fixture.is_dir():
        parser.error(f"Build a local app with build.py to generate {native_fixture}")
    checks = []
    with tempfile.TemporaryDirectory(prefix="zbox-packages-") as directory:
        temporary = Path(directory)
        data = temporary / "data"
        source = temporary / "echo"
        shutil.copytree(ROOT / "Tests/IntegrationSupport/local-echo", source)
        icons = ROOT / "assets/visual-identity/tools/png"
        shutil.copy2(icons / "json-120.png", source / "icon.png")
        shutil.copy2(icons / "json-hover-120.png", source / "icon-hover.png")
        plugin_id = "example.echo-" + uuid.uuid4().hex[:8]
        manifest = json.loads((source / "manifest.json").read_text())
        manifest.update(id=plugin_id, name="本地回声")
        (source / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False))
        archive = temporary / "本地回声.zbox"
        package(source, archive)
        client = Client(data, temporary / "host.log")

        def expect(action, values=None, result="ok"):
            response = client.command(action, values)
            assert response["action"] == result, (action, response)
            return response["values"]

        def call(action, arguments=None, result="action.completed", agent=True, plugin=plugin_id):
            values = expect("actions.invoke", {"plugin": plugin, "action": action, "agent": str(agent).lower(), "arguments": json.dumps(arguments or {}, ensure_ascii=False)}, result)
            return json.loads(values["json"])

        def registry():
            return json.loads((data / "registry.json").read_text())

        def edit(plugin):
            expect("invoke", {"plugin": plugin, "command": "web.edit"}, "edited")
            deadline = time.monotonic() + 5
            while expect("plugin.inspect", {"plugin": plugin}, "metrics").get("dirty") != "true":
                assert time.monotonic() < deadline, "Draft was not marked dirty"
                time.sleep(0.05)

        def update_source(version):
            manifest["version"] = version
            (source / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False))
            package(source, archive)

        try:
            pid = expect("inspect", result="metrics")["pid"]
            expect("window.open", result="opened")
            expect("navigate", {"page": "discover"})
            expect("package.import", {"path": str(archive)}, "installed")
            expect("navigate", {"page": "home"})
            assert plugin_id in expect("ui.launcher", result="launcher")["ids"].split(",")
            expect("navigate", {"page": "my"})
            expect("ui.click", {"title": "本地回声"})
            expect("navigate", {"page": "home"})
            expect("ui.click", {"title": "本地回声"})
            # The real launcher starts this previously unknown ID without rebuilding/restarting.
            for _ in range(40):
                response = client.command("plugin.inspect", {"plugin": plugin_id})
                if response["action"] == "metrics" and response["values"].get("windows") == "1":
                    break
                time.sleep(0.05)
            else:
                raise AssertionError("Imported plugin did not open")
            assert expect("inspect", result="metrics")["pid"] == pid
            checks.append("Unknown ID imports, appears in Home/My, and launches from its tile without restarting the host")

            actions = json.loads(expect("actions.list", {"plugin": plugin_id}, "actions")["json"])
            assert next(action for action in actions if action["id"] == "echo")["agentCallable"] is True
            text = '中文 / newline\nquote " and backslash \\ </script>'
            result = call("echo", {"text": text})
            assert result["ok"] and result["values"] == {"text": text} and result["pluginID"] == plugin_id
            assert call("open", result="error")["code"] == "invalid_action"
            assert call("echo", result="error")["code"] == "invalid_action"
            assert call("stop", result="error")["code"] == "invalid_action"
            assert call("echo", {"text": "x", "extra": "y"}, result="error")["code"] == "invalid_action"
            checks.append("Declared Web action runs through the shared Agent adapter; strings round-trip and undeclared actions/parameters are rejected")

            update_source("1.0.1")
            expect("package.import", {"path": str(archive)}, "installed")
            client.wait_absent(plugin_id)
            previous = registry()[plugin_id]
            assert previous["version"] == "1.0.1" and previous["enabled"]
            assert call("echo", {"text": "updated while running"})["ok"]

            bad = temporary / "bad.zbox"
            with zipfile.ZipFile(bad, "w") as invalid:
                invalid.writestr("../escaped", "bad")
            expect("package.import", {"path": str(bad)}, "error")
            assert registry()[plugin_id] == previous
            assert call("echo", {"text": "still running"})["values"]["text"] == "still running"
            checks.append("A clean running app can update and relaunch; an invalid package preserves its installed state and live process")

            edit(plugin_id)
            assert expect("invoke", {"plugin": plugin_id, "command": "prepareClose", "decision": "cancel"}, "close.prepared")["allowed"] == "true"
            expect("navigate", {"page": plugin_id})
            expect("ui.click", {"title": "关闭前提醒"})
            expect("disable", {"plugin": plugin_id, "decision": "cancel"}, "cancelled")
            expect("uninstall", {"plugin": plugin_id, "decision": "cancel"}, "cancelled")
            assert registry()[plugin_id]["installed"]
            expect("disable", {"plugin": plugin_id, "decision": "discard"})
            client.wait_absent(plugin_id)
            update_source("1.1.0")
            assert call("echo", {"text": "disabled"}, result="error")["code"] == "unavailable"
            expect("package.import", {"path": str(archive)}, "installed")
            assert registry()[plugin_id]["version"] == "1.1.0" and registry()[plugin_id]["enabled"] is False
            package_path = data / previous["packagePath"]
            assert registry()[plugin_id]["packagePath"] == previous["packagePath"] == f"plugins/{plugin_id}/current"
            assert json.loads((package_path / "manifest.json").read_text())["version"] == "1.1.0"
            checks.append("Unsaved cancellation works for imported IDs; stopped updates retain disabled state and replace the payload at its stable path")

            # Force the atomic registry commit to fail without touching any real user data.
            old_state = registry()[plugin_id]
            update_source("1.2.0")
            registry_path = data / "registry.json"
            backup = data / "registry.backup"
            registry_path.rename(backup)
            registry_path.mkdir()
            expect("package.import", {"path": str(archive)}, "error")
            registry_path.rmdir()
            backup.rename(registry_path)
            assert registry()[plugin_id] == old_state
            assert (data / old_state["packagePath"] / "index.html").exists()
            assert json.loads((package_path / "manifest.json").read_text())["version"] == "1.1.0"
            assert not (data / ".package-transactions" / plugin_id).exists()
            checks.append("Registry write failure removes the candidate payload and retains the previous installation")

            expect("enable", {"plugin": plugin_id})
            assert call("echo", {"text": "updated"})["ok"]
            expect("disable", {"plugin": plugin_id, "decision": "discard"})
            client.wait_absent(plugin_id)
            client.close()
            client = Client(data, temporary / "restarted.log")
            expect("window.open", result="opened")
            expect("navigate", {"page": "home"})
            assert registry()[plugin_id] == old_state
            assert plugin_id not in expect("ui.launcher", result="launcher")["ids"].split(",")
            expect("enable", {"plugin": plugin_id})
            assert plugin_id in expect("ui.launcher", result="launcher")["ids"].split(",")
            assert call("echo", {"text": "restarted"})["values"]["text"] == "restarted"
            checks.append("Registry restores independent version, manifest, list entry and action routing after restart")

            native_source = temporary / "native"
            shutil.copytree(native_fixture, native_source)
            native_id = "example.native-" + uuid.uuid4().hex[:8]
            native = json.loads((native_source / "manifest.json").read_text())
            native.update(id=native_id, name="本地原生示例", version="1.0.0", hostProtocol=1, platforms=["macos-" + native_architecture()])
            native["actions"] = [{"id": "open", "title": "打开", "input": {}, "output": {}, "requiresUI": True, "agentCallable": True}]
            native.update(schemaVersion=2, icon="icon.png", hoverIcon="icon-hover.png")
            for suffix in ["", "-hover"]:
                shutil.copy2(source / ("icon" + suffix + ".png"), native_source / ("icon" + suffix + ".png"))
            (native_source / "manifest.json").write_text(json.dumps(native))
            native_archive = temporary / "native.zbox"
            package(native_source, native_archive)
            legacy = temporary / "旧原生示例.zhplugin"
            shutil.copy2(native_archive, legacy)
            expect("package.import", {"path": str(legacy)}, "installed")
            assert call("open", plugin=native_id)["ok"]
            native_pid = expect("plugin.inspect", {"plugin": native_id}, "metrics")["pid"]
            assert native_pid != expect("inspect", result="metrics")["pid"]
            expect("uninstall", {"plugin": native_id})
            client.wait_absent(native_id)
            checks.append("A Chinese .zbox file and a legacy .zhplugin import use the same validation path")
            checks.append("Native .app package imports with executable permissions and runs via the same adapter in an independent process")

            expect("uninstall", {"plugin": plugin_id, "decision": "discard"})
            client.wait_absent(plugin_id)
            expect("navigate", {"page": "home"})
            assert plugin_id not in expect("ui.launcher", result="launcher")["ids"].split(",")
            assert not (data / old_state["packagePath"]).exists()
            assert not list((data / "sessions/install").iterdir())
            assert not list((data / ".package-transactions").iterdir())
            checks.append("Uninstall removes the imported list entry and payload; all staging directories are reclaimed")
            # Legacy bundled manifests have no new version/action fields and must remain usable.
            expect("install", {"plugin": "official.diff"})
            expect("invoke", {"plugin": "official.diff", "command": "open"}, "opened")
            expect("invoke", {"plugin": "official.diff", "command": "settings", "confirmBeforeClosing": "true"})
            edit("official.diff")
            expect("disable", {"plugin": "official.diff", "decision": "cancel"}, "cancelled")
            expect("disable", {"plugin": "official.diff", "decision": "discard"})
            client.wait_absent("official.diff")
            checks.append("Legacy official Web manifest still installs, opens and preserves unsaved-close cancellation")
        finally:
            client.close()
    report = {"status": "passed", "app": str(APP), "checks": checks, "platform": platform.platform()}
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
