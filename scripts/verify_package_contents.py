#!/usr/bin/env python3
"""Compare ZIP/DMG payloads to a signed app without launching or installing it."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import stat
import subprocess
import tempfile


def run(*args):
    return subprocess.run(args, check=True, capture_output=True).stdout


def snapshot(app):
    result = {}
    for path in [app, *sorted(app.rglob("*"))]:
        mode = path.lstat().st_mode
        if path.is_symlink():
            content = str(path.readlink())
        elif path.is_file():
            content = hashlib.sha256(path.read_bytes()).hexdigest()
        elif path.is_dir():
            content = None
        else:
            raise ValueError(f"Unsupported file type: {path}")
        result[str(path.relative_to(app))] = (stat.S_IFMT(mode), stat.S_IMODE(mode), content)
    return result


def verify(app, expected):
    actual = snapshot(app)
    differences = [key for key in sorted(expected.keys() | actual.keys())
                   if expected.get(key) != actual.get(key)]
    if differences:
        raise ValueError(f"Package payload differs: {differences}")
    run("codesign", "--verify", "--deep", "--strict", str(app))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--zip", required=True, type=Path)
    parser.add_argument("--dmg", required=True, type=Path)
    args = parser.parse_args()
    expected = snapshot(args.app)
    verify(args.app, expected)
    with tempfile.TemporaryDirectory(prefix="zbox-package-verify-") as temporary:
        root = Path(temporary)
        run("ditto", "-x", "-k", str(args.zip), str(root / "zip"))
        verify(root / "zip" / args.app.name, expected)
        run("hdiutil", "verify", str(args.dmg))
        mount = root / "dmg"
        run("hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", str(mount), str(args.dmg))
        try:
            verify(mount / args.app.name, expected)
            if (mount / "Applications").readlink() != Path("/Applications"):
                raise ValueError("DMG Applications shortcut is invalid")
        finally:
            run("hdiutil", "detach", str(mount))
    verify(args.app, expected)
    manifests = args.app.glob("Contents/Resources/Bundled/*/manifest.json")
    plugins = [json.loads(path.read_text()) for path in manifests]
    print(json.dumps({
        "hostVersion": plistlib.loads((args.app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"],
        "pluginVersions": {value["id"]: value["version"] for value in plugins},
        "verifiedEntries": len(expected),
        "checks": ["identical paths, file SHA-256, types and POSIX permissions",
                   "source, ZIP and DMG codesign --verify --deep --strict",
                   "DMG checksum and Applications shortcut", "source app unchanged"],
        "archives": {str(path): {"bytes": path.stat().st_size,
                                "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
                     for path in [args.zip, args.dmg]},
    }, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
