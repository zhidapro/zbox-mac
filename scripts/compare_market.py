#!/usr/bin/env python3
"""Compare a prior all-in-one release with a zero-preinstall build. Sizes in bytes."""
import argparse
from collections import defaultdict
import io
import json
from pathlib import Path
import tempfile
import zipfile

from market import verified_catalog, package_path, verify_package


def size_delta(before, after):
    return {"before": before, "after": after, "saved": before - after}


def files(archive):
    for item in archive.infolist():
        parts = item.filename.split("/")
        if not item.is_dir() and not any(p.startswith("._") or p in ("__MACOSX", ".DS_Store") for p in parts):
            yield item


def old_packages(archive):
    # Repack old payloads in memory with the same relative paths and deflate level
    # as .zbox. Avoid counting host path prefixes, Finder metadata, and directories.
    grouped = defaultdict(list)
    prefix = "zBox.app/Contents/Resources/Bundled/"
    for info in files(archive):
        if info.filename.startswith(prefix + "official."):
            app, relative = info.filename.removeprefix(prefix).split("/", 1)
            grouped[app].append((relative, info))
    for app, entries in grouped.items():
        raw = io.BytesIO()
        with zipfile.ZipFile(raw, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as output:
            for relative, info in entries:
                output.writestr(relative, archive.read(info))
        yield app, (len(raw.getbuffer()), sum(info.file_size for _, info in entries))


def expanded(archive):
    return sum(info.file_size for info in files(archive))


def report(before, after):
    baseline, current = [json.loads((folder / "build-metadata.json").read_text()) for folder in (before, after)]
    for key in ("version", "target", "architectures", "signature", "archiveCompression"):
        if baseline[key] != current[key]:
            raise ValueError(f"Build metadata mismatch for {key}")
    name = f"zbox-{baseline['version']}-macos-universal"
    apps = after / "apps"
    with zipfile.ZipFile(before / (name + ".zip")) as old, zipfile.ZipFile(after / (name + ".zip")) as new:
        prior = dict(old_packages(old))
        prefix = "zBox.app/Contents/Resources/Bundled/"
        system_icons = {info.filename.removeprefix(prefix).split("/", 1)[0]: old.read(info)
                        for info in files(old) if info.filename.startswith(prefix) and info.filename.endswith("/AppIcon.icns")}
        host_icon = "zBox.app/Contents/Resources/AppIcon.icns"
        matching_host_icon = old.read(host_icon) == new.read(host_icon)
        unpacked = size_delta(expanded(old), expanded(new))
        with tempfile.TemporaryDirectory() as directory:
            key = Path(directory) / "public.key"
            key.write_bytes(new.read("zBox.app/Contents/Resources/Market/public.key"))
            payload = verified_catalog((apps / "macos/catalog.json").read_bytes(), key)
    rows = {}
    recommended = 0
    for release in payload["releases"]:
        manifest = release["manifest"]
        plugin_id = manifest["id"]
        path = apps / package_path(manifest)
        verify_package(path, release)
        with zipfile.ZipFile(path) as package:
            old_zip, old_unpacked = prior[plugin_id]
            rows[plugin_id] = {"version": manifest["version"], "download": size_delta(old_zip, path.stat().st_size),
                               "unpacked": size_delta(old_unpacked, expanded(package))}
            if manifest["runtime"] == "native":
                icon = manifest["entry"].split("/", 1)[0] + "/Contents/Resources/AppIcon.icns"
                rows[plugin_id]["sameSystemIcon"] = package.read(icon) == system_icons[plugin_id]
            if release["preselected"]:
                recommended += path.stat().st_size
    if rows.keys() != prior.keys():
        raise ValueError("Baseline and market do not contain the same IDs")
    totals = {field: {key: sum(item[field][key] for item in rows.values()) for key in ("before", "after", "saved")}
              for field in ("download", "unpacked")}
    host = {"unpacked": unpacked, "sameSystemIcon": matching_host_icon}
    for ext in ("zip", "dmg"):
        filename = name + "." + ext
        original, lean = [(folder / filename).stat().st_size for folder in (before, after)]
        host[ext] = {"zero": size_delta(original, lean), "preselected": size_delta(original, lean + recommended),
                     "all": size_delta(original, lean + totals["download"]["after"])}
    return {"version": current["version"], "signature": current["signature"], "units": "bytes", "host": host,
            "packages": rows, "totals": totals,
            "baselineMethod": "Old bundled files repacked with unchanged content, relative names and ZIP deflate level 9."}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--before", type=Path, required=True, help="Directory containing the prior ZIP, DMG and build metadata")
    parser.add_argument("--after", type=Path, required=True, help="New distribution directory including apps")
    args = parser.parse_args()
    print(json.dumps(report(args.before, args.after), ensure_ascii=False, indent=2))
