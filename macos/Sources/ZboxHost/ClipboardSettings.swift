import AppKit
import UniformTypeIdentifiers
import ToolboxUI

extension HostWindow {
    var clipboardExcludedApps: [String] {
        Array(Set((readToolSettings("official.clipboard")["excluded"] ?? "")
            .split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
    }
    func addClipboardExcludedApps(_ urls: [URL]) throws {
        let ids = try urls.map { url -> String in
            guard url.pathExtension.lowercased() == "app", let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else {
                throw NSError(domain: "ClipboardBlacklist", code: 1, userInfo: [NSLocalizedDescriptionKey: t("请选择有效的应用程序（.app）。", "Choose a valid application (.app).")])
            }
            return id
        }
        var excluded = clipboardExcludedApps
        for id in ids where !excluded.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) { excluded.append(id) }
        guard Set(excluded) != Set(clipboardExcludedApps) else { return }
        saveToolSetting("official.clipboard", key: "excluded", value: excluded.sorted().joined(separator: ","))
    }
    func clipboardBlacklistSettings() {
        let title = t("应用黑名单", "App blacklist")
        let description = t("所选应用处于前台时，不记录新复制的文本、图片和文件。修改立即生效，已有历史不会自动删除。", "New text, images and files copied while these apps are in front are not recorded. Changes apply immediately; existing history is kept.")
        let addButton = ActionButton(t("添加应用", "Add apps"), symbol: "plus", primary: true) { [weak self] in
            guard let self else { return }
            let picker = NSOpenPanel(); picker.allowedContentTypes = [.applicationBundle]
            picker.directoryURL = URL(fileURLWithPath: "/Applications"); picker.allowsMultipleSelection = true
            picker.title = title; picker.prompt = t("加入黑名单", "Add to blacklist")
            guard picker.runModal() == .OK else { return }
            do { try addClipboardExcludedApps(picker.urls) }
            catch { _ = presentReminder(title: t("无法添加应用", "Could not add apps"), message: error.localizedDescription, primary: t("返回", "Back")) }
        }
        addButton.identifier = NSUserInterfaceItemIdentifier("clipboard.blacklist.add")
        let apps = clipboardExcludedApps.map { id -> (String, String, URL?) in
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                ?? NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == id })?.bundleURL
            let name = url.map { url in
                let name = FileManager.default.displayName(atPath: url.path)
                return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
            } ?? id
            return (id, name, url)
        }
        let visible = apps.filter { matches(title + " " + description + " " + $0.0 + " " + $0.1) }
        guard matches(title + " " + description) || !visible.isEmpty else { return }
        let target = pluginGroup(t("应用数据", "App data"))
        let group = stack([], spacing: 12)
        let divider = Surface(Style.line); divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        add(divider, to: group); group.setCustomSpacing(28, after: divider)
        add(stack([label(title, size: 18, weight: .semibold), NSView(), addButton], vertical: false, spacing: 12), to: group)
        let hint = label(description, size: 12, secondary: true); add(hint, to: group)
        let panel = Surface(Style.surface, border: Style.line, radius: 9)
        let list = stack([], spacing: 12); fill(list, in: panel, inset: 16)
        if apps.isEmpty {
            add(label(t("尚未添加应用", "No apps added"), size: 14, weight: .medium), to: list)
            add(label(t("点击“添加应用”，选择不希望记录剪贴板内容的 APP。", "Choose Add apps to exclude apps from clipboard history."), size: 12, secondary: true), to: list)
        }
        for (id, name, url) in visible {
            let icon = NSImageView(); icon.image = url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil)
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.widthAnchor.constraint(equalToConstant: 32).isActive = true; icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
            let detail = stack([label(name, size: 14, weight: .medium), label(id, size: 11, secondary: true)], spacing: 4)
            let remove = ActionButton(t("移除", "Remove"), symbol: "trash") { [weak self] in
                guard let self else { return }
                saveToolSetting("official.clipboard", key: "excluded", value: clipboardExcludedApps.filter { $0 != id }.joined(separator: ","))
            }
            remove.identifier = NSUserInterfaceItemIdentifier("clipboard.blacklist.remove." + id)
            remove.setAccessibilityLabel(t("移除 ", "Remove ") + name)
            add(stack([icon, detail, NSView(), remove], vertical: false, spacing: 12), to: list)
        }
        add(panel, to: group); add(group, to: target)
    }
}
