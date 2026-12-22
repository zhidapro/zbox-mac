#!/usr/bin/env python3
"""Check same-version Web container repair with a disposable macOS test profile."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import time

import verify

PLUGIN = "official.translator"
FIXTURE_MARKER = "zbox-test-stale-container.txt"


def digest(app):
    return hashlib.sha256(verify.bundle_executable(app).read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__, epilog="Set ZBOX_TEST_APP for a non-default build.")
    parser.add_argument("--stale-container", type=Path, help="Optional compatible, signed older WebContainer.app")
    args = parser.parse_args()
    resources = verify.APP / "Contents/Resources"
    source = resources / "Components/WebContainer.app"
    host_info = plistlib.loads((verify.APP / "Contents/Info.plist").read_bytes())
    version = host_info["CFBundleShortVersionString"]
    new_hash = digest(source)
    checks = []

    with tempfile.TemporaryDirectory(prefix="zbox-container-upgrade-") as directory:
        temporary = Path(directory)
        root = temporary / "data"
        components = root / "components"
        components.mkdir(parents=True)
        installed = components / "WebContainer.app"
        shutil.copytree(args.stale_container or source, installed, symlinks=True)
        fixture_marker = installed / "Contents/Resources" / FIXTURE_MARKER
        if args.stale_container is None:
            fixture_marker.parent.mkdir(exist_ok=True)
            fixture_marker.write_text("Synthetic stale resource\n")
            subprocess.run(["codesign", "--force", "--sign", "-", str(installed)], check=True, capture_output=True)
        elif digest(installed) == new_hash:
            parser.error("--stale-container must have a different executable from the bundled container")
        subprocess.run(["codesign", "--verify", "--strict", str(installed)], check=True, capture_output=True)
        stale_inode = installed.stat().st_ino
        marker = components / "host-version"
        marker.write_text(version)

        relative = f"plugins/{PLUGIN}/current"
        package = root / relative
        shutil.copytree(verify.APP.parent / "Development/Bundled" / PLUGIN, package)
        manifest = json.loads((package / "manifest.json").read_text())
        assert manifest["preparesClose"] is False
        registry_file = root / "registry.json"
        registry_file.write_text(json.dumps({
            PLUGIN: {"installed": True, "enabled": True, "packagePath": relative, "version": manifest["version"]}
        }))
        business = root / "business" / PLUGIN
        business.mkdir(parents=True)
        settings = business / "settings.json"
        settings.write_text(json.dumps({"confirmBeforeClosing": "true", "readClipboardOnOpen": "false", "channels": ""}))
        settings_before = settings.read_bytes()

        inode = stale_inode
        for restart in range(2):
            client = verify.Client(root, temporary / f"host-{restart}.log")

            def command(action, values, expected):
                reply = client.command(action, values)
                assert reply["action"] == expected, reply
                return reply["values"]

            def invoke(action, expected, **values):
                return command("invoke", dict(plugin=PLUGIN, command=action, **values), expected)

            try:
                for dirty in (False, True):
                    command("actions.invoke", {"plugin": PLUGIN, "action": "open"}, "action.completed")
                    assert digest(installed) == new_hash and not fixture_marker.exists()
                    if dirty:
                        invoke("web.evaluate", "evaluated", script=(
                            "document.querySelector('textarea').value = 'Synthetic test draft';"
                            "window.toolbox.lifecycle.setDirty(true); null"
                        ))
                        deadline = time.monotonic() + 5
                        while command("plugin.inspect", {"plugin": PLUGIN}, "metrics").get("dirty") != "true":
                            assert time.monotonic() < deadline, "Draft was not marked dirty"
                            time.sleep(0.05)
                    assert invoke("prepareClose", "close.prepared", decision="cancel")["allowed"] == "true"
                    invoke("web.window", "window", close="true")
                    client.wait_absent(PLUGIN)
                installed_inode = installed.stat().st_ino
                if restart == 0:
                    assert installed_inode != inode, "The stale container was not replaced"
                else:
                    assert installed_inode == inode, "The repaired container was replaced again"
                inode = installed_inode
                assert settings.read_bytes() == settings_before
                registry = json.loads(registry_file.read_text())
                assert registry[PLUGIN]["installed"] and registry[PLUGIN]["enabled"]
                assert registry[PLUGIN]["version"] == manifest["version"]
                assert marker.read_text() == version
            finally:
                client.close()
            assert client.process.returncode == 0
            checks.append(f"Launch {restart + 1}: correct container, clean and dirty windows close, settings retained")

    print(json.dumps({"status": "passed", "hostVersion": version, "checks": checks}, indent=2))


if __name__ == "__main__":
    main()
