#!/usr/bin/env python3
"""Withdraw selected releases by reissuing a catalog with verified older objects."""
import argparse
import json
from pathlib import Path

import market


def reissue(build, base, fallback, replace, private_key, serial):
    build.mkdir(parents=True, exist_ok=True)
    if any(build.iterdir()):
        raise ValueError("Choose an empty --build-dir")
    public_key = build / "public.key"
    public_key.write_bytes(market.sign_command("public", private_key))
    current = market.verified_catalog(base.read_bytes(), public_key)
    older = market.verified_catalog(fallback.read_bytes(), public_key)
    if not older["serial"] < current["serial"] < serial < 2**63:
        raise ValueError("目录序号需满足旧目录 < 当前目录 < 新序号")
    expected = {record["manifest"]["id"] for record in current["releases"]}
    previous = {record["manifest"]["id"]: record for record in older["releases"]}
    if not replace or not replace <= expected.intersection(previous):
        raise ValueError("请指定两个目录中均存在的轻应用 ID")
    releases = []
    for record in current["releases"]:
        manifest = record["manifest"]
        source = base
        if manifest["id"] in replace:
            source = fallback
            record = previous[manifest["id"]]
            old_version = record["manifest"]["version"]
            if tuple(map(int, old_version.split("."))) >= tuple(map(int, manifest["version"].split("."))):
                raise ValueError(f"回退版本必须低于待撤回版本 {manifest['id']}")
        market.copy_release(source.parent.parent, record, build / "apps")
        releases.append(record)
    return market.write_catalog(build, private_key, serial, releases)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base-catalog", type=Path, required=True)
    parser.add_argument("--fallback-catalog", type=Path, required=True)
    parser.add_argument("--replace", action="append", required=True, help="Repeat for multiple official IDs")
    parser.add_argument("--catalog-key", type=Path, required=True)
    parser.add_argument("--catalog-serial", type=int, required=True)
    parser.add_argument("--build-dir", type=Path, required=True)
    args = parser.parse_args()
    payload = reissue(args.build_dir, args.base_catalog, args.fallback_catalog, set(args.replace),
                      args.catalog_key, args.catalog_serial)
    print(json.dumps({"serial": payload["serial"], "market": str(args.build_dir / "apps"),
                      "restored": args.replace}, indent=2))
