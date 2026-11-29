import AppKit
import Carbon
import UniformTypeIdentifiers
import InputSourceCore
import ToolboxCore
import ToolboxUI

extension HostWindow {
    private var inputRuleStore: InputSourceStore { InputSourceStore(root: host.runtime.businessRoot("official.input-source")) }

    func inputSourceSettings(to base: NSStackView) {
        if let inputSourceObserver { DistributedNotificationCenter.default().removeObserver(inputSourceObserver); self.inputSourceObserver = nil }
        let id = "official.input-source", values = host.runtime.settingsValues("official.input-source")
        let enabled = host.runtime.states[id]?.enabled == true
        let automatic = toggle(values["automaticSwitching"] == "true") { [weak self] value in
            guard let self, host.runtime.states[id]?.enabled == true else { return }
            saveToolSetting(id, key: "automaticSwitching", value: String(value))
        }
        automatic.identifier = NSUserInterfaceItemIdentifier("input-source.automatic")
        automatic.setAccessibilityLabel(t("自动切换输入法", "Switch input source automatically"))
        (automatic as? NSControl)?.isEnabled = enabled; automatic.alphaValue = enabled ? 1 : 0.45
        let sources = InputSourceCatalog.available(), selected = values["defaultInputSourceID"] ?? ""
        var options = [(t("保持当前输入法", "Keep current input source"), "")] + sources.map { ($0.name, $0.id) }
        if !options.contains(where: { $0.1 == selected }) { options.append((t("输入法不可用", "Input source unavailable"), selected)) }
        let fallback = InputRulePopup(options, selected: selected) { [weak self] in self?.saveToolSetting(id, key: "defaultInputSourceID", value: $0) }
        fallback.identifier = NSUserInterfaceItemIdentifier("input-source.default")
        pluginRows(t("基础设置", "Basic settings"), [
            (t("自动切换输入法", "Switch input source automatically"), enabled ? t("切入应用时应用规则；本次手动切换保留到下次切入。", "Apply rules when entering an app. Manual choices last until the next visit.") : t("轻应用已停用。重新启用后按已保存的偏好恢复。", "This light app is disabled. Re-enabling restores your saved preference."), automatic)
        ], to: base)
        let fallbackTitle = t("默认输入法", "Default input source")
        let fallbackHint = t("未配置的应用使用此输入法；修改在下次切入时生效。", "Used for apps without rules. Changes apply on the next visit.")
        if matches(fallbackTitle + " " + fallbackHint) {
            let panel = Surface(Style.surface, border: Style.line, radius: 9)
            let content = stack([], spacing: 8)
            add(label(fallbackTitle, size: 14, weight: .semibold), to: content)
            add(label(fallbackHint, size: 12, secondary: true), to: content)
            add(fallback, to: content)
            fallback.setAccessibilityLabel(fallbackTitle)
            fill(content, in: panel, inset: 16); add(panel, to: base)
        }
        if !selected.isEmpty && !sources.contains(where: { $0.id == selected }) {
            add(notice(t("默认输入法不可用，暂时保持当前输入法。请重新选择。", "The default input source is unavailable. The current source is kept until you choose another.")), to: base)
        }
        if let run = host.runtime.runs[id], run.ready, run.process.isRunning {
            let status = label("", size: 12, secondary: true); status.isHidden = true; add(status, to: base)
            run.send(Message("input-source.status")) { [weak self, weak status] reply in
                guard let self, let status, page == id else { return }
                let error = reply.values["lastError"] ?? ""
                switch error {
                case "selection_failed": status.stringValue = t("上次切换未成功。请检查系统输入法设置后再次切入应用。", "The last switch failed. Check system input settings and enter the app again.")
                case "source_unavailable": status.stringValue = t("上次目标输入法不可用，已保持当前输入法。", "The last target input source was unavailable. The current source was kept.")
                case "invalid_settings", "invalid_rules": status.stringValue = t("新规则读取失败，继续使用上次有效规则；首次读取失败时不执行切换。请检查数据后重试。", "New rules could not be read. The last valid rules remain active; no switching occurs if the first load failed. Check the data and retry.")
                default: status.stringValue = ""
                }
                status.isHidden = status.stringValue.isEmpty
            }
        }
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(forName: Notification.Name(rawValue: kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil, queue: .main) { [weak self] _ in
            guard let self, page == id else { return }; render()
        }
    }

    func inputSourceRuleSettings() {
        let title = t("应用规则", "App rules")
        let addButton = ActionButton(t("添加应用", "Add app"), symbol: "plus", primary: true) { [weak self] in self?.addInputRule() }
        addButton.identifier = NSUserInterfaceItemIdentifier("input-source.rules.add")
        let section = stack([stack([label(title, size: 14, weight: .semibold), NSView(), addButton], vertical: false, spacing: 10)], spacing: 10)
        add(label(t("为应用指定输入法。保存后下次切入生效；不会立即改变当前输入法。", "Choose an input source per app. Saved rules apply on the next visit; the current source stays unchanged."), size: 12, secondary: true), to: section)
        let search = searchField(t("搜索应用或输入法", "Search apps or input sources"), value: inputRuleQuery, action: #selector(searchInputRules(_:)))
        // The page-header helper uses a fixed width; this list search must fill its section.
        search.constraints.filter { $0.firstAttribute == .width && $0.secondItem == nil }.forEach { $0.isActive = false }
        search.font = .systemFont(ofSize: 13); search.controlSize = .regular
        search.identifier = NSUserInterfaceItemIdentifier("input-source.rules.search"); search.setAccessibilityLabel(t("搜索应用规则", "Search app rules"))
        let searchContainer = NSView(); fill(search, in: searchContainer, inset: 2); add(searchContainer, to: section)
        let results = stack([], spacing: 6); add(results, to: section)
        add(section, to: pluginGroup(t("应用数据", "App data")))
        configureInputRules(in: results)
    }

    @objc func searchInputRules(_ field: NSSearchField) { inputRuleQuery = field.stringValue; inputRuleFilter?(inputRuleQuery) }

    private func inputRuleAppURL(_ rule: InputSourceRule) -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.bundleID) { return url }
        let url = URL(fileURLWithPath: rule.appPath)
        return Bundle(url: url)?.bundleIdentifier == rule.bundleID ? url : nil
    }

    private func configureInputRules(in results: NSStackView) {
        let rules: [InputSourceRule]
        do { rules = try inputRuleStore.load() }
        catch {
            add(notice(t("规则读取失败，原文件已保留。请检查规则文件后重新打开设置。", "Rules could not be read. The original file was preserved. Check it and reopen settings.")), to: results); return
        }
        guard !rules.isEmpty else {
            add(notice(t("还没有应用规则。点击“添加应用”，为常用应用指定输入法。", "No app rules yet. Choose Add app to assign an input source.")), to: results)
            return
        }
        let sources = InputSourceCatalog.available()
        let sorted = rules.sorted { $0.appName.localizedStandardCompare($1.appName) == .orderedAscending }
        let table = InputRuleTable { [weak self] rule in
            guard let self else { return NSView() }
            return self.inputRuleRow(rule, source: sources.first { $0.id == rule.inputSourceID })
        }
        let empty = notice(t("没有匹配的规则。试试其他应用名或输入法。", "No matching rules. Try another app or input source."))
        add(table, to: results); add(empty, to: results)
        inputRuleFilter = { [weak self, weak table, weak empty] search in
            guard let self, let table else { return }
            let visible = sorted.filter { rule in
                let text = rule.appName + " " + rule.bundleID + " " + rule.inputSourceName
                return (search.isEmpty || text.localizedCaseInsensitiveContains(search))
                    && (self.query.isEmpty || self.matches(self.t("应用数据 应用规则", "App data App rules") + " " + text))
            }
            table.show(visible); table.isHidden = visible.isEmpty; empty?.isHidden = !visible.isEmpty
        }
        inputRuleFilter?(inputRuleQuery)
    }

    private func inputRuleRow(_ rule: InputSourceRule, source: InputSourceInfo?) -> NSView {
        let name = label(rule.appName, size: 13, weight: .medium)
        let sourceName = source?.name ?? rule.inputSourceName
        let sourceLabel = label(sourceName + (source == nil ? t("（不可用）", " (unavailable)") : ""), size: 12, secondary: true)
        for text in [name, sourceLabel] {
            text.maximumNumberOfLines = 1; text.lineBreakMode = .byTruncatingTail
            text.usesSingleLineMode = true; text.cell?.isScrollable = false
            text.setContentHuggingPriority(.defaultLow, for: .horizontal)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.toolTip = text.stringValue
        }
        if source == nil { sourceLabel.toolTip = sourceName + t("：输入法不可用，暂时保持当前输入法。", ": unavailable; keeps the current input source.") }
        let edit = ActionButton(t("修改", "Edit"), symbol: "edit") { [weak self] in self?.editInputRule(rule) }
        edit.identifier = NSUserInterfaceItemIdentifier("input-source.rules.edit." + rule.bundleID)
        let delete = ActionButton(t("删除", "Delete"), symbol: "trash") { [weak self] in self?.deleteInputRule(rule) }
        delete.identifier = NSUserInterfaceItemIdentifier("input-source.rules.delete." + rule.bundleID)
        for button in [edit, delete] {
            button.font = .systemFont(ofSize: 12, weight: .medium); button.glyphSize = 14
            button.widthAnchor.constraint(equalToConstant: ceil(button.intrinsicContentSize.width)).isActive = true
            button.heightAnchor.constraint(equalToConstant: 28).isActive = true
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        let line = stack([inputRuleIcon(rule, size: 28), name, sourceLabel, edit, delete], vertical: false, spacing: 10)
        let fixedWidth = 28 + 40 + ceil(edit.intrinsicContentSize.width) + ceil(delete.intrinsicContentSize.width)
        name.widthAnchor.constraint(equalTo: line.widthAnchor, multiplier: 1 / 1.85, constant: -fixedWidth / 1.85).isActive = true
        sourceLabel.widthAnchor.constraint(equalTo: name.widthAnchor, multiplier: 0.85).isActive = true
        let panel = Surface(Style.surface, border: Style.line, radius: 8)
        fill(line, in: panel, inset: 10); return panel
    }

    private func inputRuleIcon(_ rule: InputSourceRule, size: CGFloat) -> NSImageView {
        let icon = NSImageView()
        let url = inputRuleAppURL(rule)
        if let url, let bundle = Bundle(url: url), let file = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String {
            let name = (file as NSString).deletingPathExtension
            if let resource = bundle.url(forResource: name, withExtension: (file as NSString).pathExtension.isEmpty ? "icns" : (file as NSString).pathExtension) {
                icon.image = NSImage(contentsOf: resource)
            }
        }
        if icon.image == nil { icon.image = url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle) }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: size).isActive = true
        icon.heightAnchor.constraint(equalToConstant: size).isActive = true
        if url == nil { icon.toolTip = t("未找到应用，可重新添加。", "App not found. Add it again to update the rule.") }
        return icon
    }

    private func addInputRule() {
        let picker = NSOpenPanel(); picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = URL(fileURLWithPath: "/Applications"); picker.allowsMultipleSelection = false
        picker.canChooseFiles = true; picker.canChooseDirectories = false; picker.treatsFilePackagesAsDirectories = false
        picker.prompt = t("选择应用", "Choose app")
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else {
            _ = presentReminder(title: t("无法添加应用", "Could not add app"), message: t("请选择有效的应用程序（.app）。", "Choose a valid application (.app)."), primary: t("返回", "Back")); return
        }
        do {
            let existing = try inputRuleStore.load().first { $0.bundleID == id }
            let displayName = FileManager.default.displayName(atPath: url.path)
            let name = displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName
            var rule = existing ?? InputSourceRule(bundleID: id, appName: name, appPath: url.path, inputSourceID: "", inputSourceName: "")
            rule.appName = name; rule.appPath = url.path
            editInputRule(rule, isNew: existing == nil)
        } catch { inputRuleError() }
    }

    private func deleteInputRule(_ rule: InputSourceRule) {
        guard presentReminder(title: t("删除应用规则？", "Delete app rule?"), message: t("删除“\(rule.appName)”的规则后，下次切入将使用默认输入法设置。", "After deleting the rule for \(rule.appName), its next visit will use the default setting."), primary: t("保留规则", "Keep rule"), secondary: t("删除规则", "Delete rule")) else { return }
        do {
            let rules = try inputRuleStore.load().filter { $0.bundleID != rule.bundleID }
            try inputRuleStore.save(rules)
            saveToolSetting("official.input-source", key: "rulesRevision", value: UUID().uuidString)
        } catch { inputRuleError() }
    }

    private func inputRuleError() {
        _ = presentReminder(title: t("无法更新规则", "Could not update rules"), message: t("请检查规则文件、磁盘空间和文件权限后重试。原有规则不会被清空。", "Check the rules file, disk space and permissions, then retry. Existing rules are not cleared."), primary: t("返回", "Back"))
    }

    private func editInputRule(_ rule: InputSourceRule, isNew: Bool = false) {
        let sources = InputSourceCatalog.available()
        var options = sources.map { ($0.name, $0.id) }
        let initial = rule.inputSourceID.isEmpty ? (InputSourceCatalog.currentID() ?? sources.first?.id ?? "") : rule.inputSourceID
        if !initial.isEmpty && !options.contains(where: { $0.1 == initial }) { options.append((rule.inputSourceName + t("（不可用）", " (unavailable)"), initial)) }
        if options.isEmpty { options.append((t("暂无可用输入法", "No available input sources"), "")) }
        var selected = initial
        let popup = InputRulePopup(options, selected: initial) { selected = $0 }
        popup.identifier = NSUserInterfaceItemIdentifier("input-source.rule.source")
        let panel = InputRulePanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 280), styleMask: [.titled], backing: .buffered, defer: false)
        panel.titleVisibility = .visible; panel.titlebarAppearsTransparent = true
        panel.title = t(isNew ? "添加应用规则" : "修改应用规则", isNew ? "Add app rule" : "Edit app rule"); panel.isReleasedWhenClosed = false
        let root = Surface(Style.surface); panel.contentView = root
        let validationLabel = label("", size: 11, secondary: true); validationLabel.isHidden = true
        let cancelAction = { [weak self] in
            guard let self else { NSApp.stopModal(withCode: .cancel); return }
            if selected != initial && !presentReminder(title: t("放弃修改？", "Discard changes?"), message: t("当前输入法选择尚未保存。", "Your input source choice has not been saved."), primary: t("继续编辑", "Keep editing"), secondary: t("放弃修改", "Discard changes")) { return }
            NSApp.stopModal(withCode: .cancel)
        }
        panel.cancel = cancelAction
        let cancel = ActionButton(t("取消", "Cancel"), action: cancelAction)
        cancel.identifier = NSUserInterfaceItemIdentifier("input-source.rule.cancel")
        let save = ActionButton(t("保存", "Save"), primary: true) { [weak self] in
            guard let self else { return }
            guard let source = InputSourceCatalog.available().first(where: { $0.id == selected }) else {
                validationLabel.stringValue = t("请选择可用的系统输入法。", "Choose an available system input source."); validationLabel.isHidden = false
                if let content = root.subviews.first { panel.setContentSize(CGSize(width: 400, height: content.fittingSize.height + 48)); centerDialog(panel) }; return
            }
            do {
                var rules = try inputRuleStore.load(), updated = rule
                updated.inputSourceID = source.id; updated.inputSourceName = source.name
                if let index = rules.firstIndex(where: { $0.bundleID == rule.bundleID }) { rules[index] = updated } else { rules.append(updated) }
                try inputRuleStore.save(rules)
                NSApp.stopModal(withCode: .OK)
            } catch {
                validationLabel.stringValue = t("保存失败，请检查规则文件、磁盘空间和权限后重试。", "Could not save. Check the rules file, disk space and permissions."); validationLabel.isHidden = false
                if let content = root.subviews.first { panel.setContentSize(CGSize(width: 400, height: content.fittingSize.height + 48)); centerDialog(panel) }
            }
        }
        save.identifier = NSUserInterfaceItemIdentifier("input-source.rule.save")
        let width = max(112, cancel.intrinsicContentSize.width, save.intrinsicContentSize.width)
        for button in [cancel, save] { button.widthAnchor.constraint(equalToConstant: width).isActive = true; button.heightAnchor.constraint(equalToConstant: 32).isActive = true }
        let actions = stack([NSView(), cancel, save], vertical: false, spacing: 10)
        let appName = label(rule.appName, size: 15, weight: .semibold)
        appName.preferredMaxLayoutWidth = 300
        appName.setContentCompressionResistancePriority(.required, for: .vertical)
        let identity = stack([inputRuleIcon(rule, size: 40), appName], vertical: false, spacing: 12)
        appName.widthAnchor.constraint(equalTo: identity.widthAnchor, constant: -52).isActive = true
        let sourceTitle = label(t("输入法", "Input source"), size: 13, weight: .medium)
        sourceTitle.setContentHuggingPriority(.required, for: .horizontal)
        sourceTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        let sourceRow = stack([sourceTitle, popup], vertical: false, spacing: 12)
        popup.widthAnchor.constraint(equalTo: sourceRow.widthAnchor, constant: -ceil(sourceTitle.intrinsicContentSize.width) - 12).isActive = true
        let hint = label(t("下次切入应用时生效。", "Applies the next time you enter this app."), size: 11, secondary: true)
        let content = stack([identity, sourceRow, hint, validationLabel, actions], spacing: 8)
        content.setCustomSpacing(20, after: identity)
        content.setCustomSpacing(20, after: hint)
        content.setCustomSpacing(20, after: validationLabel); fill(content, in: root, inset: 24)
        for view in content.arrangedSubviews { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true; if let text = view as? NSTextField { text.preferredMaxLayoutWidth = 352; text.setContentCompressionResistancePriority(.required, for: .vertical) } }
        panel.defaultButtonCell = save.cell as? NSButtonCell
        panel.setContentSize(CGSize(width: 400, height: content.fittingSize.height + 48)); centerDialog(panel)
        panel.makeKeyAndOrderFront(nil)
        let result = NSApp.runModal(for: panel); panel.orderOut(nil)
        if result == .OK { saveToolSetting("official.input-source", key: "rulesRevision", value: UUID().uuidString) }
    }
}

private final class InputRulePanel: NSPanel {
    var cancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { cancel?() }
}

private final class InputRulePopup: NSPopUpButton {
    let choices: [(String, String)]
    let callback: (String) -> Void
    init(_ choices: [(String, String)], selected: String, action: @escaping (String) -> Void) {
        self.choices = choices; callback = action; super.init(frame: .zero, pullsDown: false)
        addItems(withTitles: choices.map { $0.0 }); selectItem(at: choices.firstIndex { $0.1 == selected } ?? 0)
        target = self; self.action = #selector(changed); isBordered = false; font = .systemFont(ofSize: 13)
        heightAnchor.constraint(equalToConstant: 36).isActive = true; toolTip = titleOfSelectedItem
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        Style.surface.setFill(); path.fill(); Style.line.setStroke(); path.stroke()
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        (titleOfSelectedItem ?? "").draw(in: CGRect(x: 12, y: (bounds.height - 18) / 2, width: max(0, bounds.width - 42), height: 18), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Style.ink, .paragraphStyle: paragraph])
        Assets.draw("down", in: CGRect(x: bounds.width - 24, y: (bounds.height - 14) / 2, width: 14, height: 14))
    }
    @objc private func changed() { guard choices.indices.contains(indexOfSelectedItem) else { return }; toolTip = titleOfSelectedItem; callback(choices[indexOfSelectedItem].1); needsDisplay = true }
}

/// AppKit requests only the visible rule cards. Keep recently displayed cards across searches.
private final class InputRuleTable: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let makeRow: (InputSourceRule) -> NSView
    private let cards = NSCache<NSString, NSView>()
    private var rules: [InputSourceRule] = []
    private lazy var viewportHeight = heightAnchor.constraint(equalToConstant: 54)

    init(makeRow: @escaping (InputSourceRule) -> NSView) {
        self.makeRow = makeRow
        super.init(frame: .zero)
        cards.countLimit = 48
        hasVerticalScroller = true; drawsBackground = false
        table.headerView = nil; table.backgroundColor = .clear; table.selectionHighlightStyle = .none
        table.rowHeight = 48; table.intercellSpacing = NSSize(width: 0, height: 6)
        table.addTableColumn(NSTableColumn(identifier: .init("rule")))
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle; table.autoresizingMask = [.width]
        documentView = table; table.dataSource = self; table.delegate = self
        viewportHeight.isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ values: [InputSourceRule]) {
        rules = values; viewportHeight.constant = CGFloat(max(1, min(7, values.count)) * 54)
        table.reloadData()
        if !values.isEmpty { table.scrollRowToVisible(0) }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rules.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let rule = rules[row], key = rule.bundleID as NSString
        if let cached = cards.object(forKey: key), cached.superview == nil { return cached }
        let card = makeRow(rule); cards.setObject(card, forKey: key)
        return card
    }
}
