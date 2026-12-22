import AppKit
import PromptLibraryCore
import ToolboxCore
import ToolboxUI
import UniformTypeIdentifiers

extension HostWindow {
    private var promptLibraryEnabled: Bool {
        let state = host.runtime.states["official.prompt-library"]
        return state?.installed == true && state?.enabled == true
    }

    func promptLibrarySettings(to base: NSStackView) {
        let id = "official.prompt-library"
        let start = readToolSettings(id)["start"] == "star" ? "star" : "all"
        let choices = [("all", t("全部提示词", "All prompts")), ("star", t("我的星标", "Starred"))]
        let tabs = choices.map { key, title in
            let button = ActionButton(title) { [weak self] in
                self?.saveToolSetting(id, key: "start", value: key)
            }
            button.identifier = NSUserInterfaceItemIdentifier("prompt-library.start." + key)
            button.tone = .chip
            button.selected = key == start
            button.setAccessibilitySelected(button.selected)
            button.heightAnchor.constraint(equalToConstant: 28).isActive = true
            return button
        }
        let selector = Surface(Style.surface, border: Style.line, radius: 8)
        fill(stack(tabs, vertical: false, spacing: 2), in: selector, inset: 3)
        let title = t("启动时显示", "Show on launch")
        let detail = t("下次打开时显示全部提示词或我的星标。", "Show all prompts or only starred ones in new windows.")
        pluginRows(t("基础设置", "Basic settings"), [(title, detail, selector)], to: base)

        let group = t("应用数据", "App data")
        let exportTitle = t("导出 JSON 备份", "Export JSON backup")
        let path = (host.runtime.businessRoot(id).path as NSString).abbreviatingWithTildeInPath
        guard matches([group, exportTitle, path, t("已保存的提示词", "Saved prompts")].joined(separator: " ")) else { return }
        let count = label("", size: 14, weight: .semibold)
        count.identifier = NSUserInterfaceItemIdentifier("prompt-library.count")
        let location = label(path, size: 12, secondary: true)
        location.lineBreakMode = .byCharWrapping
        location.isSelectable = true
        let text = stack([count, location], spacing: 4)
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for field in [count, location] {
            field.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let export = ActionButton(exportTitle, symbol: "download") { [weak self] in self?.exportPrompts() }
        export.identifier = NSUserInterfaceItemIdentifier("prompt-library.export")
        export.setContentCompressionResistancePriority(.required, for: .horizontal)
        let panel = Surface(Style.surface, border: Style.line, radius: 9)
        fill(stack([text, export], vertical: false, spacing: 16), in: panel, inset: 16)
        add(panel, to: pluginGroup(group))
        promptCount = count
        promptExport = export
        refreshPromptLibraryData()
    }

    // Update just the count after the light app saves, preserving scroll position and shortcut recording.
    func refreshPromptLibraryData() {
        guard page == "official.prompt-library", let promptCount, let promptExport else { return }
        do {
            let count = try PromptStore(root: host.runtime.businessRoot(page)).load().prompts.count
            promptCount.stringValue = t("已保存 \(count) 条提示词", count == 1 ? "1 saved prompt" : "\(count) saved prompts")
            promptExport.isEnabled = promptLibraryEnabled
        } catch {
            promptCount.stringValue = t("无法读取提示词库", "Could not read the prompt library")
            promptExport.isEnabled = false
        }
    }

    private func exportPrompts() {
        guard promptLibraryEnabled else { return }
        let panel = NSSavePanel()
        panel.directoryURL = try? OutputDirectory.file.prepare()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = t("提示词库备份.json", "Prompt Library Backup.json")
        panel.beginSheetModal(for: self) { [weak self] result in
            guard let self, result == .OK, let url = panel.url, promptLibraryEnabled else { return }
            do {
                try PromptStore(root: host.runtime.businessRoot("official.prompt-library")).export(to: url)
            } catch {
                _ = presentReminder(title: t("提示词库备份失败", "Could not back up the prompt library"),
                                    message: t("请检查提示词库和保存位置，选择其他目录后重试。", "Check the library and try saving to a different folder."),
                                    primary: t("返回", "Back"))
            }
        }
    }
}
