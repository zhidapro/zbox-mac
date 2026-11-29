import AppKit
import ToolboxCore

public final class ReplyLibrary: NSObject {
    private struct Store: Codable { var groups: [PhraseGroup]; var phrases: [Phrase] }
    private let t: (String, String) -> String
    private let file: URL
    public var changed: (() -> Void)?
    public var copied: ((Bool) -> Void)?
    public var query = ""
    public var groups: [PhraseGroup] = []
    public var phrases: [Phrase] = []
    public var selectedGroup = ""

    public init(root: URL, translate: @escaping (String, String) -> String) throws {
        t = translate
        file = root.appendingPathComponent("phrases.json")
        super.init()
        try reload()
    }

    public func reload() throws {
        var defaultGroup = PhraseGroup(name: t("默认分组", "Default"))
        defaultGroup.id = "default"
        if FileManager.default.fileExists(atPath: file.path) {
            let saved = try JSONDecoder().decode(Store.self, from: Data(contentsOf: file))
            groups = saved.groups
            phrases = saved.phrases
        } else {
            groups = [defaultGroup]
            phrases = []
        }
        if groups.isEmpty { groups = [defaultGroup] }
        if !groups.contains(where: { $0.id == selectedGroup }) { selectedGroup = "" }
    }

    public func save() throws { try write(Store(groups: groups, phrases: phrases)) }

    private func write(_ store: Store) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(store).write(to: file, options: .atomic)
    }

    private func commit(groups: [PhraseGroup], phrases: [Phrase]) throws {
        try write(Store(groups: groups, phrases: phrases))
        self.groups = groups
        self.phrases = phrases
        if !groups.contains(where: { $0.id == selectedGroup }) { selectedGroup = "" }
        changed?()
    }

    public func matches(query: String, group: String) -> [Phrase] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return phrases.filter {
            (group.isEmpty || $0.group == group) &&
            (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.text.localizedCaseInsensitiveContains(query))
        }
    }

    @discardableResult
    public func updateGroupPicker(_ picker: NSPopUpButton, selected: String, includeAll: Bool) -> String {
        populate(picker, with: groups, selected: selected, includeAll: includeAll)
    }

    @discardableResult
    private func populate(_ picker: NSPopUpButton, with options: [PhraseGroup], selected: String, includeAll: Bool = false) -> String {
        picker.removeAllItems()
        if includeAll { picker.addItem(withTitle: t("全部分组", "All groups")) }
        for group in options {
            let item = NSMenuItem(title: group.name, action: nil, keyEquivalent: "")
            item.representedObject = group.id
            picker.menu?.addItem(item)
        }
        let index = picker.itemArray.firstIndex(where: { $0.representedObject as? String == selected }) ?? 0
        picker.selectItem(at: index)
        picker.setAccessibilityLabel(t("分组", "Group"))
        return groupID(in: picker)
    }

    public func groupID(in picker: NSPopUpButton) -> String {
        picker.selectedItem?.representedObject as? String ?? ""
    }

    public func render(_ list: NSStackView, results: [Phrase]) {
        if results.isEmpty {
            let empty = label(phrases.isEmpty ? t("还没有快捷语。", "No saved phrases yet.") : t("没有匹配的快捷语。", "No matching phrases."), secondary: true)
            list.addArrangedSubview(empty)
            return
        }
        if results.count > 6 {
            let viewport = PhraseList(results: results) { [weak self] phrase in
                self?.card(for: phrase) ?? NSView()
            }
            list.addArrangedSubview(viewport)
            viewport.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            viewport.heightAnchor.constraint(equalToConstant: 390).isActive = true
            return
        }
        for phrase in results {
            let card = card(for: phrase)
            list.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
    }

    private func card(for phrase: Phrase) -> NSView {
        let title = label(phrase.title, size: 14, weight: .semibold)
        let preview = label(phrase.text.components(separatedBy: .newlines).joined(separator: " "), size: 12, secondary: true)
        let group = label(groups.first { $0.id == phrase.group }?.name ?? "", size: 11, secondary: true)
        let text = stack([title, preview], spacing: 3)
        for field in [title, preview, group] {
            field.maximumNumberOfLines = 1
            field.lineBreakMode = .byTruncatingTail
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            if field !== group { field.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true }
        }
        group.widthAnchor.constraint(equalToConstant: 106).isActive = true

        let copy = ActionButton(t("复制", "Copy"), symbol: "copy") { [weak self] in self?.copy(phrase, paste: false) }
        copy.iconOnly = true; copy.tone = .ghost; copy.toolTip = copy.title
        let edit = ActionButton(t("编辑", "Edit")) { [weak self] in self?.edit(phrase) }
        let more = ReplyMenu(title: t("更多操作", "More actions"), enabled: groups.count > 1, move: { [weak self] in
            self?.move(phrase)
        }, delete: { [weak self] in
            self?.delete(phrase)
        }, translate: t)
        let card = Surface(Style.surface, border: Style.line, radius: 8)
        card.setAccessibilityLabel(phrase.title)
        fill(stack([text, NSView(), group, copy, edit, more], vertical: false, spacing: 8), in: card, inset: 12)
        return card
    }

    private var readError: String { t("快捷语读取失败，请重试。", "Could not load phrases. Please retry.") }
    private var saveError: String { t("保存失败，请重试。", "Could not save. Please retry.") }

    private func alert(_ message: String) {
        _ = presentReminder(title: t("暂时无法完成", "Unable to complete"), message: message, primary: t("返回", "Back"))
    }

    private func refreshForEditing() -> Bool {
        do { try reload(); return true }
        catch { alert(readError); return false }
    }

    public func copy(_ phrase: Phrase, paste: Bool) {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(phrase.text, forType: .string) else {
            alert(t("无法写入剪贴板，请重试。", "Could not write to the clipboard. Please retry."))
            return
        }
        copied?(paste)
    }

    public func edit(_ phrase: Phrase?) {
        guard refreshForEditing() else { return }
        let picker = ReplyGroupPicker()
        let originalGroup = updateGroupPicker(picker, selected: phrase?.group ?? selectedGroup, includeAll: false)
        let title = input(phrase?.title ?? "", name: t("标题", "Title"))
        let text = NSTextView()
        text.isRichText = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.font = .systemFont(ofSize: 13)
        text.string = phrase?.text ?? ""
        text.textColor = Style.ink
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 8, height: 8)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = .width
        text.textContainer?.widthTracksTextView = true
        text.setAccessibilityLabel(t("正文", "Content"))
        let scroll = NSScrollView()
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let box = Surface(Style.surface, border: Style.line, radius: 7)
        fill(scroll, in: box, inset: 1)
        box.heightAnchor.constraint(equalToConstant: 160).isActive = true
        let body = stack([
            label(t("标题", "Title"), weight: .medium), title, label(t("分组", "Group"), weight: .medium), picker,
            label(t("正文", "Content"), weight: .medium), box
        ], spacing: 8)
        form(phrase == nil ? t("新建短语", "New phrase") : t("编辑短语", "Edit phrase"), body: body, focus: title, isDirty: {
            title.stringValue != (phrase?.title ?? "") || text.string != (phrase?.text ?? "") || self.groupID(in: picker) != originalGroup
        }) {
            let name = title.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let destination = self.groupID(in: picker)
            guard !name.isEmpty, !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return self.t("标题和正文不能为空。", "Enter a title and content.")
            }
            try self.reload()
            guard let group = self.groups.first(where: { $0.id == destination }) else {
                return self.t("所选分组已移除，请返回后重新打开编辑。", "This group was removed. Reopen the editor.")
            }
            var all = self.phrases
            if let phrase {
                guard let i = all.firstIndex(where: { $0.id == phrase.id }) else {
                    return self.t("这条短语已移除。", "This phrase was removed.")
                }
                all[i].title = name; all[i].text = text.string; all[i].group = group.id
            } else {
                all.append(Phrase(group: group.id, title: name, text: text.string))
            }
            try self.commit(groups: self.groups, phrases: all)
            return nil
        }
    }

    private func move(_ phrase: Phrase) {
        guard refreshForEditing() else { return }
        let options = groups.filter { $0.id != phrase.group }
        guard !options.isEmpty else { return }
        let picker = ReplyGroupPicker()
        populate(picker, with: options, selected: "")
        form(t("移动短语", "Move phrase"), body: stack([label(t("移入分组", "Move to group")), picker], spacing: 8),
             commitTitle: t("移动", "Move"), save: {
            try self.reload()
            let destination = self.groupID(in: picker)
            guard self.groups.contains(where: { $0.id == destination }),
                  let i = self.phrases.firstIndex(where: { $0.id == phrase.id }) else { return self.readError }
            var all = self.phrases
            all[i].group = destination
            try self.commit(groups: self.groups, phrases: all)
            return nil
        })
    }

    private func delete(_ phrase: Phrase) {
        guard presentReminder(title: t("删除这条短语？", "Delete this phrase?"), message: phrase.title,
                              primary: t("保留", "Keep"), secondary: t("删除", "Delete")),
              refreshForEditing() else { return }
        do { try commit(groups: groups, phrases: phrases.filter { $0.id != phrase.id }) }
        catch { alert(saveError) }
    }

    public func editGroups() {
        guard refreshForEditing() else { return }
        let list = stack([], spacing: 6)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let document = GroupListDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        fill(list, in: document)
        scroll.documentView = document
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        let height = scroll.heightAnchor.constraint(equalToConstant: 0)
        height.isActive = true

        func redraw() {
            for view in list.arrangedSubviews {
                list.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            let counts = Dictionary(grouping: phrases, by: \.group).mapValues(\.count)
            for group in groups {
                let count = counts[group.id, default: 0]
                let name = label(group.name, weight: .semibold)
                name.maximumNumberOfLines = 1
                name.lineBreakMode = .byTruncatingTail
                name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let info = stack([name, label(t("\(count) 条短语", "\(count) phrases"), size: 11, secondary: true)], spacing: 3)
                name.widthAnchor.constraint(equalTo: info.widthAnchor).isActive = true
                let rename = ActionButton(t("重命名", "Rename")) { [weak self] in self?.editGroup(group) }
                let delete = ActionButton(t("删除", "Delete")) { [weak self] in self?.deleteGroup(group) }
                delete.isEnabled = groups.count > 1
                let row = stack([info, NSView(), rename, delete], vertical: false, spacing: 6)
                list.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                row.heightAnchor.constraint(equalToConstant: 44).isActive = true
            }
            height.constant = min(294, CGFloat(groups.count * 50 - 6))
            if let panel = scroll.window as? PhrasePanel { panel.resizeToFit() }
        }
        redraw()
        let create = ActionButton(t("新建分组", "New group"), primary: true) { [weak self] in self?.editGroup(nil) }
        let oldChanged = changed
        changed = { oldChanged?(); redraw() }
        defer { changed = oldChanged }
        let body = stack([scroll, stack([NSView(), create], vertical: false)], spacing: 10)
        form(t("管理分组", "Manage groups"), body: body)
    }

    private func editGroup(_ group: PhraseGroup?) {
        let name = input(group?.name ?? "", name: t("分组名称", "Group name"))
        form(group == nil ? t("新建分组", "New group") : t("重命名分组", "Rename group"),
             body: stack([label(t("分组名称", "Group name")), name], spacing: 8), focus: name, isDirty: {
            name.stringValue != (group?.name ?? "")
        }) {
            let value = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            try self.reload()
            guard !value.isEmpty, !self.groups.contains(where: { $0.id != group?.id && $0.name.localizedCaseInsensitiveCompare(value) == .orderedSame }) else {
                return self.t("请输入未使用的分组名称。", "Enter a unique group name.")
            }
            var all = self.groups
            if let group {
                guard let i = all.firstIndex(where: { $0.id == group.id }) else { return self.readError }
                all[i].name = value
            } else {
                all.append(PhraseGroup(name: value))
            }
            try self.commit(groups: all, phrases: self.phrases)
            return nil
        }
    }

    private func deleteGroup(_ group: PhraseGroup) {
        guard refreshForEditing(), groups.count > 1, groups.contains(where: { $0.id == group.id }) else { return }
        let count = phrases.filter { $0.group == group.id }.count
        let picker = ReplyGroupPicker()
        populate(picker, with: groups.filter { $0.id != group.id }, selected: "")
        let message = count == 0 ? group.name : t("\(group.name)有 \(count) 条短语，请选择迁入的分组。", "\(group.name) contains \(count) phrases. Choose where to move them.")
        guard presentReminder(title: t("删除这个分组？", "Delete this group?"), message: message,
                              primary: t("保留", "Keep"), secondary: count == 0 ? t("删除", "Delete") : t("移动并删除", "Move and delete"),
                              accessory: count == 0 ? nil : picker), refreshForEditing() else { return }
        let remaining = groups.filter { $0.id != group.id }
        let destination = groupID(in: picker)
        guard !remaining.isEmpty,
              !phrases.contains(where: { $0.group == group.id }) || (count > 0 && remaining.contains(where: { $0.id == destination })) else {
            alert(readError)
            return
        }
        let moved = phrases.map { phrase in
            guard phrase.group == group.id else { return phrase }
            var value = phrase
            value.group = destination
            return value
        }
        do { try commit(groups: remaining, phrases: moved) }
        catch { alert(saveError) }
    }

    private func input(_ value: String, name: String) -> NSTextField {
        let field = NSTextField(string: value)
        field.bezelStyle = .roundedBezel
        field.textColor = Style.ink
        field.setAccessibilityLabel(name)
        return field
    }

    private func form(_ title: String, body: NSStackView, focus: NSView? = nil,
                      commitTitle: String? = nil, isDirty: @escaping () -> Bool = { false },
                      save: (() throws -> String?)? = nil) {
        let parent = NSApp.modalWindow ?? NSApp.keyWindow
        let panel = PhrasePanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        panel.parentForPlacement = parent
        panel.title = title
        panel.isReleasedWhenClosed = false
        let root = Surface(Style.surface)
        panel.contentView = root
        panel.cancel = { [weak self] in
            guard let self else { return }
            if isDirty(), !presentReminder(title: self.t("修改尚未保存", "Unsaved changes"),
                                           message: self.t("返回继续编辑，或放弃本次修改。", "Keep editing or discard these changes."),
                                           primary: self.t("继续编辑", "Keep editing"), secondary: self.t("放弃修改", "Discard changes")) { return }
            NSApp.stopModal(withCode: .cancel)
        }
        let error = label("", size: 12, secondary: true)
        error.isHidden = true
        let back = ActionButton(save == nil ? t("完成", "Done") : t("返回", "Back"), primary: save == nil) { [weak panel] in panel?.cancel?() }
        var buttons = [back]
        if let save {
            let commit = ActionButton(commitTitle ?? t("保存", "Save"), primary: true) { [weak panel] in
                let message: String?
                do { message = try save() }
                catch { message = self.saveError }
                if let message {
                    error.stringValue = message
                    error.isHidden = false
                    panel?.resizeToFit()
                } else { NSApp.stopModal(withCode: .OK) }
            }
            buttons.append(commit)
        }
        let width = ceil(max(112, buttons.map { $0.intrinsicContentSize.width }.max() ?? 112))
        for button in buttons {
            button.widthAnchor.constraint(equalToConstant: width).isActive = true
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        }
        let actions = stack([NSView()] + buttons, vertical: false, spacing: 10)
        let content = stack([label(title, size: 17, weight: .semibold), body, error, actions], spacing: 8)
        content.setCustomSpacing(20, after: body)
        content.setCustomSpacing(20, after: error)
        fill(content, in: root, inset: 24)
        for view in content.arrangedSubviews { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        for view in body.arrangedSubviews { view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }
        panel.defaultButtonCell = back.cell as? NSButtonCell
        panel.initialFirstResponder = focus
        panel.resizeToFit()
        panel.makeKeyAndOrderFront(nil)
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        parent?.makeKey()
    }
}

private final class GroupListDocument: NSView { override var isFlipped: Bool { true } }

private final class PhraseList: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    private let results: [Phrase]
    private let makeCard: (Phrase) -> NSView

    init(results: [Phrase], makeCard: @escaping (Phrase) -> NSView) {
        self.results = results; self.makeCard = makeCard
        super.init(frame: .zero)
        drawsBackground = false; hasVerticalScroller = true; autohidesScrollers = true
        let table = NSTableView()
        table.headerView = nil; table.backgroundColor = .clear; table.selectionHighlightStyle = .none
        table.rowHeight = 82; table.intercellSpacing = NSSize(width: 0, height: 8)
        let column = NSTableColumn(identifier: .init("phrase"))
        column.resizingMask = .autoresizingMask; table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.autoresizingMask = [.width]; documentView = table
        table.delegate = self; table.dataSource = self
    }

    required init?(coder: NSCoder) { fatalError() }
    func numberOfRows(in tableView: NSTableView) -> Int { results.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        makeCard(results[row])
    }
}

public final class ReplyGroupPicker: NSPopUpButton {
    public init() {
        super.init(frame: .zero, pullsDown: false)
        isBordered = false
        focusRingType = .none
        heightAnchor.constraint(equalToConstant: 34).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        (isHighlighted ? Style.soft : Style.surface).setFill()
        path.fill()
        (window?.firstResponder === self ? Style.accent : Style.line).setStroke()
        path.stroke()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: Style.ink, .paragraphStyle: paragraph
        ]
        let title = (titleOfSelectedItem ?? "") as NSString
        let height = title.size(withAttributes: attributes).height
        title.draw(in: NSRect(x: 10, y: (bounds.height - height) / 2, width: max(0, bounds.width - 36), height: height), withAttributes: attributes)
        Assets.draw("down", in: CGRect(x: bounds.width - 21, y: (bounds.height - 12) / 2, width: 12, height: 12), color: Style.secondary)
    }
}

private final class ReplyMenu: NSPopUpButton {
    private let move: () -> Void
    private let delete: () -> Void
    init(title: String, enabled: Bool, move: @escaping () -> Void, delete: @escaping () -> Void, translate: (String, String) -> String) {
        self.move = move
        self.delete = delete
        super.init(frame: .zero, pullsDown: true)
        setAccessibilityLabel(title)
        toolTip = title
        isBordered = false
        focusRingType = .none
        heightAnchor.constraint(equalToConstant: 34).isActive = true
        addItem(withTitle: "⋯")
        menu?.autoenablesItems = false
        for (title, action, enabled) in [(translate("移动到分组", "Move to group"), #selector(movePhrase), enabled),
                                          (translate("删除短语", "Delete phrase"), #selector(deletePhrase), true)] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            menu?.addItem(item)
        }
        widthAnchor.constraint(equalToConstant: 44).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted || window?.firstResponder === self {
            Style.soft.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }
        let attributes: [NSAttributedString.Key: Any] = [.foregroundColor: Style.secondary, .font: NSFont.systemFont(ofSize: 16, weight: .semibold)]
        let dots = "⋯" as NSString
        let size = dots.size(withAttributes: attributes)
        dots.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attributes)
    }
    @objc private func movePhrase() { move() }
    @objc private func deletePhrase() { delete() }
}

private final class PhrasePanel: NSPanel {
    var cancel: (() -> Void)?
    weak var parentForPlacement: NSWindow?
    override func cancelOperation(_ sender: Any?) { cancel?() }

    func resizeToFit() {
        guard let content = contentView?.subviews.first else { return }
        setContentSize(CGSize(width: 400, height: content.fittingSize.height + 48))
        centerDialog(self, relativeTo: parentForPlacement)
        contentView?.layoutSubtreeIfNeeded()
    }
}
