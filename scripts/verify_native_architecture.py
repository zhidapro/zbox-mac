#!/usr/bin/env python3
"""Check real packaged host/native/Web processes without Intel translation."""
import argparse
import datetime
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile

import verify


def inspect_architecture(pid, expected, output):
    subprocess.run(["/usr/bin/sample", str(pid), "1", "1", "-file", str(output)],
                   check=True, capture_output=True)
    code_type = next(line.strip() for line in output.read_text().splitlines() if line.startswith("Code Type:"))
    assert "translated" not in code_type.lower(), (pid, code_type)
    assert ("ARM64" if expected == "arm64" else "X86-64") in code_type, (pid, expected, code_type)
    return {"pid": int(pid), "codeType": code_type}


def main():
    argparse.ArgumentParser(description=__doc__, epilog="Set ZBOX_TEST_APP for a non-default build.").parse_args()
    expected = verify.native_architecture()
    report = {"started": datetime.datetime.now().astimezone().isoformat(),
              "app": str(verify.APP), "hardwareArchitecture": expected,
              "hostVersion": plistlib.loads((verify.APP / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"],
              "processes": {}}
    with tempfile.TemporaryDirectory(prefix="zbox-native-architecture-") as temporary:
        root = Path(temporary)
        client = verify.Client(root, root / "stderr.log")
        try:
            report["processes"]["host"] = inspect_architecture(client.process.pid, expected, root / "host.sample")
            for plugin in ["official.reply", "official.json"]:
                assert client.command("install", {"plugin": plugin})["action"] == "ok"
                assert client.command("invoke", {"plugin": plugin, "command": "open"})["action"] == "opened"
                pid = client.command("plugin.inspect", {"plugin": plugin})["values"]["pid"]
                report["processes"][plugin] = inspect_architecture(pid, expected, root / (plugin + ".sample"))
                assert client.command("invoke", {"plugin": plugin, "command": "open"})["action"] == "opened"
                assert client.command("plugin.inspect", {"plugin": plugin})["values"]["pid"] == pid
                assert client.command("uninstall", {"plugin": plugin, "decision": "discard"})["action"] == "ok"
                client.wait_absent(plugin)
        finally:
            client.close()
        assert client.process.returncode == 0
    report.update(status="passed", ended=datetime.datetime.now().astimezone().isoformat())
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
