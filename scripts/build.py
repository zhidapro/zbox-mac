#!/usr/bin/env python3
"""Build complete universal Debug or Release bundles. Public distribution is a separate gate."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import time
import zipfile

import market
from optimize_artwork import compress_icns, compress_pngs, verify_pixels

ROOT = Path(__file__).resolve().parents[1]
ART = ROOT / "assets/visual-identity"
HOST_VERSION = "2.0.8"
MINIMUM_BUNDLED_HOST_VERSION = "1.1.1"
PLUGIN_VERSIONS = {
    "official.prompt-library": "1.0.5",
    "official.timestamp": "1.0.6",
    "official.hot-news": "1.2.4",
    "official.sql": "1.0.14",
    "official.wechat-editor": "2.0.15",
    "official.image-workbench": "1.6.15",
    "official.notes-export": "1.5.17",
    "official.network-assistant": "1.1.4",
    "official.computer-info": "1.0.0",
    "official.input-source": "1.4.13",
    "official.daily-reminder": "1.7.18",
    "official.translator": "2.4.13",
    "official.recorder": "1.8.16",
    "official.calendar": "1.8.11",
    "official.screenshot": "1.16.8", "official.recording": "1.6.20",
    "official.colorpicker": "1.6.14", "official.pin": "1.8.15",
    "official.capture-pin": "3.5.19", "official.switch": "3.4.21",
    "official.layout": "3.4.23", "official.clipboard": "3.4.19",
    "official.reply": "3.5.12", "official.diff": "1.7.16", "official.json": "1.7.20",
}


def run(*args, **kwargs):
    return subprocess.run(args, cwd=ROOT, check=True, text=True, **kwargs)


def release_download_url(version, filename, tag=None):
    tag = version if tag is None else tag
    if tag not in (version, "v" + version):
        raise ValueError("--release-tag must match the host version, with an optional v prefix")
    return f"https://gitee.com/zhidapro/zbox-mac/releases/download/{tag}/{filename}"


def verify_universal(path):
    architectures = run("lipo", "-archs", str(path), capture_output=True).stdout.split()
    if set(architectures) != {"arm64", "x86_64"}:
        raise RuntimeError(f"Expected universal binary: {path}: {architectures}")


def app_icon(source, destination, *, master=None, optimize=False):
    iconset = destination.with_suffix(".iconset")
    iconset.mkdir()
    for size in [16, 32, 128, 256, 512]:
        for scale in [1, 2]:
            suffix = "@2x" if scale == 2 else ""
            output = iconset / f"icon_{size}x{size}{suffix}.png"
            if size * scale == 1024 and master is not None:
                shutil.copy2(master, output)
            else:
                run("sips", "-z", str(size * scale), str(size * scale), str(source), "--out", str(output), stdout=subprocess.DEVNULL)
    run("iconutil", "-c", "icns", str(iconset), "-o", str(destination))
    shutil.rmtree(iconset)
    if optimize:
        compress_icns(destination)


HOST_BRAND = ("logo-128.png", "menubar-44.png", "about-wechat.png")
# Reviewed 1024 px originals for the largest system icon. Keep smaller representations unchanged.
ICON_MASTERS = {"computer-info", "daily-reminder", "hot-news", "input-source", "network-assistant", "notes-export", "prompt-library"}


def optimize_icons(build):
    """Only stage verified PNGs. Shared images use the same bytes in both bundles."""
    cache = build / "Development/IconCache"
    pairs = []
    for folder, files in [
        ("png", sorted((ART / "tools/png").glob("*-120.png"))),
        ("brand", [ART / "brand" / name for name in HOST_BRAND]),
        ("hot-news", sorted((ART / "hot-news").glob("*.png"))),
        ("prompt-markets", sorted((ART / "prompt-markets").glob("*.png"))),
    ]:
        compress_pngs(files, cache / folder)
        pairs.extend((file, cache / folder / file.name) for file in files)
    verify_pixels(pairs)


def use_published_icons(build, apps, catalog):
    """Preserve the exact icon bytes of immutable packages after checking their pixels."""
    icons = build / "Development/IconCache/png"
    with tempfile.TemporaryDirectory(dir=build) as temporary:
        staged = Path(temporary)
        pairs = []
        for release in catalog["releases"]:
            manifest = release["manifest"]
            slug = manifest["id"].removeprefix("official.")
            name = {"screenshot": "capture", "pin": "pin-display", "capture-pin": "pin"}.get(slug, slug)
            with zipfile.ZipFile(apps / market.package_path(manifest)) as package:
                for field, suffix in (("icon", ""), ("hoverIcon", "-hover")):
                    target = icons / f"{name}{suffix}-120.png"
                    published = package.read(manifest[field])
                    if published != target.read_bytes():
                        candidate = staged / target.name
                        candidate.write_bytes(published)
                        pairs.append((target, candidate))
        if pairs:
            verify_pixels(pairs)
        for target, candidate in pairs:
            candidate.replace(target)


# Include tool fallbacks and dynamically selected repository and settings icons.
HOST_GLYPHS = {
    "back", "box", "calendar", "capture", "chart", "check", "clipboard", "close", "colorpicker", "compass",
    "copy", "daily-reminder", "diff", "down", "download", "edit", "external", "eye", "folder",
    "gitee", "github", "grid", "home", "image", "info", "json", "keyboard", "layout", "monitor", "move",
    "pin", "pin-display", "play", "plus", "recorder", "recording", "refresh", "reply", "search", "settings",
    "shield", "switch", "text", "translator", "trash", "user", "wechat", "wechat-editor",
    "settings-groups/appearance", "settings-groups/basic", "settings-groups/data", "settings-groups/keyboard",
    "settings-groups/launcher", "settings-groups/palette", "settings-groups/permissions",
    "settings-groups/reminders", "settings-groups/startup",
}

LIGHT_APP_GLYPHS = {
    "UtilityPlugin": {"trash", "down", "copy"},
    "PinPlugin": {"pin"},
    "ScreenshotPlugin": {"arrow", "back", "capture", "capture-effects", "capture-scroll", "capture-translate",
                         "copy", "download", "ellipse", "highlight", "line", "mosaic", "ocr", "pencil", "pin",
                         "redo", "refresh", "square", "step", "text", "trash", "undo"},
    "PromptLibraryPlugin": {"chevron", "clock", "compass", "copy", "down", "edit", "external", "globe",
                            "grid", "more", "plus", "search", "undo", "warn"},
    "HotNewsPlugin": {"chevron", "clock", "external", "grid", "refresh", "reply", "search", "warn"},
}


def ui_artwork(name, destination):
    glyphs = HOST_GLYPHS if name == "zBox" else {"settings", "folder", "close"}.union(LIGHT_APP_GLYPHS.get(name, set()))
    destination.mkdir(parents=True)
    for glyph in sorted(glyphs):
        target = destination / f"{glyph}.svg"
        target.parent.mkdir(exist_ok=True)
        shutil.copy2(ART / f"ui/{glyph}.svg", target)


def executable_name(product, plugin_id=None):
    if plugin_id:
        slug = plugin_id.split(".")[1]
        return "zbox-" + ("habit" if slug == "daily-reminder" else slug)
    return {"zBox": "zbox-host", "WebContainer": "zbox-web-container",
            "NativeProbe": "zbox-native-probe"}[product]


def bundle(name, display, identifier, parent, build, configuration, plugin_id=None, *, market_channel="production"):
    app = parent / (display + ".app")
    contents = app / "Contents"
    binary = contents / "MacOS" / executable_name(name, plugin_id)
    binary.parent.mkdir(parents=True)
    (contents / "Resources").mkdir()
    artwork = contents / "Resources/VisualIdentity"
    images = build / "Development/IconCache" if configuration == "release" else ART
    ui_artwork(name, artwork / "ui")
    if name == "zBox":
        (artwork / "brand").mkdir()
        for file in HOST_BRAND:
            shutil.copy2(images / "brand" / file, artwork / "brand" / file)
        (artwork / "tools").mkdir()
        icons = build / "Development/IconCache" if configuration == "release" else ART / "tools"
        for file in (icons / "png").glob("*-120.png"):
            shutil.copy2(file, artwork / "tools" / file.name)
        shutil.copy2(build / "AppIcon.icns", contents / "Resources/AppIcon.icns")
    shutil.copy2(ROOT / ".build" / configuration / name, binary)
    if configuration == "release":
        run("strip", "-S", "-x", str(binary))
    info = {
        "CFBundleName": "ZBox" if name == "zBox" else display,
        "CFBundleDisplayName": "ZBox" if name == "zBox" else display,
        "CFBundleExecutable": binary.name, "CFBundleIdentifier": identifier,
        "CFBundlePackageType": "APPL", "CFBundleShortVersionString": HOST_VERSION if name == "zBox" else PLUGIN_VERSIONS[plugin_id] if plugin_id else "0.3.0",
        "CFBundleVersion": "1", "LSMinimumSystemVersion": "15.0",
        "LSUIElement": name != "zBox", "NSHighResolutionCapable": True,
        "NSScreenCaptureUsageDescription": "截图时捕获所选显示器或窗口，内容仅在本机处理。",
        "CFBundleLocalizations": ["zh_CN", "en"],
    }
    if name in {"zBox", "HotNewsPlugin"}:
        shutil.copytree(images / "hot-news", contents / "Resources/HotNewsIcons", ignore=shutil.ignore_patterns(".*"))
    if name == "PromptLibraryPlugin":
        info["CFBundleName"] = info["CFBundleDisplayName"] = "提示词库"
        shutil.copytree(images / "prompt-markets", contents / "Resources/PromptMarkets", ignore=shutil.ignore_patterns(".*"))
    if name == "HotNewsPlugin":
        info["CFBundleName"] = info["CFBundleDisplayName"] = "热点新闻"
    if name == "HabitReminderPlugin":
        shutil.copytree(ART / "habit-reminder", contents / "Resources/HabitIcons", ignore=shutil.ignore_patterns(".*"))
    if name == "CalendarPlugin":
        info["CFBundleName"] = "中华日历"
        info["CFBundleDisplayName"] = "中华日历"
        shutil.copytree(ROOT / ".build" / configuration / "zbox_CalendarCore.bundle", contents / "Resources/zbox_CalendarCore.bundle")
    if name == "AudioRecorderPlugin":
        info["CFBundleName"] = "录音机"
        info["CFBundleDisplayName"] = "录音机"
        info["NSMicrophoneUsageDescription"] = "仅在你开始录音后采集麦克风声音，录音保存在本机。"
        info["NSScreenCaptureUsageDescription"] = "仅在你选择电脑内部声音并开始录音后采集系统声音，不保存画面。"
    if name == "RecordingPlugin":
        info["NSScreenCaptureUsageDescription"] = "仅在你开始录屏后录制所选区域和系统声音。"
        info["NSMicrophoneUsageDescription"] = "在你选择麦克风后，为录屏添加麦克风声音。"
        info["NSCameraUsageDescription"] = "在你选择摄像头后，为录屏添加摄像头画面。"
    if name in {"NetworkAssistantPlugin", "ComputerInfoPlugin"}:
        info["CFBundleName"] = info["CFBundleDisplayName"] = "电脑信息" if name == "ComputerInfoPlugin" else "网络助手"
        if name == "ComputerInfoPlugin":
            info.pop("NSScreenCaptureUsageDescription")
        shutil.copytree(ROOT / "Sources" / name / "Resources", contents / "Resources", dirs_exist_ok=True, ignore=shutil.ignore_patterns(".*"))
    if name == "NotesExportPlugin":
        shutil.copytree(ROOT / ".build" / configuration / "zbox_NotesExportCore.bundle", contents / "Resources/zbox_NotesExportCore.bundle")
        info["CFBundleName"] = "导出备忘录"
        info["CFBundleDisplayName"] = "导出备忘录"
        info["NSAppleEventsUsageDescription"] = "仅在导出时访问备忘录，内容保存在你选择的本机位置。"
    if name == "ColorPickerPlugin":
        info["NSScreenCaptureUsageDescription"] = "仅在你开始取色时读取屏幕像素，颜色仅在本机处理。"
    if plugin_id:
        slug = plugin_id.removeprefix("official.")
        original = ART / "tools/png" / f"{slug}-1024.png"
        app_icon(original if slug == "recorder" else parent / "icon.png", contents / "Resources/AppIcon.icns",
                 master=original if slug in ICON_MASTERS else None, optimize=configuration == "release")
        info["CFBundleIconFile"] = "AppIcon"
    if name == "zBox":
        info["CFBundleIconFile"] = "AppIcon"
        # TCC attributes microphone requests from Process-launched light apps to zbox.
        info["NSMicrophoneUsageDescription"] = "仅在你开始录音或选择录屏麦克风后采集麦克风声音，内容保存在本机。"
        info["NSAppleEventsUsageDescription"] = "仅在导出备忘录时访问备忘录，内容保存在你选择的本机位置。"
        info["ZBoxPluginProtocolVersion"] = 1
        if market_channel == "beta":
            info["ZBoxBetaMarket"] = True
            info["CFBundleDisplayName"] = "ZBox Beta"
        elif market_channel == "cos":
            info["ZBoxCOSMarket"] = True
        elif market_channel == "local":
            info["ZBoxLocalMarket"] = True
        info["CFBundleDocumentTypes"] = [{
            "CFBundleTypeName": "ZBox 轻应用包", "CFBundleTypeRole": "Viewer",
            "LSHandlerRank": "Alternate", "LSItemContentTypes": ["com.zhida.plugin-package"]
        }]
        info["UTImportedTypeDeclarations"] = [{
            "UTTypeIdentifier": "com.zhida.plugin-package", "UTTypeDescription": "ZBox 轻应用包",
            "UTTypeConformsTo": ["public.zip-archive"], "UTTypeTagSpecification": {"public.filename-extension": ["zbox", "zhplugin"]}
        }]
        dependency = ROOT / ".build/checkouts/ZIPFoundation"
        licenses = contents / "Resources/Licenses"
        licenses.mkdir()
        shutil.copy2(dependency / "LICENSE", licenses / "ZIPFoundation.txt")
        shutil.copytree(ROOT / ".build" / configuration / "ZIPFoundation_ZIPFoundation.bundle", contents / "Resources/ZIPFoundation_ZIPFoundation.bundle")
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    frameworks = contents / "Frameworks"
    frameworks.mkdir()
    run("xcrun", "swift-stdlib-tool", "--copy", "--platform", "macosx", "--scan-executable", str(binary), "--destination", str(frameworks), stdout=subprocess.DEVNULL)
    if not any(frameworks.iterdir()):
        frameworks.rmdir()
    return app


def signing_identity(configuration, requested, allow_ad_hoc):
    if allow_ad_hoc and requested:
        raise ValueError("--allow-ad-hoc cannot be combined with a signing identity")
    if not requested:
        if configuration == "debug" or allow_ad_hoc:
            return "-"
        raise ValueError("Release requires --signing-identity (or ZBOX_SIGNING_IDENTITY) with a Developer ID Application certificate. Ad-hoc builds cannot preserve macOS permissions; use --allow-ad-hoc only for local testing.")
    identities = re.findall(r'([0-9A-Fa-f]{40}) "([^"]+)"', run("security", "find-identity", "-v", "-p", "codesigning", capture_output=True).stdout)
    matches = [(digest, name) for digest, name in identities if requested.upper() == digest.upper() or requested == name]
    if len(matches) != 1:
        raise ValueError("Signing identity must uniquely match an available certificate name or SHA-1 fingerprint")
    digest, name = matches[0]
    if configuration == "release" and not name.startswith("Developer ID Application:"):
        raise ValueError("Release requires a Developer ID Application certificate")
    return digest


def sign(app, configuration, identity):
    timestamp = "--timestamp=none" if identity == "-" else "--timestamp"
    # Sign nested code from the inside out, never use --deep to produce signatures.
    for framework in sorted((app / "Contents/Frameworks").glob("*.dylib")):
        run("codesign", "--force", "--sign", identity, timestamp, str(framework))
    entitlements = plistlib.loads((ROOT / "RecordingPlugin.entitlements").read_bytes()) if app.name == "RecordingPlugin.app" else {}
    is_host = plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"] == "com.zhida.prototype.host"
    if is_host or app.name == "AudioRecorderPlugin.app":
        entitlements["com.apple.security.device.audio-input"] = True
    if is_host or app.name == "NotesExportPlugin.app":
        entitlements["com.apple.security.automation.apple-events"] = True
    if configuration == "debug":
        entitlements["com.apple.security.get-task-allow"] = True
    with tempfile.NamedTemporaryFile(suffix=".entitlements") as file:
        file.write(plistlib.dumps(entitlements)); file.flush()
        options = ["--entitlements", file.name] if entitlements else []
        run("codesign", "--force", "--sign", identity, "--options", "runtime", timestamp, *options, str(app))
    run("codesign", "--verify", "--deep", "--strict", str(app))


def manifest(id, name, entry, capabilities):
    return {"schemaVersion": 1, "id": id, "name": name, "runtime": "native", "entry": entry, "capabilities": capabilities, "version": "1.1.0", "hostProtocol": 1, "minimumHostVersion": "0.3.0", "platforms": ["macos-arm64", "macos-x86_64"]}


def add_icons(folder, value, name, icons=ART / "tools"):
    for field, suffix in [("icon", ""), ("hoverIcon", "-hover")]:
        filename = "icon" + suffix + ".png"
        shutil.copy2(icons / "png" / (name + suffix + "-120.png"), folder / filename)
        value[field] = filename
    value["schemaVersion"] = 2


def stage_plugins(build, configuration, identity, selected):
    seeds = build / "Development/Bundled"
    icons = build / "Development/IconCache" if configuration == "release" else ART / "tools"
    for id, executable, name, capabilities in [
        ("official.screenshot", "ScreenshotPlugin", "屏幕截图", ["screen.capture", "clipboard.writeImage", "clipboard.writeText", "network.request", "screenshot.autoScroll"]),
        ("official.recording", "RecordingPlugin", "任意录屏", ["screen.capture", "audio.capture", "camera.capture", "keyboard.observe"]),
        ("official.colorpicker", "ColorPickerPlugin", "屏幕取色", ["screen.capture", "clipboard.writeText"]),
        ("official.pin", "PinPlugin", "贴图展示", ["clipboard.readImage"]),
        ("official.capture-pin", "ScreenshotPlugin", "截屏贴图", ["screen.capture", "clipboard.writeImage"]),
        ("official.switch", "UtilityPlugin", "应用快切", ["app.activate"]),
        ("official.layout", "UtilityPlugin", "桌面排列", ["window.arrange"]),
        ("official.clipboard", "UtilityPlugin", "多剪切板", ["clipboard.history", "clipboard.write", "target.paste"]),
        ("official.reply", "UtilityPlugin", "快捷回复", ["clipboard.writeText", "target.paste"]),
        ("official.recorder", "AudioRecorderPlugin", "录音机", ["audio.capture", "screen.capture"]),
        ("official.daily-reminder", "HabitReminderPlugin", "习惯提醒", []),
        ("official.input-source", "InputSourcePlugin", "输入法切换", []),
        ("official.prompt-library", "PromptLibraryPlugin", "提示词库", ["clipboard.writeText", "settings.read", "settings.open"]),
        ("official.hot-news", "HotNewsPlugin", "热点新闻", ["network.request", "settings.read", "settings.open"]),
        ("official.notes-export", "NotesExportPlugin", "导出备忘录", []),
        ("official.network-assistant", "NetworkAssistantPlugin", "网络助手", ["network.request", "clipboard.writeText", "settings.read", "settings.open"]),
        ("official.computer-info", "ComputerInfoPlugin", "电脑信息", ["clipboard.writeText", "settings.read", "settings.open"]),
    ]:
        if id not in selected:
            continue
        folder = seeds / id
        folder.mkdir(parents=True)
        value = manifest(id, name, executable + ".app/Contents/MacOS/" + executable_name(executable, id), capabilities)
        if id in {"official.screenshot", "official.recording", "official.layout", "official.switch"}:
            value["minimumHostVersion"] = HOST_VERSION
        if id == "official.network-assistant":
            value.update(minimumHostVersion="1.1.1", preparesClose=True,
                         summary="查看本机 IP 和公网 IPv4，检测网站连通性和分流结果。",
                         actions=[{"id": "open", "title": "打开网络助手", "input": {}, "output": {"state": "窗口状态"}, "requiresUI": True, "agentCallable": False}])
        if id == "official.computer-info":
            value.update(minimumHostVersion="2.0.8", preparesClose=True,
                         summary="查看系统、硬件、存储和本机 IP，复制配置摘要。",
                         actions=[{"id": "open", "title": "打开电脑信息", "input": {}, "output": {"state": "窗口状态"}, "requiresUI": True, "agentCallable": False}])
        if id == "official.prompt-library":
            value.update(minimumHostVersion="1.1.1", preparesClose=True,
                         summary="分组收藏提示词，填入变量后复制成稿，浏览提示词市场。",
                         actions=[{"id": "open", "title": "打开提示词库", "input": {}, "output": {"state": "窗口状态"}, "requiresUI": True, "agentCallable": False}])
        if id == "official.hot-news":
            value.update(minimumHostVersion="1.1.1", preparesClose=True,
                         summary="按渠道浏览国内外热点，搜索榜单并打开原文或话题。",
                         actions=[{"id": "open", "title": "打开热点新闻", "input": {}, "output": {"state": "窗口状态"}, "requiresUI": True, "agentCallable": False}])
        if id == "official.notes-export":
            value.update(minimumHostVersion="0.11.13", preparesClose=True,
                         summary="将备忘录导出为 Markdown 或 HTML，尽力保留附件与格式。",
                         actions=[{"id": "open", "title": "打开导出备忘录", "input": {}, "output": {"state": "窗口状态"}, "requiresUI": True, "agentCallable": False}])
        if id == "official.input-source":
            value.update(minimumHostVersion="0.11.13", preparesClose=True,
                         summary="按应用自动切换输入法，规则与设置仅保存在本机。",
                         background={"action": "input-source.start", "enabledSetting": "automaticSwitching"},
                         actions=[{"id": action, "title": title, "input": {},
                                   "output": {"state": "运行状态", "sourceID": "当前输入源", "lastError": "最近错误"},
                                   "requiresUI": action == "open", "agentCallable": False}
                                  for action, title in [("open", "打开设置"), ("input-source.start", "启动自动切换"),
                                                        ("input-source.status", "查询状态")]])
        if id == "official.daily-reminder":
            value.update(minimumHostVersion="0.10.0", preparesClose=True,
                         summary="喝水、起立、锻炼与学习提醒，本地打卡和习惯统计。",
                         background={"action": "reminders.start", "enabledSetting": "backgroundReminders"},
                         actions=[{"id": action, "title": title, "input": {}, "output": {"state": "当前状态"},
                                   "requiresUI": action == "open", "agentCallable": False}
                                  for action, title in [("open", "打开习惯提醒"), ("reminders.start", "启动已授权提醒"),
                                                        ("reminders.pauseToday", "暂停今天"), ("reminders.resume", "恢复提醒")]])
        if id == "official.recorder":
            value.update(minimumHostVersion="0.7.1", preparesClose=True,
                         summary="录制麦克风与电脑内部声音，暂停续录，自动保存。",
                         actions=[{"id": action, "title": title, "input": {}, "output": {"state": "当前状态", "path": "保存完成后的文件路径"}, "requiresUI": True, "agentCallable": False}
                                  for action, title in [("open", "打开录音机"), ("recorder.start", "开始录音"), ("recorder.pause-toggle", "暂停 / 继续"), ("recorder.stop", "停止并保存")]])
        if id == "official.capture-pin":
            value.update(hostProtocol=1, platforms=["macos-arm64", "macos-x86_64"],
                         summary="框选屏幕后立即悬浮，按 Esc 关闭当前贴图。",
                         actions=[{"id": "open", "title": "开始截屏贴图", "input": {},
                                   "output": {"state": "选择区域或已有贴图"}, "requiresUI": True, "agentCallable": False}])
        if id == "official.colorpicker":
            value.update(hostProtocol=1, platforms=["macos-arm64", "macos-x86_64"],
                         summary="放大查看屏幕像素，一键复制 HEX、RGB 或 HSL。",
                         actions=[{"id": "open", "title": "开始取色", "input": {}, "output": {"state": "当前取色状态"},
                                   "requiresUI": True, "agentCallable": False}])
        if id == "official.recording":
            value.update(hostProtocol=1, platforms=["macos-arm64", "macos-x86_64"], preparesClose=True,
                         summary="圈选任意范围，倒计时录制画面与声音。",
                         actions=[{"id": action, "title": title, "input": {}, "output": output,
                                   "requiresUI": True, "agentCallable": False}
                                  for action, title, output in [("open", "选择录屏范围", {"state": "当前录制状态"}),
                                                                ("recording.stop", "停止并保存", {"state": "当前录制状态"})]])
        value["version"] = PLUGIN_VERSIONS[id]
        slug = id.split(".")[1]
        add_icons(folder, value, {"screenshot": "capture", "pin": "pin-display", "capture-pin": "pin"}.get(slug, slug), icons)
        app = bundle(executable, executable, "com.zhida.prototype." + id.split(".")[1], folder, build, configuration, plugin_id=id)
        sign(app, configuration, identity)
        (folder / "manifest.json").write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    for short, name in [("diff", "文本比对"), ("json", "JSON助手"), ("sql", "SQL助手"), ("timestamp", "Unix时间戳"),
                        ("calendar", "中华日历"), ("translator", "外语翻译"), ("wechat-editor", "公众号排版"), ("image-workbench", "图像处理")]:
        if "official." + short not in selected:
            continue
        folder = seeds / ("official." + short)
        shutil.copytree(ROOT / "WebTools" / short, folder, ignore=shutil.ignore_patterns(".*", "*.test.cjs", "*.test.js", "*.map", "*.d.ts"))
        shared = ["feedback.css", "feedback.js"]
        if short in ("diff", "json"):
            shared.extend(["style.css", "editors.js"])
        for filename in shared:
            shutil.copy2(ROOT / "WebTools/shared" / filename, folder / filename)
        if short == "calendar":
            data_root = ROOT / "Sources/CalendarCore/Resources"
            schedules = [json.loads((data_root / f"{year}.json").read_text()) for year in range(2024, 2027)]
            (folder / "data.js").write_text("/* Annual facts from CalendarCore/Resources; generated at build time. */\nwindow.CalendarSchedules=" + json.dumps(schedules, ensure_ascii=False) + ";\n")
            shutil.copy2(data_root / "holiday-cn-LICENSE.txt", folder / "holiday-cn-LICENSE.txt")
        value = {"schemaVersion": 1, "id": "official." + short, "name": name, "runtime": "web", "entry": "index.html", "capabilities": ["clipboard.writeText"], "version": PLUGIN_VERSIONS["official." + short], "hostProtocol": 1, "minimumHostVersion": "0.3.0", "platforms": ["macos"]}
        if short in ("json", "sql"):
            shutil.copy2(ROOT / "WebTools/export-text.js", folder / "export-text.js")
        if short == "json":
            value.update(minimumHostVersion="0.11.37", capabilities=["clipboard.writeText", "file.export"])
        if short == "sql":
            value.update(minimumHostVersion="0.11.37", capabilities=["clipboard.writeText", "file.export", "storage.readText", "storage.writeText"],
                         summary="美化、压缩与净化标准 SQL，定位语法错误。",
                         actions=[{"id": "open", "title": "打开 SQL助手", "input": {}, "output": {"state": "窗口已打开"}, "requiresUI": True, "agentCallable": False}],
                         web={"storageDirectories": ["preferences"], "window": {"width": 1080, "height": 680, "minimumWidth": 720, "minimumHeight": 480, "englishTitle": "SQL Assistant"}})
        if short == "timestamp":
            value.update(minimumHostVersion="0.11.37", preparesClose=False, capabilities=["clipboard.writeText", "settings.read"],
                         summary="时间戳与日期时间双向转换，支持批量处理和时区切换。",
                         actions=[{"id": "open", "title": "打开 Unix时间戳", "input": {}, "output": {"state": "窗口已打开"}, "requiresUI": True, "agentCallable": False}],
                         web={"window": {"width": 880, "height": 616, "minimumWidth": 720, "minimumHeight": 500, "englishTitle": "Unix Timestamp"}})
        if short == "image-workbench":
            value.update(minimumHostVersion="0.11.37", capabilities=["file.export", "settings.open"],
                         summary="本地压缩、裁剪、拼图与批量处理图片。",
                         actions=[{"id": "open", "title": "打开图像处理", "input": {}, "output": {"state": "窗口已打开"}, "requiresUI": True, "agentCallable": False}],
                         web={"window": {"width": 1200, "height": 800, "minimumWidth": 760, "minimumHeight": 600, "englishTitle": "Image Studio"}})
        if short == "wechat-editor":
            value.update(minimumHostVersion="0.11.28", capabilities=["archive.manage", "clipboard.writeRichText", "network.image", "storage.readText", "storage.writeText"],
                         summary="编辑文章、保存原稿与图片，复制到公众号。",
                         actions=[{"id": "open", "title": "打开公众号排版", "input": {}, "output": {"state": "窗口已打开"}, "requiresUI": True, "agentCallable": False}],
                         web={"storageDirectories": ["preferences"], "window": {"width": 1360, "height": 820, "minimumWidth": 760, "minimumHeight": 620, "englishTitle": "WeChat Formatter", "initialHeightFraction": 0.8}})
        if short == "translator":
            value = json.loads((ROOT / "WebTools/translator/manifest.json").read_text())
            value["version"] = PLUGIN_VERSIONS[value["id"]]
        if short == "calendar":
            value.update(minimumHostVersion="0.7.0", capabilities=["network.fetch", "storage.readText", "storage.writeText"],
                         summary="农历阳历、二十四节气、放假调休与节日倒计时。",
                         actions=[{"id": "open", "title": "打开中华日历", "input": {}, "output": {"state": "中华日历窗口已打开"}, "requiresUI": True, "agentCallable": False}],
                         web={"networkResources": ["https://raw.githubusercontent.com/NateScarlet/holiday-cn/master/{year}.json"],
                              "storageDirectories": ["calendar-data"],
                              "window": {"width": 640, "height": 800, "minimumWidth": 640, "minimumHeight": 780,
                                         "englishTitle": "Zhonghua Calendar", "readOnly": True}})
        add_icons(folder, value, short, icons)
        (folder / "manifest.json").write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")


def audit_binaries(build, tree, configuration):
    # Audit all shipped executables and copied Swift libraries, not just the host.
    binaries = {}
    for path in sorted(tree.rglob("*")):
        if not path.is_file():
            continue
        with path.open("rb") as handle:
            if handle.read(4).hex() not in {"feedface", "feedfacf", "cefaedfe", "cffaedfe", "cafebabe", "bebafeca", "cafebabf", "bfbafeca"}:
                continue
        verify_universal(path)
        if configuration == "release" and os.fsencode(ROOT) in path.read_bytes():
            raise RuntimeError(f"Build checkout path embedded in {path.relative_to(build)}")
        versions = run("xcrun", "vtool", "-show-build", str(path), capture_output=True).stdout
        minimums = [line.split()[1] for line in versions.splitlines() if line.strip().startswith("minos ")]
        if len(minimums) != 2 or any(tuple(map(int, value.split("."))) > (15, 0, 0) for value in minimums):
            raise RuntimeError(f"Unexpected deployment target: {path}\n{versions}")
        binaries[str(path.relative_to(build))] = {"architectures": ["arm64", "x86_64"], "minimumSystemVersions": minimums}
    return binaries


def main():
    global HOST_VERSION
    parser = argparse.ArgumentParser()
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--build-dir", type=Path, help="Isolated empty build output directory")
    parser.add_argument("--dist-dir", type=Path, help="Isolated release directory")
    parser.add_argument("--catalog-key", type=Path,
                        help="Publisher Ed25519 private key file (raw 32 bytes)")
    parser.add_argument("--catalog-serial", type=int)
    parser.add_argument("--catalog-public-key", type=Path, help="Trusted Ed25519 public key for an existing COS catalog")
    parser.add_argument("--base-catalog", type=Path, help="Reuse unchanged versions from a verified previous apps/macos/catalog.json")
    parser.add_argument("--market-only", action="store_true", help="Generate independent releases without bundling the host")
    channels = parser.add_mutually_exclusive_group()
    channels.add_argument("--beta-market", action="store_true", help="Ad-hoc Release with the isolated apps/beta COS market")
    channels.add_argument("--cos-market", action="store_true", help="Ad-hoc host using the published apps/macos COS catalog")
    parser.add_argument("--dmg", action="store_true")
    parser.add_argument("--release-tag", default=HOST_VERSION, help="Exact Gitee release tag; defaults to the host version without v")
    parser.add_argument("--configuration", type=str.lower, choices=["debug", "release"], default="release")
    parser.add_argument("--signing-identity", default=os.environ.get("ZBOX_SIGNING_IDENTITY"))
    parser.add_argument("--allow-ad-hoc", action="store_true", help="Allow an unnotarized ad-hoc build; macOS permissions may be lost after rebuilding")
    parser.add_argument("--development-version", help="Override the automatic Debug compatibility version; never changes the release version in source")
    args = parser.parse_args()
    configuration = args.configuration
    if configuration == "debug" and args.development_version is None:
        args.development_version = max(HOST_VERSION, MINIMUM_BUNDLED_HOST_VERSION,
                                       key=lambda value: tuple(map(int, value.split("."))))
    if args.development_version:
        if configuration != "debug" or not re.fullmatch(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", args.development_version):
            parser.error("--development-version requires debug and a valid x.y.z version")
        if args.release_tag == HOST_VERSION:
            args.release_tag = args.development_version
        HOST_VERSION = args.development_version
    if tuple(map(int, HOST_VERSION.split("."))) < tuple(map(int, MINIMUM_BUNDLED_HOST_VERSION.split("."))):
        parser.error(f"官方轻应用需要宿主 ≥ {MINIMUM_BUNDLED_HOST_VERSION}；Debug 默认自动选择兼容版本，显式开发版本不能低于此版本，Release 请按交付规则升级 HOST_VERSION")
    if configuration == "debug" and args.dmg:
        parser.error("--dmg requires --configuration release")
    if args.cos_market:
        if configuration != "release" or not args.allow_ad_hoc or args.market_only:
            parser.error("--cos-market requires an ad-hoc Release host build with --allow-ad-hoc")
        if not args.base_catalog or not args.catalog_public_key or not args.catalog_public_key.is_file():
            parser.error("--cos-market requires --base-catalog and a trusted --catalog-public-key")
        if args.catalog_key or args.catalog_serial is not None:
            parser.error("--cos-market uses the published catalog unchanged; do not supply a signing key or serial")
        if not args.build_dir or not args.dist_dir:
            parser.error("--cos-market requires isolated --build-dir and --dist-dir outputs")
    elif args.catalog_public_key:
        parser.error("--catalog-public-key requires --cos-market")
    if args.beta_market:
        if configuration != "release" or not args.allow_ad_hoc or not args.catalog_key:
            parser.error("--beta-market requires Release, --allow-ad-hoc and an explicit test --catalog-key")
        if not args.build_dir or (not args.market_only and not args.dist_dir):
            parser.error("--beta-market requires isolated --build-dir and --dist-dir outputs")
        if os.environ.get("ZBOX_CATALOG_KEY") and args.catalog_key.resolve() == Path(os.environ["ZBOX_CATALOG_KEY"]).resolve():
            parser.error("Use a dedicated beta key, separate from ZBOX_CATALOG_KEY")
    archive_basename = f"zbox-{HOST_VERSION}-macos-universal" + ("-beta" if args.beta_market else "")
    zip_name = f"{archive_basename}.zip"
    try:
        download_url = release_download_url(HOST_VERSION, zip_name, args.release_tag)
        identity = signing_identity(configuration, args.signing_identity, args.allow_ad_hoc)
    except ValueError as error:
        parser.error(str(error))
    if args.market_only and (not args.build_dir or args.dmg):
        parser.error("--market-only requires an empty --build-dir and cannot be combined with --dmg")
    if identity != "-" and not args.catalog_key and os.environ.get("ZBOX_CATALOG_KEY"):
        args.catalog_key = Path(os.environ["ZBOX_CATALOG_KEY"])
    if (identity != "-" or args.base_catalog) and not args.cos_market and not args.catalog_key:
        parser.error("Provide --catalog-key or ZBOX_CATALOG_KEY for a signed release or incremental catalog")
    channel = "local" if identity == "-" else "production"
    if args.beta_market:
        channel = "beta"
    elif args.cos_market:
        channel = "cos"
    build = args.build_dir.resolve() if args.build_dir else ROOT / ("build-debug" if configuration == "debug" else "build")
    dist = args.dist_dir.resolve() if args.dist_dir else ROOT / "dist"
    if args.build_dir and build.exists() and any(build.iterdir()):
        parser.error("Choose an empty --build-dir")
    if configuration == "release" and not args.market_only and dist.exists() and any(dist.iterdir()):
        parser.error("Choose a fresh --dist-dir to preserve the previous distribution and immutable market packages")
    if build.resolve() in dist.resolve().parents or build.resolve() == dist.resolve():
        parser.error("--dist-dir cannot be inside --build-dir")
    if args.catalog_key and (not args.catalog_key.is_file() or build.resolve() in args.catalog_key.resolve().parents
                             or dist.resolve() in args.catalog_key.resolve().parents):
        parser.error("Keep the catalog signing key outside build and distribution directories")
    if args.base_catalog and build.resolve() in args.base_catalog.resolve().parents:
        parser.error("Keep the previous market outside --build-dir")
    if not args.skip_build:
        run("swift", "build", "-c", configuration, "--arch", "arm64", "--arch", "x86_64")
    # Reject stale single-architecture output, including when --skip-build is used.
    for name in ["zBox", "ScreenshotPlugin", "RecordingPlugin", "ColorPickerPlugin",
                 "PinPlugin", "UtilityPlugin", "WebContainer", "ZBoxUpdater", "NativeProbe", "PromptLibraryPlugin", "HotNewsPlugin", "CalendarPlugin", "AudioRecorderPlugin", "HabitReminderPlugin", "InputSourcePlugin", "NotesExportPlugin", "NetworkAssistantPlugin", "ComputerInfoPlugin"]:
        verify_universal(ROOT / ".build" / configuration / name)
    if build.exists() and not args.build_dir:
        shutil.rmtree(build)
    build.mkdir(parents=True, exist_ok=True)
    if configuration == "release":
        optimize_icons(build)
    if args.cos_market:
        catalog = market.stage_published(build, PLUGIN_VERSIONS, args.base_catalog, args.catalog_public_key)
    else:
        serial = int(time.time()) if args.catalog_serial is None else args.catalog_serial
        catalog = market.assemble(build, PLUGIN_VERSIONS,
                                  lambda ids: stage_plugins(build, configuration, identity, ids),
                                  private_key=args.catalog_key, serial=serial, base_catalog=args.base_catalog,
                                  beta=args.beta_market)
    apps = market.market_root(build, args.beta_market)
    if args.cos_market:
        use_published_icons(build, apps, catalog)
    staged = build / "Development/Bundled"
    if args.base_catalog and not args.market_only:
        # Keep integration probes and binary audits complete even with a partial rebuild.
        for release in catalog["releases"]:
            info = release["manifest"]
            folder = staged / info["id"]
            if not folder.exists():
                archive = apps / market.package_path(info)
                run("ditto", "-x", "-k", str(archive), str(folder))
    binaries = audit_binaries(build, staged, configuration)
    if args.market_only:
        print(json.dumps({"market": str(apps), "serial": catalog["serial"], "versions": PLUGIN_VERSIONS}, indent=2))
        return
    app_icon(ART / "brand/app-icon-ai.png", build / "AppIcon.icns", optimize=configuration == "release")
    host = bundle("zBox", "ZBox Beta" if args.beta_market else "zBox", "com.zhida.prototype.host", build, build,
                  configuration, market_channel=channel)
    embedded = host / "Contents/Resources/Market"
    embedded.mkdir()
    shutil.copy2(build / "public.key", embedded)
    shutil.copy2(apps / "macos/catalog.json", embedded)
    licenses = host / "Contents/Resources/Licenses"
    shutil.copy2(ROOT / "LICENSE", licenses / "zbox-LICENSE.txt")
    shutil.copy2(ROOT / "THIRD_PARTY_NOTICES.md", licenses)
    for license_path in (
        "Sources/CalendarCore/Resources/lunar-swift-LICENSE.txt",
        "Sources/CalendarCore/Resources/holiday-cn-LICENSE.txt",
        "WebTools/calendar/vendor/lunar-LICENSE.txt",
        "WebTools/translator/vendor/LICENSE.crypto-js",
        "WebTools/wechat-editor/vendor/huasheng-LICENSE.txt",
        "WebTools/wechat-editor/vendor/markdown-it-LICENSE.txt",
        "WebTools/wechat-editor/vendor/turndown-LICENSE.txt",
        "WebTools/wechat-editor/vendor/highlight-LICENSE.txt",
        "WebTools/sql/vendor/sqlparser-LICENSE.txt",
        "WebTools/image-workbench/vendor/J-SQUASH-LICENSE.txt",
        "WebTools/image-workbench/vendor/LIBWEBP-LICENSE.txt",
        "WebTools/image-workbench/vendor/LIBWEBP-PATENTS.txt",
    ):
        shutil.copy2(ROOT / license_path, licenses)
    shutil.copytree(ROOT / "licenses/markdown-it", licenses / "markdown-it")
    components = host / "Contents/Resources/Components"
    components.mkdir()
    sign(bundle("WebContainer", "WebContainer", "com.zhida.prototype.web-container", components, build, configuration), configuration, identity)
    helper = host / "Contents/Helpers/ZBoxUpdater"
    helper.parent.mkdir()
    shutil.copy2(ROOT / ".build" / configuration / "ZBoxUpdater", helper)
    if configuration == "release":
        run("strip", "-S", "-x", str(helper))
    run("codesign", "--force", "--sign", identity, "--options", "runtime", "--timestamp=none" if identity == "-" else "--timestamp", str(helper))
    sign(host, configuration, identity)
    binaries.update(audit_binaries(build, host, configuration))
    development = build / "Development"
    native = development / "dev.native"
    native.mkdir(parents=True)
    app = bundle("NativeProbe", "NativeProbe", "com.zbox.tests.native-probe", native, build, configuration)
    sign(app, configuration, identity)
    (native / "manifest.json").write_text(json.dumps(manifest("dev.native", "独立原生测试轻应用", "NativeProbe.app/Contents/MacOS/zbox-native-probe", []), ensure_ascii=False, indent=2) + "\n")
    web = bundle("WebContainer", "WebContainer", "com.zhida.prototype.web-container", development, build, configuration)
    sign(web, configuration, identity)
    if configuration == "debug":
        symbols = build / "zBox.app.dSYM"
        run("xcrun", "dsymutil", str(host / "Contents/MacOS/zbox-host"), "-o", str(symbols))
        print(json.dumps({"configuration": "debug", "app": str(host), "symbols": str(symbols)}, indent=2))
        return
    dist.mkdir(parents=True, exist_ok=True)
    shutil.copytree(build / "apps", dist / "apps")
    zip_path = dist / zip_name
    run("ditto", "-c", "-k", "--norsrc", "--noextattr", "--keepParent", "--zlibCompressionLevel", "9", str(host), str(zip_path))
    if args.dmg:
        stage = build / "DMG"
        stage.mkdir()
        run("ditto", "--norsrc", "--noextattr", str(host), str(stage / host.name))
        (stage / "Applications").symlink_to("/Applications", target_is_directory=True)
        dmg = dist / f"{archive_basename}.dmg"
        # LZMA images require macOS 10.15+, below our macOS 15 deployment target.
        # Convert a read-only image to avoid unused space reserved by direct compressed creation.
        with tempfile.TemporaryDirectory(prefix="zbox-dmg-", dir=build) as temporary:
            image = Path(temporary) / "uncompressed.dmg"
            run("hdiutil", "create", "-volname", "ZBox", "-srcfolder", str(stage), "-format", "UDRO", str(image))
            run("hdiutil", "convert", str(image), "-ov", "-format", "ULMO", "-o", str(dmg))
        shutil.rmtree(stage)
    binary = host / "Contents/MacOS/zbox-host"
    metadata = {
        "version": HOST_VERSION, "target": "universal-apple-macosx15.0", "architectures": ["arm64", "x86_64"], "minimumSystemVersion": "15.0", "optimization": "SwiftPM Release (-O), strip -S -x",
        "signature": "ad-hoc, hardened runtime; not notarized" if identity == "-" else "Developer ID Application, hardened runtime; notarization required separately",
        "archiveCompression": {"zip": "deflate level 9", "dmg": "ULMO (LZMA)" if args.dmg else None},
        "signingIdentity": identity,
        "swift": run("swift", "--version", capture_output=True).stdout.strip(),
        "xcode": run("xcodebuild", "-version", capture_output=True).stdout.strip(),
        "hostSHA256": hashlib.sha256(binary.read_bytes()).hexdigest(),
        "archiveSHA256": hashlib.sha256(zip_path.read_bytes()).hexdigest(),
        "archiveBytes": zip_path.stat().st_size,
        "defaultBundleBytes": sum(p.stat().st_size for p in host.rglob("*") if p.is_file()),
        "developmentBytes": sum(p.stat().st_size for p in development.rglob("*") if p.is_file()),
        "binaries": binaries,
        "market": {"channel": channel,
                   "serial": catalog["serial"], "pluginVersions": PLUGIN_VERSIONS,
                   "packageBytes": sum(entry["bytes"] for entry in catalog["releases"])},
        "dependencies": {},
    }
    for path in build.rglob("Contents/MacOS/*"):
        if path.is_file():
            metadata["dependencies"][str(path.relative_to(build))] = run("otool", "-L", str(path), capture_output=True).stdout.splitlines()[1:]
    (dist / "build-metadata.json").write_text(json.dumps(metadata, ensure_ascii=False, indent=2) + "\n")
    update = {"version": metadata["version"], "platform": "macos-universal", "minimumSystemVersion": "15.0.0",
              "url": download_url,
              "sha256": metadata["archiveSHA256"], "bytes": metadata["archiveBytes"]}
    if not args.beta_market:
        (dist / "zbox-update.json").write_text(json.dumps(update, ensure_ascii=False, indent=2) + "\n")
    if args.cos_market:
        signing_note = ("- 使用 ad-hoc 签名，未经 Apple 公证。macOS 可能阻止首次打开，升级后可能需要重新授权。\n"
                        f"- 轻应用通过[腾讯云 COS 签名目录]({market.COS}/macos/catalog.json)按需安装和更新。\n")
    elif identity == "-":
        signing_note = "- 签名：ad-hoc，仅限本地测试；升级可能使已有系统授权失效，不可用于正式发布。\n"
    else:
        signing_note = "- 签名：Developer ID Application；发布前仍须完成 Apple 公证及 Gatekeeper 验收。\n"
    notes = ("# zbox " + metadata["version"] + " · macOS Universal\n\n"
             "- 适用：Intel（x86_64）和 Apple 芯片（arm64），同一安装包原生运行。\n"
             "- 最低系统：macOS 15.0；部署目标覆盖 macOS 15 和 macOS 26，旧于 15 的系统不支持。\n"
             "- 安装：下载 DMG，打开后将 zbox 拖入 Applications；ZIP 为相同应用及自动升级用包。\n"
             + signing_note
             + "- 验证范围：包内所有程序双架构及最低系统版本已检查；Intel 真机和 macOS 15 真机仍需验证。\n"
             + "- Gitee 发行标签必须为：" + args.release_tag + "（与更新清单下载地址一致）。\n"
             "- 仅识别 arm64 更新清单的旧开发版需手动安装本包。\n"
             "- 自动升级：发布时一并上传 zbox-update.json 附件，并核对其中的 ZIP 下载地址；发布后须验证匿名下载。\n")
    if args.beta_market:
        notes = (f"# zbox {HOST_VERSION} · Release Beta\n\n"
                 "仅供本机测试。使用 ad-hoc 签名，未经公证。请从独立目录启动，避免覆盖日常使用的宿主。\n\n"
                 f"轻应用目录为 {market.BETA_COS}/macos/catalog.json。宿主不接收正式版更新。\n")
    (dist / "release-notes.md").write_text(notes)
    artifacts = [zip_path] + ([dmg] if args.dmg else [])
    if not args.beta_market:
        artifacts.append(dist / "zbox-update.json")
    (dist / "SHA256SUMS.txt").write_text("".join(hashlib.sha256(path.read_bytes()).hexdigest() + "  " + path.name + "\n" for path in artifacts))
    print(json.dumps({k: v for k, v in metadata.items() if k != "dependencies"}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
