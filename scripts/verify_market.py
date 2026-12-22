#!/usr/bin/env python3
"""Verify staged market objects. Optional anonymous GET checks never change COS."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import struct
import subprocess
import tempfile
import time
import urllib.request
import zipfile

import market
from package_plugin import icon_pairs


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def verify_remote(path, relative, *, origin=market.COS):
    """Compare public response bytes with the signed release candidate."""
    url = f"{origin}/{relative}"
    request = urllib.request.Request(url, headers={"Cache-Control": "no-cache"})
    with urllib.request.build_opener(NoRedirect).open(request, timeout=60) as response:
        if response.status != 200 or response.url != url:
            raise ValueError(f"Unexpected COS response for {url}")
        if response.read(path.stat().st_size + 1) != path.read_bytes():
            raise ValueError(f"Unexpected COS content for {url}")
        if str(relative) == "macos/catalog.json":
            policy = response.headers.get("Cache-Control", "").replace(" ", "").split(",")
            if "max-age=60" not in policy:
                raise ValueError(f"Expected Cache-Control max-age=60 for {url}")


def publisher(app):
    details = subprocess.check_output(["codesign", "--display", "--verbose=4", str(app)],
                                      text=True, stderr=subprocess.STDOUT).splitlines()
    if "Signature=adhoc" in details:
        return "adhoc"
    team = next((line.split("=", 1)[1] for line in details if line.startswith("TeamIdentifier=")), "")
    if not re.fullmatch("[0-9A-Z]{10}", team) or not any(s.startswith("Authority=Developer ID Application:") for s in details):
        raise ValueError(f"Expected a Developer ID Application signature on {app}")
    return team


def verify_native(archive, manifest, *, distribution):
    with tempfile.TemporaryDirectory(prefix="zbox-check-") as temporary:
        subprocess.run(["ditto", "-x", "-k", str(archive), temporary], check=True)
        entry = Path(temporary) / manifest["entry"]
        app = entry.parents[2]
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        if (app.parent != Path(temporary) or info["CFBundleShortVersionString"] != manifest["version"]
                or info["CFBundleExecutable"] != entry.name
                or info["CFBundleIdentifier"] != "com.zhida.prototype." + manifest["id"].removeprefix("official.")):
            raise ValueError(f"App bundle does not match {archive}")
        subprocess.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", str(app)], check=True)
        if set(subprocess.check_output(["lipo", "-archs", str(entry)], text=True).split()) != {"arm64", "x86_64"}:
            raise ValueError(f"Expected a Universal binary in {archive}")
        if distribution:
            subprocess.run(["spctl", "--assess", "--type", "execute", str(app)], check=True)
        return publisher(app)


def verify_icons(package, manifest, tools):
    slug = manifest["id"].removeprefix("official.")
    icon_name = {"screenshot": "capture", "pin": "pin-display", "capture-pin": "pin"}.get(slug, slug)
    for pair in icon_pairs(manifest):
        for field, suffix in (("icon", ""), ("hoverIcon", "-hover")):
            path = pair.get(field)
            if not isinstance(path, str) or path not in package.namelist():
                raise ValueError(f"Missing package icon {package.filename} {path}")
            png = package.read(path)
            if len(png) < 24 or png[:8] != b"\x89PNG\r\n\x1a\n" or struct.unpack(">II", png[16:24]) != (120, 120):
                raise ValueError(f"Invalid package icon {package.filename} {path}")
            if tools is not None and pair is manifest and png != (tools / (icon_name + suffix + "-120.png")).read_bytes():
                raise ValueError(f"Package/host icon mismatch {package.filename} {path}")


def host_market(host):
    """Return the signed host's market channel and expected native publisher."""
    if not host:
        return "production", None
    info = plistlib.loads((host / "Contents/Info.plist").read_bytes())
    team = publisher(host)
    flags = {"local": "ZBoxLocalMarket", "beta": "ZBoxBetaMarket", "cos": "ZBoxCOSMarket"}
    channels = [channel for channel, key in flags.items() if info.get(key) is True]
    if team == "adhoc":
        if len(channels) != 1:
            raise ValueError("Ad-hoc hosts must use exactly one of the local, beta and COS channels")
        return channels[0], team
    if channels:
        raise ValueError("Developer ID hosts cannot select an ad-hoc market channel")
    return "production", team


def beta_host(host):
    return host_market(host)[0] == "beta"


def verify_market(apps, public_key, *, remote=None, tools=None, host=None):
    channel, team = host_market(host)
    origin = market.BETA_COS if channel == "beta" else market.COS
    # Only an explicit online ad-hoc host can authorize remote checks without Gatekeeper.
    distribution = bool(remote) and channel not in ("beta", "cos")
    catalog = apps / "macos/catalog.json"
    payload = market.verified_catalog(catalog.read_bytes(), public_key)
    if not payload["publishedAt"] <= time.time() < payload["expiresAt"]:
        raise ValueError("Catalog is outside its validity period")
    if tools is not None:
        subprocess.run(["swift", str(Path(__file__).with_name("verify_market_icons.swift")),
                        str(market.ROOT / "assets/visual-identity/tools"), str(tools)], check=True)
    versions = {}
    for entry in payload["releases"]:
        m = entry["manifest"]
        if m["id"] in versions:
            raise ValueError(f"Duplicate release in build catalog {m['id']}")
        versions[m["id"]] = m["version"]
        relative = market.package_path(m)
        archive = apps / relative
        market.verify_package(archive, entry, origin=origin)
        with zipfile.ZipFile(archive) as package:
            if any(item.endswith((".test.cjs", ".test.js", ".map", ".d.ts")) for item in package.namelist()):
                raise ValueError(f"Debug file found in {archive}")
            verify_icons(package, m, tools)
        if m["runtime"] == "native":
            signer = verify_native(archive, m, distribution=distribution)
            if (distribution and signer == "adhoc") or (team and signer != team):
                raise ValueError(f"Unexpected native publisher for {m['id']}")
            team = signer
        screenshot = market.screenshot_path(m)
        if entry["screenshots"] != [f"{origin}/{screenshot}"] or not (apps / screenshot).is_file():
            raise ValueError(f"Screenshot missing for {m['id']}")
        if remote:
            verify_remote(archive, relative, origin=origin)
            verify_remote(apps / screenshot, screenshot, origin=origin)
    if set(versions) != {"official." + slug for slug in market.LISTINGS}:
        raise ValueError("Missing or unrecognized catalog entry")
    if remote == "all":
        # Byte equality to the already verified envelope also checks its signature and revision.
        verify_remote(catalog, "macos/catalog.json", origin=origin)
    return {"serial": payload["serial"], "pluginVersions": versions,
            "packageBytes": sum(r["bytes"] for r in payload["releases"])}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apps", type=Path, required=True)
    trust = parser.add_mutually_exclusive_group(required=True)
    trust.add_argument("--public-key", type=Path)
    trust.add_argument("--host", type=Path, help="Verify against this signed host's public key and publisher")
    parser.add_argument("--remote", choices=["packages", "all"], help="Anonymous GETs, after uploading the packages or catalog")
    args = parser.parse_args()
    key = args.public_key
    if args.host:
        subprocess.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", str(args.host)], check=True)
        key = args.host / "Contents/Resources/Market/public.key"
    print(json.dumps(verify_market(args.apps, key, remote=args.remote, host=args.host), indent=2))


if __name__ == "__main__":
    main()
