"""Assemble the immutable macOS market objects and its signed catalog."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import stat
import subprocess
import tempfile
import time
import zipfile

from package_plugin import package_official

ROOT = Path(__file__).resolve().parents[1]
COS = "https://zbox-1311786908.cos.ap-guangzhou.myqcloud.com/apps"
BETA_COS = COS + "/beta"
LEGACY_COS = "https://zbox-app-1311786908.cos.ap-guangzhou.myqcloud.com/apps"
LAST_LEGACY_BUCKET_SERIAL = 1797919908
SIGNER = Path(__file__).with_name("catalog_sign.swift")
MAX_CATALOG_BYTES = 2 * 1024 * 1024
RECOMMENDED = ("screenshot", "recording", "clipboard", "translator", "pin", "colorpicker",
               "json", "image-workbench", "daily-reminder")
PRESELECTED = RECOMMENDED[:3]

# A screenshot is an independent COS object, never a dependency of the app itself.
# Each tuple maps the stable ID to approved artwork and permissions in plain language.
LISTINGS = {
    "screenshot": ("屏幕截图的红色标注界面", "截屏需要屏幕录制权限，自动滚动需要辅助功能权限，翻译时访问网络。"),
    "capture-pin": ("截屏贴图实际界面", "截屏时需要屏幕录制权限。"),
    "pin": ("贴图展示实际界面", "按操作读取剪贴板图片或所选文件。"),
    "recording": ("任意录屏实际界面", "按录制范围和音视频来源申请屏幕录制、麦克风或摄像头权限。显示按键时分别检查辅助功能和输入监控权限。"),
    "recorder": ("录音机实际界面", "按音源申请麦克风或系统音频录制权限。"),
    "colorpicker": ("屏幕取色实际界面", "读取屏幕颜色需要屏幕录制权限。"),
    "switch": ("应用快切实际界面", "恢复最小化窗口需要辅助功能权限。"),
    "layout": ("桌面排列实际界面", "调整窗口位置和大小需要辅助功能权限。"),
    "clipboard": ("屏幕底部的多剪切板历史窗口", "开启采集后才记录剪贴板历史，回填需要辅助功能权限。"),
    "reply": ("快捷语调用窗口和正文预览", "回填快捷语需要辅助功能权限。"),
    "prompt-library": ("提示词库的模板与变量", "复制提示词时写入剪贴板。"),
    "daily-reminder": ("习惯提醒实际界面", "开启后台提醒后由轻应用弹出提醒窗口。"),
    "input-source": ("输入法切换实际界面", "启用自动切换后在本机读取前台应用和输入源。"),
    "notes-export": ("导出备忘录实际界面", "导出时通过自动化访问备忘录并写入所选目录。"),
    "json": ("JSON助手实际界面", "在本机处理文本，可复制或导出结果。"),
    "sql": ("SQL助手原文与美化结果", "在本机处理文本，可复制或导出结果。"),
    "timestamp": ("Unix时间戳双向转换", "在本机转换，复制结果时写入剪贴板。"),
    "network-assistant": ("网络助手的网络概览", "检查公网 IP 和连通性时访问远程站点。"),
    "diff": ("文本比对实际界面", "在本机比对，复制结果时写入剪贴板。"),
    "calendar": ("中华日历实际界面", "节假日数据更新时需要联网。"),
    "hot-news": ("热点新闻的渠道总览", "查看热点时联网获取所选渠道的热榜。"),
    "translator": ("外语翻译多渠道译文示例", "翻译时向所选服务发送原文，可在设置中启用读取剪贴板。"),
    "wechat-editor": ("公众号排版的完整文章编辑与预览", "保存文章时写入所选目录，并按需下载外链图片。"),
    "image-workbench": ("图像处理实际界面", "在本机读取所选图片并保存处理结果。"),
    "computer-info": ("电脑信息的配置概览", "在本机读取系统、硬件和网络配置，仅在复制时写入剪贴板。"),
}


def sign_command(operation, key, data=b""):
    try:
        return subprocess.check_output(["swift", str(SIGNER), operation, str(key)], input=data, stderr=subprocess.PIPE)
    except subprocess.CalledProcessError as error:
        raise ValueError(error.stderr.decode().strip() or "目录签名操作失败") from error


def verified_catalog(envelope, public_key):
    if not 0 < len(envelope) <= MAX_CATALOG_BYTES:
        raise ValueError("目录大小无效")
    payload = json.loads(sign_command("verify", public_key, envelope))
    if (payload["schemaVersion"] != 1 or not 0 < payload["serial"] < 2**63
            or not 0 < payload["publishedAt"] < payload["expiresAt"]):
        raise ValueError("目录版本或时间范围无效")
    ids = [item["manifest"]["id"] for item in payload["releases"]]
    if len(ids) != len(set(ids)):
        raise ValueError("发行目录包含重复轻应用")
    # Match CatalogStore for signed snapshots up to the bucket migration. Reused
    # releases get the new URLs on the next signing, without changing any package.
    if payload["serial"] <= LAST_LEGACY_BUCKET_SERIAL:
        def migrated_url(url):
            return COS + url[len(LEGACY_COS):] if url.startswith(LEGACY_COS + "/") else url

        for entry in payload["releases"]:
            entry["downloadURL"] = migrated_url(entry["downloadURL"])
            entry["screenshots"] = [migrated_url(url) for url in entry["screenshots"]]
    return payload


def package_path(manifest):
    plugin_id, version = manifest["id"], manifest["version"]
    if not re.fullmatch(r"official\.[a-z0-9-]+", plugin_id) or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("目录 ID 或版本号无效")
    return Path(f"macos/packages/{plugin_id}/{version}.zbox")


def screenshot_path(manifest):
    archive = package_path(manifest)
    return Path("assets/screenshots") / archive.parent.name / archive.with_suffix(".jpeg").name


def verify_package(archive, entry, *, origin=COS):
    manifest = entry["manifest"]
    if entry["downloadURL"] != f"{origin}/{package_path(manifest)}":
        raise ValueError(f"下载地址不匹配 {archive}")
    if (not 0 < entry["bytes"] <= 128 * 1024 * 1024 or archive.stat().st_size != entry["bytes"]
            or hashlib.sha256(archive.read_bytes()).hexdigest() != entry["sha256"]):
        raise ValueError(f"轻应用大小或 SHA-256 不匹配 {archive}")
    with zipfile.ZipFile(archive) as package:
        items = package.infolist()
        if len(items) > 4096 or sum(item.file_size for item in items) > 256 * 1024 * 1024:
            raise ValueError(f"轻应用展开大小或条目数超限 {archive}")
        for item in items:
            if (not stat.S_ISREG(item.external_attr >> 16) or "\\" in item.filename or ":" in item.filename
                    or any(not part or part.startswith(".") for part in item.filename.split("/"))):
                raise ValueError(f"轻应用归档路径或类型无效 {archive}")
        if json.loads(package.read("manifest.json")) != manifest or manifest["entry"] not in package.namelist():
            raise ValueError(f"轻应用清单不匹配 {archive}")
        if package.testzip() is not None:
            raise ValueError(f"压缩包损坏 {archive}")


def copy_release(previous, entry, apps, *, origin=COS):
    manifest = entry["manifest"]
    archive = package_path(manifest)
    verify_package(previous / archive, entry, origin=origin)
    screenshot = screenshot_path(manifest)
    if entry["screenshots"] != [f"{origin}/{screenshot}"]:
        raise ValueError(f"旧目录截图地址不匹配 {manifest['id']}")
    for item in (archive, screenshot):
        (apps / item).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(previous / item, apps / item)


def reuse_releases(base_catalog, key, serial, versions, apps, *, origin=COS):
    """Copy signed, immutable bytes. Never rebuild or re-sign an unchanged app."""
    if not base_catalog:
        return {}
    payload = verified_catalog(base_catalog.read_bytes(), key)
    if payload["serial"] >= serial:
        raise ValueError("--catalog-serial 必须高于旧目录序号")
    previous = base_catalog.parent.parent
    unchanged = {}
    for entry in payload["releases"]:
        m = entry["manifest"]
        plugin_id = m["id"]
        if plugin_id not in versions:
            continue
        if tuple(map(int, versions[plugin_id].split("."))) < tuple(map(int, m["version"].split("."))):
            raise ValueError(f"版本低于旧目录 {plugin_id}，如需撤回请使用 reissue_market.py")
        if versions[plugin_id] != m["version"]:
            continue
        copy_release(previous, entry, apps, origin=origin)
        unchanged[plugin_id] = entry
    return unchanged


def make_release(assets, folder, apps, version, published_at, *, origin=COS):
    manifest = json.loads((folder / "manifest.json").read_text())
    plugin_id = folder.name
    if manifest["version"] != version or manifest["id"] != plugin_id:
        raise ValueError(f"清单和构建版本不一致 {plugin_id}")
    slug = plugin_id.removeprefix("official.")
    screenshot, permission = LISTINGS[slug]
    path = screenshot_path(manifest)
    (apps / path).parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(assets / f"{screenshot}.jpeg", apps / path)
    archive = package_path(manifest)
    package = package_official(folder, apps / archive, plugin_id)
    return {
        "manifest": manifest,
        "downloadURL": f"{origin}/{archive}", "bytes": package["bytes"], "sha256": package["sha256"],
        "recommended": slug in RECOMMENDED, "preselected": slug in PRESELECTED,
        "order": list(LISTINGS).index(slug), "screenshots": [f"{origin}/{path}"],
        "publishedAt": published_at, "permissions": [permission],
        "notes": "查看本机软硬件配置、存储和网络信息，支持隐藏敏感信息和复制脱敏摘要。" if slug == "computer-info" else "精简轻应用图标和资源，支持按需安装与独立更新。",
    }


def write_catalog(build, private_key, serial, releases, *, beta=False):
    now = int(time.time())
    payload = {"schemaVersion": 1, "serial": serial, "publishedAt": now, "expiresAt": now + 90 * 86400,
               "releases": releases}
    encoded = json.dumps(payload, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
    signed = sign_command("sign", private_key, encoded)
    verified_catalog(signed, build / "public.key")
    (market_root(build, beta) / "macos/catalog.json").write_bytes(signed)
    return payload


def market_root(build, beta):
    return build / ("apps/beta" if beta else "apps")


def stage_published(build, versions, base_catalog, public_key):
    """Pin a host to the live COS snapshot without issuing a newer catalog revision."""
    signed = base_catalog.read_bytes()
    trusted_key = build / "public.key"
    shutil.copyfile(public_key, trusted_key)
    payload = verified_catalog(signed, trusted_key)
    if not payload["publishedAt"] <= time.time() < payload["expiresAt"]:
        raise ValueError("The COS catalog is outside its validity period")
    published = {r["manifest"]["id"]: r["manifest"]["version"] for r in payload["releases"]}
    if published != versions or set(published) != {"official." + slug for slug in LISTINGS}:
        raise ValueError("The COS catalog must match all configured light app IDs and versions")
    apps = build / "apps"
    for entry in payload["releases"]:
        copy_release(base_catalog.parent.parent, entry, apps)
    (apps / "macos/catalog.json").write_bytes(signed)
    return payload


def assemble(build, versions, stage, *, private_key, serial, base_catalog=None, beta=False):
    """stage(ids) signs the native code and prepares the requested payloads."""
    if set(versions) != {"official." + slug for slug in LISTINGS}:
        raise ValueError("轻应用版本表和市场目录不一致")
    if not 0 < serial < 2**63:
        raise ValueError("目录序号必须为正整数")
    apps = market_root(build, beta)
    origin = BETA_COS if beta else COS
    if beta and not private_key:
        raise ValueError("The COS beta market needs a persistent test catalog key")
    public_key = build / "public.key"
    with tempfile.TemporaryDirectory(prefix="zbox-catalog-") as temp:
        if not private_key:
            # Disposable local-only builds never include the ephemeral signing key.
            private_key = Path(temp) / "local.key"
            sign_command("generate", private_key)
        public_key.write_bytes(sign_command("public", private_key))
        reused = reuse_releases(base_catalog, public_key, serial, versions, apps, origin=origin)
        stage(versions.keys() - reused.keys())
        now = int(time.time())
        releases = []
        for slug in LISTINGS:
            plugin_id = "official." + slug
            if plugin_id in reused:
                releases.append(reused[plugin_id])
            else:
                folder = build / "Development/Bundled" / plugin_id
                releases.append(make_release(ROOT / "assets/readme", folder, apps, versions[plugin_id], now,
                                             origin=origin))
        return write_catalog(build, private_key, serial, releases, beta=beta)
