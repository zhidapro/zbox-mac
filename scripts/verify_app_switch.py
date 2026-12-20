#!/usr/bin/env python3
"""Exercise one real hotkey per switch in a graphical session with Accessibility access."""
import json
import plistlib
import select
import subprocess
import tempfile
import time
from pathlib import Path

from verify import Client, ROOT


def verify_switch(root):
    switch, source = "official.switch", "dev.native"
    bundle = "com.zbox.tests.app-switch-probe"
    key = f"{switch}:{bundle}"
    app = root / "SwitchProbe.app"
    executable = app / "Contents/MacOS/SwitchProbe"
    executable.parent.mkdir(parents=True)
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(
        CFBundleIdentifier=bundle, CFBundleExecutable=executable.name, CFBundlePackageType="APPL",
        CFBundleName=executable.name, CFBundleVersion="1")))
    subprocess.run(["swiftc", ROOT / "Tests/IntegrationSupport/AppSwitchProbe.swift", "-o", executable], check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", app], check=True)
    (root / "preferences.json").write_text(json.dumps(dict(
        background=True, menuBar=False, theme="system", language="en", order=[switch, source],
        shortcuts={}, appPaths={key: str(app)})))

    client = Client(root, root / "host.log")

    def command(action, **values):
        response = client.command(action, values)
        assert response["action"] != "error", (action, response)
        return response["values"]

    def wait(read, condition):
        deadline = time.monotonic() + 2
        while True:
            state = read()
            if condition(state):
                return state
            assert time.monotonic() < deadline, (case, state)
            time.sleep(0.03)

    def focus_source():
        command("invoke", plugin=source, command="window.focus")
        wait(lambda: command("inspect")["frontmostBundle"], lambda name: name == "com.zbox.tests.native-probe")
        wait(target, lambda s: not s["active"])

    def target(operation="state"):
        process.stdin.write(operation + "\n")
        process.stdin.flush()
        assert select.select([process.stdout], [], [], 5)[0], "Switch probe did not respond"
        return json.loads(process.stdout.readline())

    try:
        for plugin in [switch, source]:
            command("install", plugin=plugin)
        command("invoke", plugin=source, command="open")
        frame = command("invoke", plugin=source, command="window.info")
        # Place the target fully behind the source. ⌃⌥⌘F20 is sent only while the source has focus.
        args = [executable, str(float(frame["x"]) + 80), str(float(frame["y"]) + 80)]
        command("shortcut.bind", key=key, code="90", flags="1835008")
        assert command("shortcut.inspect", key=key)["registered"] == "true"
        with subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as process:
            screens = target()["screens"]
            ax = command("invoke", plugin=switch, command="utility.test", operation="ax.inspect", pid=str(process.pid))
            assert ax["trusted"] == "true", "App switch needs Accessibility access for this test"
            # "restore" leaves the key window on the other screen. Cover only its sibling here.
            dual = ["dual", "dual-retry"] if screens > 1 else []
            if not dual:
                print("dual and dual-retry skipped (need two displays)")
            for case in ["covered", "hidden", "empty", "restore", *dual, "cancel", "supersede"]:
                if case == "dual":
                    target("pair")
                    wait(target, lambda s: s["active"] and s["key"] and s["separateScreens"] and s["siblingVisible"])
                # End the previous activation before preparing a new minimized window.
                focus_source()
                if case == "restore" and target()["screens"] > 1:
                    original = target()["frame"]
                    assert target("other")["frame"] != original
                if case == "hidden":
                    target("hide")
                    wait(target, lambda s: s["hidden"])
                minimize = case in ["empty", "restore", "cancel", "supersede"]
                if minimize and not target()["minimized"]:
                    target("minimize")
                    wait(target, lambda s: s["minimized"] and not s["visible"])
                focus_source()
                if case in dual:
                    wait(target, lambda s: s["visible"] and not s["siblingVisible"])
                before = target("cancel" if case == "supersede" else case)
                assert before["minimized"] == minimize, (case, before)
                command("shortcut.key", code="90")
                if case in ["cancel", "supersede"]:
                    wait(target, lambda s: s["active"])
                    if case == "cancel":
                        focus_source()
                    else:
                        path = root / "plugins" / source / "current/NativeProbe.app"
                        command("invoke", plugin=switch, command="activate", path=str(path))
                    time.sleep(1.2)
                    after = target()
                    assert not after["active"] and after["minimized"], after
                    assert command("inspect")["frontmostBundle"] == "com.zbox.tests.native-probe"
                else:
                    # Ignore any transient key/visible state while the window is still transitioning.
                    after = wait(target, lambda s: not s["busy"] and s["active"] and s["key"]
                                 and s["visible"] and not s["minimized"] and (case not in dual or s["siblingVisible"]))
                    assert command("inspect")["frontmostBundle"] == bundle
                if case in dual:
                    assert after["separateScreens"] and after["siblingFrame"] == before["siblingFrame"], (case, before, after)
                    if case == "dual-retry":
                        target("single")
                assert after["frame"] == before["frame"], (case, before, after)
                assert after["reopens"] == 0, (case, after)
                print(f"{case} passed on {after['screens']} display(s)")
    finally:
        client.close()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="zbox-switch-") as temporary:
        verify_switch(Path(temporary))
