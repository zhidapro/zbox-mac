import AppKit
import ToolboxCore
import ToolboxUI

struct LocalCapability {
    let keys: Set<String>
    let title: String
    let reason: String
    let scope: String
    let icon: String
    let toggleable: Bool
}

/// Only the host renders fields. Text and number edits commit on Return or focus loss.
private final class LocalPreferenceField: NSTextField, NSTextFieldDelegate {
    private let save: (String) -> Bool
    private var saved: String

    init(_ value: String, integer: Bool, save: @escaping (String) -> Bool) {
        saved = value
        self.save = save
        super.init(frame: .zero)
        stringValue = value
        delegate = self
        bezelStyle = .roundedBezel
        font = .systemFont(ofSize: 13)
        controlSize = .large
        usesSingleLineMode = true
        widthAnchor.constraint(equalToConstant: integer ? 125 : 206).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard stringValue != saved else { return }
        if save(stringValue) { saved = stringValue }
        else { stringValue = saved }
    }
}

extension HostWindow {
    var capabilityTitles: [String: String] {
        ["storage.readText": t("读取本地草稿", "Read local drafts"),
         "storage.writeText": t("保存本地草稿", "Save local drafts"),
         "clipboard.writeText": t("写入剪贴板", "Write to clipboard"),
         "file.export": t("导出单个文件", "Export one file"),
         "settings.read": t("读取应用设置", "Read app settings"),
         "settings.open": t("打开应用设置", "Open app settings"),
         "clipboard.readText": t("读取剪贴板", "Read clipboard"),
         "clipboard.writeRichText": t("复制富文本", "Copy formatted text"),
         "archive.manage": t("管理归档", "Manage archives"),
         "network.image": t("获取网络图片", "Fetch online images"),
         "network.fetch": t("获取网络资源", "Fetch online resources"),
         "network.request": t("访问网络", "Network requests")]
    }

    func localCapabilities(_ app: Manifest, grants: Set<String>? = nil) -> [LocalCapability] {
        let names = capabilityTitles
        let web = app.runtime == "web"
        let keys = Set(app.capabilities)
        let purposes = app.localizedPurposes(localLanguage)
        var result: [LocalCapability] = []
        func append(_ requested: Set<String>, _ icon: String, _ scope: String, _ explanation: String = "") {
            let selected = keys.intersection(requested)
            guard let first = selected.sorted().first else { return }
            let title = selected.count > 1 ? t("读写本地草稿", "Read and save drafts") : names[first] ?? first
            var descriptions: [String] = []
            if !explanation.isEmpty { descriptions.append(explanation) }
            var seen = Set<String>()
            for key in selected.sorted() {
                if let reason = purposes[key], seen.insert(reason).inserted {
                    descriptions.append(t("开发者说明 · ", "Developer · ") + reason)
                }
            }
            result.append(LocalCapability(keys: selected, title: title, reason: descriptions.joined(separator: "\n"),
                                          scope: scope, icon: icon, toggleable: web && selected.isSubset(of: WebResource.capabilities)))
        }
        if web {
            let folders = (app.web?.storageDirectories ?? []).joined(separator: "、")
            let local = t("仅限本应用", "This app only")
            let description = t("允许的目录", "Allowed folders") + " · " + folders
            let storage: Set<String> = ["storage.readText", "storage.writeText"]
            // An update may add a second storage capability without granting it. Keep the earlier grant visible.
            if let grants, keys.isSuperset(of: storage), storage.intersection(grants).count == 1 {
                for key in storage.sorted() { append([key], "folder", local, description) }
            } else { append(storage, "folder", local, description) }
            append(["clipboard.writeText"], "copy", t("仅在主动操作时", "User action only"))
            append(["file.export"], "download", t("每次确认", "Confirm each time"),
                   t("每次导出由你选择保存位置。", "Choose a destination for each export."))
            append(["settings.read"], "settings", local)
            append(["settings.open"], "settings", t("仅在主动操作时", "User action only"))
        }
        let unsupported = web ? keys.subtracting(WebResource.capabilities) : keys
        for key in unsupported.sorted() {
            let endpoints: [String]
            switch key {
            case "network.request":
                let model = app.web?.userConfiguredModels == true
                    ? [t("自配模型已暂停。旧配置保留在本机。", "Custom models are unavailable. Existing preferences are retained locally.")] : []
                endpoints = model + (app.web?.requestEndpoints?.map { $0.method + " " + $0.url } ?? [])
            case "network.fetch": endpoints = app.web?.networkResources ?? []
            default: endpoints = []
            }
            append([key], web ? "shield" : "info", web ? t("不可用", "Unavailable") : t("开发者声明", "Declared by developer"),
                   endpoints.joined(separator: "\n"))
        }
        return result
    }

    private func localPreference(_ field: WebSetting, app: Manifest, stored: [String: String]) -> NSView {
        let id = app.id
        let value = stored[field.storageKey].flatMap { field.accepts($0) ? $0 : nil } ?? field.defaultValue
        let save: (String) -> Bool = { [weak self] value in
            guard let self else { return false }
            guard field.accepts(value) else {
                let hint: String
                if let min = field.minimum, let max = field.maximum {
                    hint = t("请输入 \(min) 至 \(max) 之间的整数。", "Enter an integer from \(min) to \(max).")
                } else { hint = t("请将文字限制在 1024 字节内。", "Use no more than 1,024 bytes of text.") }
                _ = presentReminder(title: t("设置值无效", "Invalid setting"), message: hint, primary: t("返回", "Back"))
                return false
            }
            do {
                guard host.runtime.manifests[id]?.version == app.version, !host.runtime.changingPackages.contains(id) else { throw WireError.invalid }
                try host.runtime.patchSettings(id, changes: [field.storageKey: value])
                refreshLocalData?()
                return true
            } catch {
                _ = presentReminder(title: t("设置未保存", "Setting not saved"), message: error.localizedDescription, primary: t("返回", "Back"))
                return false
            }
        }
        let control: NSView
        switch field.type {
        case "boolean": control = Toggle(value == "true") { [weak self] in if !save(String($0)) { self?.render() } }
        case "enum": control = Popup((field.options ?? []).map { ($0, $0) }, selected: value) { [weak self] in if !save($0) { self?.render() } }
        default: control = LocalPreferenceField(value, integer: field.type == "integer", save: save)
        }
        control.identifier = NSUserInterfaceItemIdentifier("local.preference." + field.key)
        return control
    }

    func localSettings(_ app: Manifest) {
        guard let target = settingsBody, let state = host.runtime.states[app.id] else { return }
        let id = app.id, name = marketName(id), web = app.runtime == "web"
        let busy = host.runtime.changingPackages.contains(id)
        let legacy = host.runtime.needsLocalAdoption(id)
        let stored = readToolSettings(id)
        let basic = t("基础设置", "Basic settings")
        let reminders = t("应用提醒", "App reminders")
        let permissions = t("系统权限", "System permissions")
        let appearance = t("外观界面", "Appearance")
        let data = t("应用数据", "App data")
        let keyboard = t("应用快捷键", "App shortcuts")
        typealias Row = (String, String, NSView)
        func appendRows(_ rows: [Row], heading: String? = nil, group: String) {
            let filtered = rows.filter { matches([group, heading ?? "", $0.0, $0.1].joined(separator: " ")) }
            guard !filtered.isEmpty else { return }
            let base = pluginGroup(group)
            if let heading { base.addArrangedSubview(label(heading, size: 13, weight: .semibold)) }
            add(rowGroup(filtered), to: base)
        }
        let title = t("启用轻应用", "Enable light app")
        let status = t("停用后释放快捷键，保留已保存的设置和草稿。", "Disabling releases shortcuts and keeps settings and drafts.")
        if matches(basic + title + status) {
            let enabled = Toggle(state.enabled) { [weak self] in self?.changeAvailability(id, enabled: $0) }
            enabled.setAccessibilityLabel(title)
            enabled.isEnabled = !busy
            enabled.identifier = NSUserInterfaceItemIdentifier("local.enabled")
            let toggle = stack([pluginStatusBadge(id), enabled], vertical: false, spacing: 12)
            let panel = Surface(Style.canvas, radius: 8)
            let layout = row(title, status, toggle)
            layout.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(layout)
            NSLayoutConstraint.activate([
                layout.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 19),
                layout.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -19),
                layout.topAnchor.constraint(equalTo: panel.topAnchor, constant: 5),
                layout.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -5)
            ])
            add(panel, to: pluginGroup(basic))
        }
        if let failure = host.runtime.failures[id], matches(basic + failure) { add(localBanner(failure), to: pluginGroup(basic)) }
        if legacy {
            let button = marketButton(t("确认沿用", "Review"), key: "local.adopt") { [weak self] in self?.confirmLocalAdoption(id, openAfter: false) }
            appendRows([(t("旧版本地安装", "Legacy app"), t("核对轻应用来源后可继续使用。", "Review the source before using this app."), button)], group: basic)
        }
        var fields: [String: [Row]] = [:]
        if web && app.schemaVersion == 3 {
            for field in app.localizedWebSettings(localLanguage) {
                let group = field.group == "appearance" ? appearance : field.group == "reminders" ? reminders : basic
                let control = localPreference(field, app: app, stored: stored)
                (control as? NSControl)?.isEnabled = !busy
                fields[group, default: []].append((field.title, field.description ?? "", control))
            }
        }
        if web, app.preparesClose != false, app.web?.window?.readOnly != true {
            let title = t("关闭前提醒", "Confirm before closing")
            let shouldConfirm = (stored["confirmBeforeClosing"] ?? (app.schemaVersion == 3 ? "true" : "false")) == "true"
            let confirm = Toggle(shouldConfirm) { [weak self] value in
                self?.saveToolSetting(id, key: "confirmBeforeClosing", value: String(value))
            }
            confirm.setAccessibilityLabel(title)
            confirm.isEnabled = !busy
            fields[reminders, default: []].append((title, t("有未保存的修改时，关闭前先询问。", "Ask before closing with unsaved changes."), confirm))
        }
        for group in [basic, reminders, appearance] { appendRows(fields[group] ?? [], group: group) }
        let details = marketButton(t("版本管理", "Versions"), key: "local.versions") { [weak self] in self?.navigate("details:" + id) }
        let open = marketButton(t("打开", "Open"), key: "local.open", tone: .standard, height: 30) { [weak self] in self?.host.launchHomeTool(id) }
        open.isEnabled = state.enabled && !busy
        let kind = web ? t("Web 轻应用", "Web light app") : t("原生轻应用", "Native light app")
        let bounds = app.hostRange()
        let range = "ZBox ≥ " + (bounds.minimum ?? "0.1.0") + (bounds.maximum.map { " · ≤ " + $0 } ?? "")
        let info = t("本地导入", "Local import") + " · " + kind + " · " + range + "\n" + id
        appendRows([(name + " " + (app.version ?? ""), info, stack([details, open], vertical: false, spacing: 12))],
                   heading: t("版本与兼容性", "Version and compatibility"), group: basic)
        localPermissionRows(app, heading: permissions, legacy: legacy, busy: busy)
        if web { localDataRows(app, heading: data, enabled: state.enabled, busy: busy) }
        let shortcutTitle = t("打开", "Open ") + name
        appendRows([(shortcutTitle, state.enabled ? t("按下快捷键可打开或切回轻应用。", "Open or switch to this app.") : t("已释放快捷键，启用后生效。", "The shortcut is released until you enable the app."), shortcut(id))], group: keyboard)
        if let message = host.shortcutFailures[id] { add(notice(message), to: pluginGroup(keyboard)) }
        for key in [basic, reminders, permissions, appearance, data, keyboard] {
            guard let group = pluginGroups[key] else { continue }
            add(group, to: target)
            categories[key] = group
        }
        categoryNavigation()
    }

    private func localPermissionRows(_ app: Manifest, heading: String, legacy: Bool, busy: Bool) {
        let id = app.id
        let web = app.runtime == "web"
        let allowed = host.runtime.localPermissions(id)
        if !web, matches(heading + localNativeWarning) { add(localBanner(localNativeWarning), to: pluginGroup(heading)) }
        var rows: [(String, String, NSView, String)] = []
        for item in localCapabilities(app, grants: allowed) where matches(heading + item.title + item.reason + item.scope) {
            let status: NSView
            if item.toggleable {
                let active = item.keys.isSubset(of: allowed)
                let button = Toggle(active) { [weak self] value in
                    guard let self else { return }
                    if host.runtime.needsLocalAdoption(id) {
                        confirmLocalAdoption(id, openAfter: false)
                        render()
                        return
                    }
                    do { try host.runtime.setLocalPermissions(id, capabilities: item.keys, allowed: value) }
                    catch { showError(error.localizedDescription) }
                    render()
                }
                button.isEnabled = !busy
                button.setAccessibilityLabel(item.title)
                button.identifier = NSUserInterfaceItemIdentifier("local.permission." + (item.keys.sorted().first ?? ""))
                let state = legacy ? t("未确认", "Pending") : active ? t("允许", "Allowed") : t("已关闭", "Off")
                status = stack([label(state, size: 12, secondary: true), button], vertical: false, spacing: 10)
            } else { status = badge(item.scope, neutral: true) }
            let reason: String
            if item.keys.contains("settings.read"), !allowed.contains("settings.read"), !legacy {
                reason = t("关闭后轻应用只能使用默认设置。", "The app uses defaults until you grant access.") + "\n" + item.reason
            } else if item.toggleable { reason = item.scope + (item.reason.isEmpty ? "" : " · " + item.reason) }
            else { reason = item.reason }
            rows.append((item.title, reason, status, item.icon))
        }
        if !rows.isEmpty { add(localRows(rows), to: pluginGroup(heading)) }
        guard web else { return }
        let restrictions = t("运行限制", "Runtime limits")
        let limits = [(t("访问网络", "Network access"), t("网页与资源都在本机加载，禁止向外发送数据。", "All resources are local. Outbound connections are blocked."), "compass"),
                      (t("读取剪贴板", "Read clipboard"), t("仅支持手动粘贴，无法自动读取内容。", "Paste manually. The app cannot read the clipboard."), "shield")]
            .filter { matches(heading + restrictions + $0.0 + $0.1) }
        if !limits.isEmpty {
            let group = pluginGroup(heading)
            group.addArrangedSubview(label(restrictions, size: 13, weight: .semibold))
            add(localRows(limits.map { ($0.0, $0.1, badge(t("不可用", "Unavailable"), neutral: true), $0.2) }), to: group)
        }
    }

    private func localDataRows(_ app: Manifest, heading: String, enabled: Bool, busy: Bool) {
        let id = app.id
        let root = host.runtime.businessRoot(id)
        let export = marketButton(t("导出数据", "Export data"), key: "local.export", symbol: "download") { [weak self] in
            self?.exportLocalBackup(id)
        }
        let remove = marketButton(t("删除数据", "Delete data"), key: "local.delete") { [weak self] in
            guard let self else { return }
            if host.runtime.states[id]?.enabled == true {
                _ = presentReminder(title: t("请先停用轻应用", "Disable this app first"), message: t("停用后可删除本机数据。建议先导出一份备份。", "Disable this app before deleting local data. Export a backup first."), primary: t("返回", "Back"))
                return
            }
            guard presentReminder(title: t("删除本机数据？", "Delete local data?"),
                                  message: t("将永久删除此轻应用的草稿、设置、权限和恢复点，已导出的文件不受影响。", "Permanently delete drafts, settings, permissions and backups for this app. Exported files are unaffected."),
                                  primary: t("取消", "Cancel"), secondary: t("删除数据", "Delete data"), accessory: localHelp(id)) else { return }
            do { try host.runtime.deleteLocalData(id); render() }
            catch { showError(error.localizedDescription) }
        }
        remove.isEnabled = !busy
        let reveal = marketButton(t("查看位置", "Show in Finder"), key: "local.reveal") {
            NSWorkspace.shared.activateFileViewerSelecting([root])
        }
        let size = label(t("正在统计…", "Calculating…"), size: 12, secondary: true)
        size.widthAnchor.constraint(equalToConstant: 105).isActive = true
        let available = enabled ? t("卸载后默认保留。删除前请先停用。", "Kept on uninstall. Disable before deleting.") : t("卸载后默认保留。删除前可导出备份。", "Kept on uninstall. Export a backup before deleting.")
        var rows: [(String, String, NSView)] = [
            (t("本机数据", "Local data"), available, stack([size, export, remove], vertical: false, spacing: 12)),
            (t("应用数据位置", "Data location"), "business/" + id + "/", reveal)
        ]
        if let version = host.runtime.previousVersion(id) {
            let restore = marketButton(t("恢复上一版本", "Restore version"), key: "local.restore") { [weak self] in self?.navigate("local:restore:" + id) }
            restore.isEnabled = !busy
            rows.append((t("版本恢复", "Version recovery"), t("可恢复至 ", "Restore ") + version, restore))
        }
        let filtered = rows.filter { matches(heading + $0.0 + $0.1) }
        guard !filtered.isEmpty else { return }
        add(rowGroup(filtered), to: pluginGroup(heading))
        refreshLocalData = { [weak self, weak size, weak export, weak reveal] in
            guard let self, let size else { return }
            let exists = FileManager.default.fileExists(atPath: root.path)
            export?.isEnabled = exists && !host.runtime.changingPackages.contains(id)
            reveal?.isEnabled = exists
            updateLocalSize(size, root: root)
        }
        refreshLocalData?()
    }

    private func updateLocalSize(_ size: NSTextField, root: URL) {
        DispatchQueue.global(qos: .utility).async { [weak size] in
            var bytes: Int64 = 0
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
            if let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys)) {
                for case let url as URL in files {
                    guard let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true else { continue }
                    bytes += Int64(info.fileSize ?? 0)
                }
            }
            let result = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            DispatchQueue.main.async { [weak size] in size?.stringValue = result }
        }
    }

    private func exportLocalBackup(_ id: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = id + "-backup"
        panel.canCreateDirectories = true
        panel.prompt = t("导出", "Export")
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            try host.runtime.exportLocalData(id, to: target)
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } catch { showError(error.localizedDescription) }
    }
}
