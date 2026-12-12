#!/usr/bin/env python3
"""Check layout outcomes against an actual fixed-size window in a disposable host."""
import tempfile
from pathlib import Path

from verify import Client


def verify_layout(client):
    def expect(operation, expected, **values):
        response = client.command(operation, values)
        assert response["action"] == expected, (values, response)
        return response["values"]

    probe = "dev.native"
    layout = "official.layout"
    for plugin in [probe, layout]:
        expect("install", "ok", plugin=plugin)
    expect("invoke", "opened", plugin=probe, command="open")
    pid = expect("plugin.inspect", "metrics", plugin=probe)["pid"]
    expect("invoke", "ok", plugin=probe, command="window.other", resizable="false")

    def arrange(action, expected):
        return expect("invoke", expected, plugin=layout, command="layout", action=action, targetPID=pid)

    def window_info():
        return expect("invoke", "window", plugin=probe, command="window.info", other="true")

    def frame(info):
        return tuple(float(info[key]) for key in ("x", "y", "width", "height"))

    before = window_info()
    original = frame(before)
    arrange("center", "arranged")
    x, y, width, height = frame(window_info())
    assert (width, height) == original[2:]
    assert abs(x - float(before["workX"]) - (float(before["workWidth"]) - width) / 2) < 2
    assert abs(y - float(before["workY"]) - (float(before["workHeight"]) - height) / 2) < 2
    arrange("restore", "arranged")
    assert frame(window_info()) == original
    assert "status" not in arrange("left", "ok")
    assert frame(window_info())[2:] == original[2:]
    expect("invoke", "ok", plugin=probe, command="window.focus")
    arrange("left", "arranged")
    arrange("restore", "arranged")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="zbox-layout-") as temporary:
        root = Path(temporary)
        client = Client(root, root / "host.log")
        try:
            verify_layout(client)
        finally:
            client.close()
    print("Fixed-size window centered, restored, and silently skipped an unsupported resize.")
