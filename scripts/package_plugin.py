#!/usr/bin/env python3
"""Build a .zbox (standard ZIP) from a light app directory."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import stat
import subprocess
import tempfile
import unicodedata
import zipfile
from urllib.parse import urlsplit


def validate_web(manifest, *, official=False):
    if manifest.get("runtime") != "web":
        if manifest.get("web") is not None:
            raise ValueError("native 不支持 web 配置")
        return
    capabilities = set(manifest.get("capabilities", []))
    allowed = {"clipboard.writeText", "clipboard.readText", "network.fetch", "network.request", "settings.read", "settings.open", "storage.readText", "storage.writeText", "file.export"}
    article = {"archive.manage", "clipboard.writeRichText", "network.image"}
    if official and manifest.get("id") == "official.wechat-editor":
        allowed.update(article)
    if not capabilities <= allowed:
        raise ValueError("未知的 Web 能力")
    web = manifest.get("web") or {}
    new = {"clipboard.readText", "network.request", "settings.read", "settings.open"}
    required = (0, 8, 0) if capabilities & new or "requestEndpoints" in web else (0, 7, 0)
    if capabilities & article:
        required = (0, 11, 19)
    if "file.export" in capabilities:
        required = (0, 11, 37)
    if 'userConfiguredModels' in web and not isinstance(web['userConfiguredModels'], bool):
        raise ValueError("userConfiguredModels 需要布尔值")
    if web.get('userConfiguredModels') is True:
        required = max(required, (0, 9, 0))
        if not {'network.request', 'settings.read'} <= capabilities:
            raise ValueError("用户模型需要 network.request 和 settings.read")
    if web or capabilities & new or "file.export" in capabilities:
        minimum = manifest.get("minimumHostVersion", "")
        if not re.fullmatch(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", minimum) or tuple(map(int, minimum.split('.'))) < required:
            raise ValueError("Web 配置要求对应的 minimumHostVersion")
    def https(url, query=False):
        parsed = urlsplit(url)
        return parsed.scheme == 'https' and parsed.hostname and '.' in parsed.hostname and not parsed.username and not parsed.password and parsed.port in (None, 443) and not parsed.fragment and (query or not parsed.query)
    resources, directories, endpoints = (web.get(key, []) for key in ['networkResources', 'storageDirectories', 'requestEndpoints'])
    if any(len(items) > 16 for items in [resources, directories, endpoints]):
        raise ValueError("Web 声明超过数量限制")
    for resource in resources:
        sample = resource.replace('{year}', '2026')
        if len(resource.encode()) > 2048 or '{' in sample or '}' in sample or not https(sample):
            raise ValueError("networkResources 需要受限 HTTPS 地址")
    if any(not name or name in ('.', '..', 'window-state') or any(c in name for c in '/\\:') or any(ord(c) < 32 for c in name) for name in directories):
        raise ValueError("storageDirectories 无效")
    if 'network.fetch' in capabilities and not resources or 'network.request' in capabilities and not endpoints and web.get('userConfiguredModels') is not True:
        raise ValueError("联网能力必须声明地址")
    if capabilities & {'storage.readText', 'storage.writeText'} and not directories:
        raise ValueError("存储能力必须声明目录")
    ids = set()
    def name(value): return isinstance(value, str) and re.fullmatch(r'[a-zA-Z0-9_.-]{1,80}', value)
    for endpoint in endpoints:
        if not isinstance(endpoint, dict):
            raise ValueError("requestEndpoints 需要对象列表")
        if not name(endpoint.get('id')) or endpoint['id'] in ids:
            raise ValueError("requestEndpoints ID 无效或重复")
        ids.add(endpoint['id'])
        if not https(endpoint['url']) or len(endpoint['url'].encode()) > 2048 or endpoint.get('method') not in ('GET', 'POST'):
            raise ValueError("requestEndpoints 地址或方法无效")
        if not 1024 <= endpoint.get('responseLimit', 131072) <= 1048576:
            raise ValueError("响应上限无效")
        query = endpoint.get('queryKeys', [])
        if not isinstance(query, list) or len(query) > 24 or not all(name(key) for key in query):
            raise ValueError("queryKeys 无效")
        if 'sessionCookies' in endpoint and not isinstance(endpoint['sessionCookies'], bool):
            raise ValueError("sessionCookies 需要布尔值")
        for key, value in endpoint.get('headers', {}).items():
            if key.lower() not in ('accept', 'content-type', 'referer', 'origin', 'user-agent') or len(value.encode()) > 2048 or any(ord(c) < 32 or ord(c) == 127 for c in value):
                raise ValueError("请求头无效；不得内置凭据")
        if 'credential' in endpoint and (not name(endpoint['credential']) or endpoint['method'] != 'POST' or query or endpoint.get('sessionCookies') is True):
            raise ValueError("凭据必须绑定到不带查询参数的 POST 地址")
        if 'jsonModels' in endpoint:
            models = endpoint['jsonModels']
            if endpoint['method'] != 'POST' or not isinstance(models, list) or not 1 <= len(models) <= 16 or any(not isinstance(model, str) or not model or len(model.encode()) > 128 for model in models):
                raise ValueError("jsonModels 无效")


def _local_cli(*args):
    process = subprocess.run([str(Path(__file__).with_name("zbox").resolve()), *args, "--json"],
                             capture_output=True, text=True)
    if process.returncode:
        raise ValueError(process.stdout.strip() or process.stderr.strip())
    return json.loads(process.stdout)


def package(source, output):
    # Keep the legacy v2/official ZIP writer byte-for-byte stable. V3 uses the same
    # validator and deterministic ZIP writer as the standalone author tools.
    metadata = json.loads((Path(source) / "manifest.json").read_text())
    if not isinstance(metadata, dict):
        raise ValueError("manifest.json 必须为对象")
    if metadata.get("schemaVersion") == 3:
        return _local_cli("pack", str(Path(source).absolute()), "--output", str(Path(output).absolute()))
    return _package(source, output, official_id=None)


def package_official(source, output, official_id):
    """Build script only. Trust comes from the signed catalog, never from the ZIP."""
    if not official_id.startswith("official."):
        raise ValueError("官方包 ID 无效")
    return _package(source, output, official_id=official_id)


def icon_pairs(manifest):
    """Validate the base pair and any additional pairs declared by older manifests."""
    legacy = manifest.get("appearanceIcons")
    if legacy is None:
        return [manifest]
    if (not isinstance(legacy, dict) or len(legacy) > 8 or
            any(len(key) > 100 or not re.fullmatch(r"[a-z][a-z0-9]*(?:[.-][a-z0-9]+)*", key)
                for key in legacy) or any(not isinstance(pair, dict) for pair in legacy.values())):
        raise ValueError("旧版图标配置无效")
    return [manifest, *legacy.values()]


def _package(source, output, *, official_id):
    source, output = Path(source).resolve(), Path(output).resolve()
    if output == source or source in output.parents:
        raise ValueError("输出包必须放在插件源码目录之外")
    if output.suffix != ".zbox":
        raise ValueError("输出文件扩展名必须为 .zbox")
    manifest = json.loads((source / "manifest.json").read_text())
    plugin_id = manifest["id"]
    if official_id and plugin_id != official_id:
        raise ValueError("官方包 ID 与构建目录不一致")
    if (not re.fullmatch(r"[a-z][a-z0-9]*(?:[.-][a-z0-9]+)*", plugin_id) or "." not in plugin_id or
            len(plugin_id) > 100 or (not official_id and plugin_id.startswith(("official.", "dev.")))):
        raise ValueError("ID 无效；official/dev 是保留命名空间，请使用自己的 ID")
    if not manifest.get("icon") or not manifest.get("hoverIcon"):
        raise ValueError("新插件必须提供 icon 和 hoverIcon")
    if manifest.get("schemaVersion") != 2 or manifest.get("hostProtocol") != 1 or not manifest.get("platforms"):
        raise ValueError("需要 schemaVersion: 2、hostProtocol: 1 和 platforms")
    if not re.fullmatch(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", manifest.get("version", "")):
        raise ValueError("version 必须使用 x.y.z 格式")
    if manifest.get("runtime") not in ("web", "native"):
        raise ValueError("runtime 必须为 web 或 native")
    validate_web(manifest, official=official_id is not None)
    paths = {}
    total = 0
    for path in sorted(source.rglob("*")):
        if path.name in {".DS_Store", ".localized"} or path.name.startswith("._"):
            continue
        mode = path.lstat().st_mode
        if stat.S_ISLNK(mode) or not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):
            raise ValueError(f"不支持链接或特殊文件：{path}")
        relative = path.relative_to(source).as_posix()
        if (len(relative.encode()) > 1024 or "\\" in relative or ":" in relative
                or any(unicodedata.category(c) in ("Cc", "Cf") for c in relative)):
            raise ValueError(f"非法文件名：{relative}")
        if path.is_file():
            total += path.stat().st_size
            paths[relative] = path
    if len(paths) > 4096 or total > 256 * 1024 * 1024:
        raise ValueError("插件超过 4096 个文件或 256 MiB 展开大小上限")
    # Match the actual ZIP names. Path.resolve() silently accepts ./, .. and repeated separators.
    entry = manifest.get("entry")
    if not isinstance(entry, str) or entry not in paths:
        raise ValueError("入口必须使用包内文件的相对路径")
    for pair in icon_pairs(manifest):
        for field in ("icon", "hoverIcon"):
            filename = pair.get(field)
            icon = paths.get(filename) if isinstance(filename, str) else None
            if icon is None or icon.suffix.lower() != ".png" or icon.stat().st_size > 1024 * 1024:
                raise ValueError("图标必须使用包内不超过 1 MiB 的 PNG 文件的相对路径")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=output.parent, suffix=".zip" if official_id else ".zbox", delete=False) as temporary:
        temporary_path = Path(temporary.name)
    try:
        with zipfile.ZipFile(temporary_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
            for relative, path in paths.items():
                # Keep package hashes independent of checkout mtimes and local umasks.
                info = zipfile.ZipInfo(relative)
                info.external_attr = (0o100755 if path.stat().st_mode & 0o111 else 0o100644) << 16
                archive.writestr(info, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
        if temporary_path.stat().st_size > 128 * 1024 * 1024:
            raise ValueError("压缩包超过 128 MiB")
        digest = hashlib.sha256(temporary_path.read_bytes()).hexdigest()
        if not official_id:
            # Authors may target a newer host or the other CPU. Exercise the actual ZIP
            # against one of its declared targets, not necessarily this development Mac.
            targets = ("macos", "macos-arm64", "macos-x86_64") if manifest["runtime"] == "web" else ("macos-arm64", "macos-x86_64")
            target = next((item for item in targets if item in manifest["platforms"]), "macos")
            version = manifest.get("minimumHostVersion") or manifest.get("maximumHostVersion")
            flags = ["--host-version", str(version)] if version else []
            checked = _local_cli("validate", str(temporary_path), "--target", target, *flags)
            if checked["sha256"] != digest:
                raise ValueError("归档内容已变化，请重试")
        temporary_path.replace(output)
    finally:
        temporary_path.unlink(missing_ok=True)
    return {"id": plugin_id, "version": manifest["version"], "file": str(output), "sha256": digest, "bytes": output.stat().st_size}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(package(args.source, args.output), ensure_ascii=False, indent=2))
    except (ValueError, KeyError, OSError) as error:
        parser.exit(1, f"打包失败：{error}\n")


if __name__ == "__main__":
    main()
