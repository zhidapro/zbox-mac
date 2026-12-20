import AppKit
import UniformTypeIdentifiers
import ToolboxCore
import ToolboxUI

extension HostWindow {
    func timestampSettings(to base: NSStackView) {
        let id = "official.timestamp", settings = readToolSettings(id)
        let common = [
            (t("跟随系统", "System"), "local"), ("UTC", "UTC"),
            (t("上海", "Shanghai"), "Asia/Shanghai"), (t("香港", "Hong Kong"), "Asia/Hong_Kong"),
            (t("台北", "Taipei"), "Asia/Taipei"), (t("东京", "Tokyo"), "Asia/Tokyo"),
            (t("新加坡", "Singapore"), "Asia/Singapore"), (t("纽约", "New York"), "America/New_York"),
            (t("洛杉矶", "Los Angeles"), "America/Los_Angeles"), (t("伦敦", "London"), "Europe/London"),
            (t("巴黎", "Paris"), "Europe/Paris"), (t("悉尼", "Sydney"), "Australia/Sydney")
        ]
        let pinned = Set(common.map { $0.1 })
        let other = TimeZone.knownTimeZoneIdentifiers.filter { !pinned.contains($0) }.map { identifier in
            (String(identifier.split(separator: "/").last ?? "").replacingOccurrences(of: "_", with: " "), identifier)
        }.sorted { $0.0 < $1.0 }
        let zones = common + other
        let selected = zones.first { $0.1 == settings["timeZone"] }?.1 ?? "local"
        let zoneTitle = t("默认时区", "Default time zone")
        let zone = Popup(zones, selected: selected) { [weak self] in
            self?.saveToolSetting(id, key: "timeZone", value: $0)
        }
        zone.identifier = NSUserInterfaceItemIdentifier("timestamp.timeZone")
        zone.setAccessibilityLabel(zoneTitle)
        for (item, choice) in zip(zone.itemArray, zones) { item.toolTip = choice.1 == "local" ? TimeZone.current.identifier : choice.1 }
        let identifier = selected == "local" ? TimeZone.current.identifier : selected
        let unitTitle = t("默认单位", "Default unit")
        let unit = Popup([(t("秒 (s)", "Seconds"), "s"), (t("毫秒 (ms)", "Milliseconds"), "ms")], selected: settings["unit"] ?? "s") { [weak self] in
            self?.saveToolSetting(id, key: "unit", value: $0)
        }
        unit.identifier = NSUserInterfaceItemIdentifier("timestamp.unit")
        unit.setAccessibilityLabel(unitTitle)
        pluginRows(t("基础设置", "Basic settings"), [
            (zoneTitle, t("下次打开窗口时使用", "New windows use") + " " + identifier, zone),
            (unitTitle, t("下次打开窗口时生效。粘贴 10 位或 13 位时间戳时自动识别单位。", "Applies to new windows. Pasted 10- and 13-digit timestamps are detected automatically."), unit)
        ], to: base)
    }

    func networkAssistantSettings(to base: NSStackView) {
        let id = "official.network-assistant", settings = readToolSettings(id)
        let autoTitle = t("打开时自动检测网络概览", "Check network overview on open")
        let auto = toggle(settings["autoCheck"] == "true") { [weak self] in
            self?.saveToolSetting(id, key: "autoCheck", value: String($0))
        }
        auto.identifier = NSUserInterfaceItemIdentifier("network-assistant.autoCheck")
        auto.setAccessibilityLabel(autoTitle)
        let hideTitle = t("默认隐藏 IP", "Hide IP addresses by default")
        let hide = toggle(settings["hideIP"] == "true") { [weak self] in
            self?.saveToolSetting(id, key: "hideIP", value: String($0))
        }
        hide.identifier = NSUserInterfaceItemIdentifier("network-assistant.hideIP")
        hide.setAccessibilityLabel(hideTitle)
        let timeoutTitle = t("请求超时", "Request timeout")
        let seconds = ["3", "5", "10", "15"]
        let selected = settings["timeout"].flatMap { seconds.contains($0) ? $0 : nil } ?? "5"
        let timeout = Popup(seconds.map { (t("\($0) 秒", "\($0) seconds"), $0) }, selected: selected) { [weak self] in
            self?.saveToolSetting(id, key: "timeout", value: $0)
        }
        timeout.identifier = NSUserInterfaceItemIdentifier("network-assistant.timeout")
        timeout.setAccessibilityLabel(timeoutTitle)
        pluginRows(t("基础设置", "Basic settings"), [
            (autoTitle, t("新开窗口时读取本机 IP、查询公网 IPv4 并测试连通性。网站分流始终手动启动。", "Read the local IP, check public IPv4 and test connectivity in new windows. Website checks on the split routing tab always start manually."), auto),
            (hideTitle, t("新开窗口时遮挡 IP 地址，复制报告时也会隐藏。", "Mask IP addresses in new windows and copied reports."), hide),
            (timeoutTitle, t("超过设定时间后，可单独重试失败的项目。", "You can retry individual checks that time out."), timeout)
        ], to: base)
        let privacy = t("检测时会访问第三方服务，查询归属地时会将公网 IP 发给 IP.SB。关闭窗口后清除本次检测结果。", "Checks contact third-party services. Location lookups send the public IP to IP.SB. Closing the window clears the results.")
        if matches(privacy) { add(label(privacy, size: 12, secondary: true), to: base) }
    }

    func notesExportSettings(to base: NSStackView) {
        let id = "official.notes-export"
        let reminder = toggle(readToolSettings(id)["confirmBeforeClosing"] == "true") { [weak self] in
            self?.saveToolSetting(id, key: "confirmBeforeClosing", value: String($0))
        }
        reminder.setAccessibilityLabel(t("关闭前提醒", "Confirm before closing"))
        pluginRows(t("关闭提醒", "Close confirmation"), [(t("关闭前提醒", "Confirm before closing"), t("导出途中关闭时询问是否停止。已导出的文件会保留。", "Ask before stopping an export when closing. Completed files are kept."), reminder)], to: base)
        pluginRows(t("使用方式", "Usage"), [(t("打开导出备忘录", "Open Export Notes"), t("选择文件夹、格式和保存位置，手动导出。", "Choose folders, format and a destination, then export."), ActionButton(t("打开", "Open"), primary: true) { [weak self] in self?.host.openTool("official.notes-export") })], to: base)
        pluginRows(t("系统权限", "System permissions"), [
            (t("备忘录自动化", "Notes automation"), t("读取备忘录时按需请求；拒绝后可在系统设置的自动化中调整。", "Requested when needed; manage access in System Settings under Automation."), badge(t("按需授权", "As needed"), neutral: true)),
            (t("备忘录数据访问", "Notes data access"), t("读取时按需请求访问；若系统拒绝，可在系统设置中手动授予完全磁盘访问权限。", "Requested when needed; if access is denied, Full Disk Access can be granted in System Settings."), badge(t("按需授权", "As needed"), neutral: true))
        ], to: base)
    }
    func businessSettings(_ id: String, to base: NSStackView) {
        let description: String
        switch id {
        case "official.switch": description = t("为每个应用配置独立快捷键；应用未运行时启动，已运行时请求激活最近窗口。", "Assign a shortcut to each app. Launch apps or activate their recent window.")
        case "official.layout": description = t("启用后悬停窗口左上角绿色按钮，选择半屏、四角、最大化或恢复。支持 13 个动作；系统全屏窗口须先退出全屏。", "After enabling, hover over a window’s green button for halves, quarters, maximize and restore. 13 actions; exit system full screen first.")
        case "official.clipboard": description = t("开启采集后记录文本、图片及文件引用；停用轻应用会停止采集。", "After collection is enabled, clipboard history saves text, images, and file references. Disabling the light app stops collection.")
        case "official.reply": description = t("本机保存纯文本短语和分组；填入后由你手动发送。", "Save text phrases and groups locally. Send manually after pasting.")
        case "official.calendar": description = t("查看农历阳历、二十四节气、中国放假调休和精选国外节日。按北京时间显示，支持节日与中国假期倒计时；内置 2024–2026 年调休数据，打开中华日历后每日自动检查当年与次年安排，离线使用已有数据。", "View solar and lunar dates, solar terms, Chinese holidays and selected international festivals in China Standard Time. Includes festival and Chinese holiday countdowns. Includes 2024–2026 schedules; checks current and next-year schedules daily while open and keeps cached data for offline use.")
        case "official.image-workbench": description = t("在本机处理图片并导出新文件，不修改原图。", "Process images locally and export copies without modifying originals.")
        case "official.wechat-editor": description = t("编辑 Markdown 并预览公众号排版；原稿、图片和排版版本保存在你选择的目录。", "Edit Markdown and preview WeChat formatting; originals, images and versions are stored in your chosen folder.")
        case "official.diff": description = t("行差异、行内高亮、跳转和忽略空白；输入仅保留在当前会话。", "Line and inline differences, navigation and whitespace options. Session-only inputs.")
        default: description = t("标准 JSON 格式化、压缩、高亮和折叠；保留数值精度、键顺序和重复键。", "Format, minify, highlight and fold standard JSON. Preserve numbers, key order and duplicate keys.")
        }
        let openTitle = id == "official.reply" ? t("打开快捷调用", "Open quick replies") : t("打开", "Open")
        let open = ActionButton(openTitle, primary: true) { [weak self] in self?.host.openTool(id) }
        if id == "official.reply", host.runtime.states[id]?.enabled != true {
            open.isEnabled = false
            open.tone = .standard
        }
        let usage: NSView = id == "official.switch" ? label(t("应用独立快捷键", "Per-app shortcuts"), size: 12, secondary: true) : open
        pluginRows(t("使用方式", "Usage"), [(t("使用方式", "Usage"), description, usage)], to: base)
        if id == "official.layout" {
            pluginRows(t("绿色按钮菜单", "Green button menu"), [
                (t("悬停显示排列菜单", "Show layout menu on hover"), t("启用轻应用时自动开启；首次安装需手动开启。按住 ⌘ 使用系统菜单，移出菜单或按 Esc 关闭。需要辅助功能权限。", "Turns on when enabling the tool; enable manually after first install. Hold ⌘ for the system menu. Move away or press Esc to dismiss. Requires Accessibility."), toggle(readToolSettings(id)["hoverEnabled"] == "true") { [weak self] in self?.saveToolSetting(id, key: "hoverEnabled", value: String($0)) })
            ], to: base)
        }
        if id == "official.clipboard" {
            let settings = readToolSettings(id)
            func option(_ key: String, _ choices: [(String, String)], _ fallback: String) -> NSView {
                let control = Popup(choices, selected: settings[key] ?? fallback) { [weak self] value in self?.saveToolSetting(id, key: key, value: value) }
                control.identifier = NSUserInterfaceItemIdentifier("clipboard." + key)
                return control
            }
            pluginRows(t("面板尺寸", "Panel size"), [
                (t("窗口宽度", "Panel width"), t("按屏幕可用宽度调整。拖动面板后会记住位置。", "Set the width relative to the display. The panel remembers where you move it."), option("panelWidth", [("60%", "60"), ("75%", "75"), ("90%", "90"), (t("铺满（默认）", "Full width (default)"), "100")], "100")),
                (t("窗口高度", "Panel height"), t("调整卡片展示空间，修改后立即生效。", "Adjust the card area. Changes apply immediately."), option("panelHeight", [(t("紧凑 · 300", "Compact · 300"), "300"), (t("标准 · 356", "Standard · 356"), "356"), (t("宽松 · 440", "Roomy · 440"), "440"), (t("加高 · 520", "Tall · 520"), "520")], "356"))
            ], to: base)
            pluginRows(t("历史保留", "Retention"), [
                (t("保留天数", "Retention days"), t("超期自动删除历史，不删除引用的原文件。", "Expired history is removed; original files are retained."), option("days", [("1", "1"), ("7", "7"), ("30", "30"), ("90", "90"), ("365", "365")], "30")),
                (t("最多记录", "Record limit"), t("超限时清理最旧记录。", "Remove oldest entries above the limit."), option("count", [("100", "100"), ("500", "500"), ("1000", "1000"), ("5000", "5000")], "1000")),
                (t("图片缓存上限", "Image cache limit"), t("只清理历史图片缓存。", "Only cached clipboard images are removed."), option("imageMB", [("64 MB", "64"), ("128 MB", "128"), ("512 MB", "512"), ("1024 MB", "1024")], "512"))
            ], to: base)
        }
        if id == "official.json" {
            pluginRows(t("编辑器", "Editor"), [(t("默认缩进", "Default indentation"), t("应用到当前及新打开的 JSON 编辑器。", "Applied to current and future JSON editor sessions."), Popup([(t("2空格", "2 spaces"), "2"), (t("4空格", "4 spaces"), "4"), (t("制表符", "Tab"), "tab")], selected: host.preferences.jsonIndent ?? "2") { [weak self] in self?.host.preferences.jsonIndent = $0; self?.host.savePreferences() })], to: base)
        }
        if id == "official.reply" {
            pluginRows(t("系统权限", "System permissions"), [(t("辅助功能", "Accessibility"), t("通过快捷键打开后，向原输入框粘贴短语需要此权限。复制短语随时可用。", "Required to paste into the original field after opening with a shortcut. Copy is always available."), ActionButton(t("打开系统设置", "System Settings")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) })], to: base)
        } else if ["official.switch", "official.layout", "official.clipboard"].contains(id) {
            pluginRows(t("系统权限", "System permissions"), [(t("辅助功能", "Accessibility"), t("窗口排列、最小化恢复和回填原窗口需要系统授权；拒绝后仍可复制。", "Required for arranging, restoring minimized windows and pasting to a target. Copy remains available."), ActionButton(t("打开系统设置", "System Settings")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) })], to: base)
        }
    }
    func applicationIcon(_ path: String) -> NSView {
        let image = NSImageView(); image.image = NSWorkspace.shared.icon(forFile: path); image.imageScaling = .scaleProportionallyUpOrDown
        image.widthAnchor.constraint(equalToConstant: 28).isActive = true; image.heightAnchor.constraint(equalToConstant: 28).isActive = true; return image
    }
    func addSwitchApp() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.applicationBundle]; panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true; panel.canChooseFiles = true; panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = t("添加应用", "Add apps")
        panel.message = t("按住 ⌘ 或 Shift 可一次选择多个应用。", "Hold ⌘ or Shift to select multiple apps.")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else { continue }
            if host.preferences.appPaths == nil { host.preferences.appPaths = [:] }
            host.preferences.appPaths?["official.switch:" + bundleID] = url.path
        }
        host.savePreferences(); render()
    }
    func readToolSettings(_ id: String) -> [String: String] {
        (try? PluginSettingsFile(root: host.runtime.businessRoot(id)).values) ?? [:]
    }
    func saveToolSetting(_ id: String, key: String, value: String) {
        do {
            try host.runtime.patchSettings(id, changes: [key: value])
            if id == "official.layout" { host.synchronizeLayoutHover() }
            host.runtime.deferredBackgroundStarts.remove(id)
            host.runtime.restoreBackgroundApps()
            render()
        } catch { _ = presentReminder(title: t("设置保存失败", "Could not save settings"), message: t("请检查磁盘空间与文件权限后重试。", "Check disk space and file permissions, then retry."), primary: t("返回", "Back")) }
    }
}
