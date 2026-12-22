#!/usr/bin/env python3
"""Check the production COS market and stage missing objects for the signed-in uploader."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

sys.path.insert(0, str(Path(__file__).resolve().parents[4] / "scripts"))
import build
import market
import verify_market


def live_catalog():
    url = f"{market.COS}/macos/catalog.json"
    request = urllib.request.Request(url, headers={"Cache-Control": "no-cache"})
    with urllib.request.build_opener(verify_market.NoRedirect).open(request, timeout=30) as response:
        if response.status != 200 or response.url != url:
            raise ValueError("COS 目录响应异常")
        return response.read(market.MAX_CATALOG_BYTES + 1), response.headers.get("ETag")


def snapshot(path, key, previous=None):
    data, _ = live_catalog()
    payload = market.verified_catalog(data, key)
    if payload["publishedAt"] > time.time():
        raise ValueError("线上目录尚未生效，请检查系统时间与发布记录")
    delivered_serial = None
    if previous:
        delivered = previous.read_bytes()
        delivered_serial = market.verified_catalog(delivered, key)["serial"]
        if delivered_serial == payload["serial"] and delivered != data:
            raise ValueError("上次交付与线上目录同序号但内容不同")
        with path.with_name("delivered.json").open("xb") as output:
            output.write(delivered)
    with path.open("xb") as output:
        output.write(data)
    return {"serial": payload["serial"], "deliveredSerial": delivered_serial,
            "expired": payload["expiresAt"] <= time.time(),
            "versions": {r["manifest"]["id"]: r["manifest"]["version"] for r in payload["releases"]}}


def check_revision(old, new, identical):
    if not identical and new["serial"] <= old["serial"]:
        raise ValueError("目录序号回退或同序号内容冲突")
    releases = {r["manifest"]["id"]: r for r in new["releases"]}
    for entry in old["releases"]:
        manifest = entry["manifest"]
        previous = market.package_path(manifest)
        current = releases.get(manifest["id"])
        if not current:
            raise ValueError(f"禁止自动撤下 {previous}")
        version = current["manifest"]["version"]
        if tuple(map(int, version.split("."))) < tuple(map(int, manifest["version"].split("."))):
            raise ValueError(f"禁止自动降级 {previous}")
        if version == manifest["version"] and current["sha256"] != entry["sha256"]:
            raise ValueError(f"已发布的同版本包摘要冲突 {previous}")


def stage_missing(apps, releases, work):
    paths = [path(r["manifest"]) for r in releases for path in (market.package_path, market.screenshot_path)]

    def missing(relative):
        try:
            verify_market.verify_remote(apps / relative, relative)
        except urllib.error.HTTPError as error:
            if error.code != 404 or error.filename != f"{market.COS}/{relative}":
                raise
            if error.fp is not None:
                error.close()
            return True
        return False

    with ThreadPoolExecutor(max_workers=4) as pool:
        pending = [path for path, absent in zip(paths, pool.map(missing, paths)) if absent]
    if not pending:
        return {}
    # Only materialize the allowlisted files after every public GET has succeeded or returned 404.
    folder = Path(tempfile.mkdtemp(prefix="objects-", dir=work)) / "apps"
    for relative in pending:
        if (apps / relative).resolve() != apps.resolve() / relative:
            raise ValueError(f"拒绝暂存符号链接 {relative}")
        target = folder / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(apps / relative, target)
    return {"folder": str(folder.resolve()), "objects": [f"apps/{p}" for p in pending]}


def check_screenshot_cache(old, new, work):
    # verify_market checks screenshot bytes, but legacy images can lack a cache policy.
    previous = {market.screenshot_path(r["manifest"]) for r in old["releases"]}
    for entry in new["releases"]:
        path = market.screenshot_path(entry["manifest"])
        if path in previous and not any(work.glob(f"objects-*/apps/{path}")):
            continue
        url = f"{market.COS}/{path}"
        request = urllib.request.Request(url, headers={"Cache-Control": "no-cache"})
        with urllib.request.build_opener(verify_market.NoRedirect).open(request, timeout=30) as response:
            policy = response.headers.get("Cache-Control", "").replace(" ", "").split(",")
            if response.url != url or response.status != 200 or "max-age=2592000" not in policy:
                raise ValueError(f"新增截图缓存策略异常 {path}")


def check(baseline, apps, host, ready, market_only=False):
    subprocess.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", str(host)], check=True)
    if verify_market.host_market(host)[0] not in ("cos", "production"):
        raise ValueError("仅适用于正式 COS 市场，禁止使用本地或 Beta 宿主")
    key = host / "Contents/Resources/Market/public.key"
    before = baseline.read_bytes()
    old = market.verified_catalog(before, key)
    catalog = apps / "macos/catalog.json"
    target = catalog.read_bytes()
    new = market.verified_catalog(target, key)
    check_revision(old, new, before == target)
    previous = baseline.with_name("delivered.json")
    if previous.exists():
        delivered = previous.read_bytes()
        if delivered != before:
            check_revision(market.verified_catalog(delivered, key), new, delivered == target)
    embedded = (key.parent / "catalog.json").read_bytes()
    if embedded != target:
        if not market_only:
            raise ValueError("新宿主内置目录与候选目录不一致")
        check_revision(market.verified_catalog(embedded, key), new, False)
    # 'ready' runs the same full remote verification as verify_market.py --remote packages.
    result = verify_market.verify_market(apps, key, host=host, remote="packages" if ready else None)
    if result["pluginVersions"] != build.PLUGIN_VERSIONS:
        raise ValueError("候选目录与 PLUGIN_VERSIONS 不一致")
    pending = {} if ready else stage_missing(apps, new["releases"], baseline.parent)
    if ready:
        check_screenshot_cache(old, new, baseline.parent)
    live, etag = live_catalog()
    if live not in (before, target) or catalog.read_bytes() != target:
        raise ValueError("校验期间目录发生变更，请重新取得线上基线并核对候选版本")
    if pending:
        action = "upload_objects"
    elif live == target:
        action = "verify_all"
    else:
        action = "upload_catalog" if ready else "check_packages"
    return {"baselineSerial": old["serial"], "candidateSerial": new["serial"], "action": action,
            "liveETag": etag, "catalogSHA256": hashlib.sha256(target).hexdigest(), **pending}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("step", choices=["snapshot", "plan", "ready"])
    parser.add_argument("--work", type=Path, required=True, help="Private working directory for this release")
    parser.add_argument("--public-key", type=Path, help="Independent trusted public key for snapshot")
    parser.add_argument("--previous", type=Path, help="Signed catalog from the last delivered release for snapshot")
    parser.add_argument("--host", type=Path, help="Signed production-market host for plan and ready")
    parser.add_argument("--market-only", action="store_true", help="Check an independent market update against an older host")
    parser.add_argument("--apps", type=Path, default=Path("dist/apps"))
    args = parser.parse_args()
    baseline = args.work / "baseline.json"
    if args.step == "snapshot":
        if not args.public_key:
            parser.error("snapshot requires --public-key")
        result = snapshot(baseline, args.public_key, args.previous)
    else:
        if not args.host:
            parser.error("plan and ready require --host")
        result = check(baseline, args.apps, args.host, args.step == "ready", args.market_only)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
