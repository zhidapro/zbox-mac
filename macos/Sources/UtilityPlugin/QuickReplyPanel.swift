import AppKit
import ToolboxCore
import ToolboxUI

final class QuickReplyPanel: Surface, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private unowned let app: UtilityApp
    private let library: ReplyLibrary
    private let search = SearchField()
    private let filter = ReplyGroupPicker()
    private let table = NSTableView()
    private let preview = NSTextView()
    private let previewHeading = label("", size: 12, secondary: true)
    private let empty = label("", secondary: true)
    private var results: [Phrase] = []
    private var group = ""
    private var pendingPaste: (key: UInt16, phrase: String)?
    private var copyButton: ActionButton!
    private var pasteButton: ActionButton!
    private var selected: Phrase? { results.indices.contains(table.selectedRow) ? results[table.selectedRow] : nil }

    init(app: UtilityApp, library: ReplyLibrary) {
        self.app = app
        self.library = library
        super.init(Style.canvas)

        search.delegate = self
        search.heightAnchor.constraint(equalToConstant: 34).isActive = true
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        filter.target = self
        filter.action = #selector(filterChanged)
        filter.widthAnchor.constraint(equalToConstant: 156).isActive = true
        let toolbar = stack([search, filter], vertical: false, spacing: 10)

        table.headerView = nil
        table.backgroundColor = .clear
        table.rowHeight = 48
        table.intercellSpacing = .zero
        table.focusRingType = .none
        table.target = self
        table.doubleAction = #selector(pasteClickedRow)
        table.delegate = self
        table.dataSource = self
        let column = NSTableColumn(identifier: .init("phrase"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle

        let listScroll = NSScrollView()
        listScroll.documentView = table
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        let list = Surface(Style.surface, border: Style.line, radius: 8)
        fill(listScroll, in: list, inset: 1)
        empty.translatesAutoresizingMaskIntoConstraints = false
        list.addSubview(empty)
        empty.centerXAnchor.constraint(equalTo: list.centerXAnchor).isActive = true
        empty.centerYAnchor.constraint(equalTo: list.centerYAnchor).isActive = true
        empty.widthAnchor.constraint(lessThanOrEqualTo: list.widthAnchor, constant: -16).isActive = true

        preview.isEditable = false
        preview.isRichText = false
        preview.font = .systemFont(ofSize: 13)
        preview.textColor = Style.ink
        preview.drawsBackground = false
        preview.textContainerInset = NSSize(width: 4, height: 4)
        preview.isHorizontallyResizable = false
        preview.isVerticallyResizable = true
        preview.autoresizingMask = .width
        preview.textContainer?.widthTracksTextView = true
        let previewScroll = NSScrollView()
        previewScroll.documentView = preview
        previewScroll.drawsBackground = false
        previewScroll.hasVerticalScroller = true
        previewScroll.autohidesScrollers = true
        let previewBody = stack([previewHeading, previewScroll], spacing: 6)
        previewScroll.widthAnchor.constraint(equalTo: previewBody.widthAnchor).isActive = true
        let previewBox = Surface(Style.canvas, border: Style.line, radius: 8)
        fill(previewBody, in: previewBox, inset: 12)

        let panes = stack([list, previewBox], vertical: false, spacing: 10)
        panes.alignment = .top
        list.heightAnchor.constraint(equalTo: panes.heightAnchor).isActive = true
        previewBox.heightAnchor.constraint(equalTo: panes.heightAnchor).isActive = true
        list.widthAnchor.constraint(equalTo: previewBox.widthAnchor, multiplier: 0.85).isActive = true

        let status = label("", size: 11, secondary: true)
        app.status = status
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        copyButton = ActionButton(app.t("复制", "Copy")) { [weak self] in self?.useSelection(paste: false) }
        pasteButton = ActionButton(app.t("粘贴 ↵", "Paste ↵"), primary: true) { [weak self] in self?.useSelection(paste: true) }
        let footer = stack([status, NSView(), copyButton, pasteButton], vertical: false, spacing: 8)
        let body = stack([toolbar, panes, footer], spacing: 10)
        fill(body, in: self, inset: 14)
        for item in body.arrangedSubviews { item.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }
        updateLanguage()
        search.stringValue = app.query
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateLanguage() {
        search.placeholderString = app.t("搜索标题或正文", "Search titles or text")
        search.setAccessibilityLabel(search.placeholderString)
        filter.setAccessibilityLabel(app.t("筛选分组", "Filter by group"))
        table.setAccessibilityLabel(app.t("快捷语结果", "Matching phrases"))
        previewHeading.stringValue = app.t("正文预览", "Preview")
        preview.setAccessibilityLabel(previewHeading.stringValue)
        empty.stringValue = app.t("没有匹配的快捷语", "No matching phrases")
        copyButton.title = app.t("复制", "Copy")
        copyButton.setAccessibilityLabel(copyButton.title)
        pasteButton.title = app.t("粘贴 ↵", "Paste ↵")
        pasteButton.setAccessibilityLabel(app.t("粘贴", "Paste"))
        copyButton.invalidateIntrinsicContentSize()
        pasteButton.invalidateIntrinsicContentSize()
        resetStatus()
    }

    func startSession() {
        app.query = ""
        search.stringValue = ""
        group = ""
        pendingPaste = nil
        table.deselectAll(nil)
        resetStatus()
        refresh()
    }

    func focusSearch() { window?.makeFirstResponder(search) }

    func refresh() {
        group = library.updateGroupPicker(filter, selected: group, includeAll: true)
        updateResults()
    }

    func setQuery(_ query: String) {
        search.stringValue = query
        updateResults()
    }

    func resetStatus() {
        app.status.toolTip = nil
        app.status.stringValue = app.t("按 1–9 粘贴 · ↑ ↓ 选择 · Esc 关闭", "1–9 Paste · ↑ ↓ Select · Esc Close")
    }

    private func updateResults(resetSelection: Bool = false) {
        let previous = resetSelection ? nil : selected?.id
        results = library.matches(query: app.query, group: group)
        table.reloadData()
        empty.isHidden = !results.isEmpty
        if !results.isEmpty {
            select(results.firstIndex { $0.id == previous } ?? 0)
        }
        updatePreview()
    }

    private func select(_ index: Int) {
        guard results.indices.contains(index) else { return }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }

    private func updatePreview() {
        let text = selected?.text ?? ""
        if preview.string != text {
            preview.string = text
            preview.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
        copyButton.isEnabled = selected != nil
        pasteButton.isEnabled = selected != nil && !app.replyPastePending
        pasteButton.tone = pasteButton.isEnabled ? .primary : .standard
    }

    func controlTextDidChange(_ notification: Notification) {
        app.query = search.stringValue
        resetStatus()
        updateResults(resetSelection: true)
    }

    @objc private func filterChanged() {
        group = library.groupID(in: filter)
        resetStatus()
        updateResults(resetSelection: true)
    }

    @objc private func pasteClickedRow() {
        guard results.indices.contains(table.clickedRow), !app.replyPastePending else { return }
        library.copy(results[table.clickedRow], paste: true)
        updatePreview()
    }

    private func useSelection(paste: Bool) {
        guard let selected, !paste || !app.replyPastePending else { return }
        library.copy(selected, paste: paste)
        updatePreview()
    }

    func pasteCompleted() { updatePreview() }

    func cancelPendingPaste() { pendingPaste = nil }

    func handleKey(_ event: NSEvent) -> Bool {
        if event.type == .keyUp {
            guard let pending = pendingPaste, event.keyCode == pending.key else { return false }
            pendingPaste = nil
            if let row = results.firstIndex(where: { $0.id == pending.phrase }) {
                select(row)
                useSelection(paste: true)
            }
            return true
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers.isEmpty, (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        switch event.keyCode {
        case 53:
            window?.performClose(nil)
            return true
        case 125, 126:
            guard !results.isEmpty else { return false }
            select(min(max(table.selectedRow + (event.keyCode == 125 ? 1 : -1), 0), results.count - 1))
            return true
        case 36, 76:
            guard let selected else { return false }
            if !event.isARepeat { pendingPaste = (event.keyCode, selected.id) }
            return true
        default:
            guard let digit = event.characters.flatMap(Int.init), (1...9).contains(digit),
                  results.indices.contains(digit - 1) else { return false }
            if !event.isARepeat { pendingPaste = (event.keyCode, results[digit - 1].id) }
            return true
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableViewSelectionDidChange(_ notification: Notification) { updatePreview() }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        ReplyResultRow()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let phrase = results[row]
        let number = label(row < 9 ? String(row + 1) : "", size: 11, weight: .semibold)
        number.alignment = .center
        number.textColor = Style.link
        let badge = Surface(row < 9 ? Style.soft : .clear, radius: 5)
        fill(number, in: badge, inset: 2)
        badge.widthAnchor.constraint(equalToConstant: 22).isActive = true
        let title = summary(phrase.title, size: 13, weight: .semibold)
        let groupName = library.groups.first(where: { $0.id == phrase.group })?.name ?? ""
        let group = summary(groupName, size: 11, secondary: true)
        let details = stack([title, group], spacing: 3)
        for item in details.arrangedSubviews { item.widthAnchor.constraint(equalTo: details.widthAnchor).isActive = true }
        let cell = NSTableCellView()
        fill(stack([details, NSView(), badge], vertical: false, spacing: 8), in: cell, inset: 6)
        return cell
    }

    private func summary(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let field = label(text, size: size, weight: weight, secondary: secondary)
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byTruncatingTail
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
}

private final class ReplyResultRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        Style.selection.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 2), xRadius: 6, yRadius: 6).fill()
    }
}
