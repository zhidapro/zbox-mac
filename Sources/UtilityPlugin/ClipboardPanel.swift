import AppKit
import os
import ToolboxCore
import ToolboxUI

private final class ClipboardSearchCell: NSSearchFieldCell {
    override func drawInterior(withFrame rect: NSRect, in view: NSView) {
        guard stringValue.isEmpty, (view as? NSTextField)?.currentEditor() == nil else {
            super.drawInterior(withFrame: rect, in: view); return
        }
        // AppKit's unfocused placeholder does not use the field editor's text rect.
        searchButtonCell?.draw(withFrame: searchButtonRect(forBounds: rect), in: view)
        let text = NSAttributedString(string: placeholderString ?? "", attributes: [
            .font: font ?? .systemFont(ofSize: 13), .foregroundColor: NSColor.placeholderTextColor
        ])
        var frame = searchTextRect(forBounds: rect).insetBy(dx: 2, dy: 0)
        frame.size.height = text.size().height; frame.origin.y = rect.midY - frame.height / 2
        text.draw(in: frame)
    }
    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        var text = super.searchTextRect(forBounds: rect)
        let font = font ?? .systemFont(ofSize: 13)
        text.size.height = ceil(font.ascender - font.descender + font.leading)
        text.origin.y = rect.midY - text.height / 2
        return text
    }
    // Borderless search cells otherwise give the field editor the entire control bounds.
    override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
        super.select(withFrame: searchTextRect(forBounds: rect), in: view, editor: editor, delegate: delegate, start: start, length: length)
    }
    override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: searchTextRect(forBounds: rect), in: view, editor: editor, delegate: delegate, event: event)
    }
}

final class ClipboardWindow: NSPanel {
    weak var header: NSView?
    weak var searchBox: NSView?
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, let root = contentView, let header, let searchBox,
           !searchBox.bounds.contains(searchBox.convert(event.locationInWindow, from: nil)) {
            let bounds = root.convert(root.bounds, to: nil)
            let bottom = header.convert(header.bounds, to: nil).minY
            let region = NSRect(x: bounds.minX, y: bottom, width: bounds.width, height: bounds.maxY - bottom)
            if handleTitlebarDrag(event, in: region) { return }
        }
        super.sendEvent(event)
    }
    override func performClose(_ sender: Any?) {
        if delegate?.windowShouldClose?(self) ?? true { close() }
    }
}

private final class ClipboardScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            let maximum = max(0, (documentView?.frame.width ?? 0) - contentView.bounds.width)
            contentView.scroll(to: NSPoint(x: min(maximum, max(0, contentView.bounds.minX - event.scrollingDeltaY)), y: 0))
            reflectScrolledClipView(contentView)
        } else { super.scrollWheel(with: event) }
    }
}

private func clipboardTint(_ kind: String) -> NSColor {
    switch kind {
    case "text": return Style.adaptive(0xEDF4FF, 0x253449)
    case "image": return Style.adaptive(0xEEF8F1, 0x253C32)
    case "files": return Style.adaptive(0xFFF4E6, 0x423627)
    default: return Style.adaptive(0xF1F2F6, 0x2B303B)
    }
}

private final class ClipboardCard: NSView {
    var kind = "text"
    var selected = false { didSet { needsDisplay = true; setAccessibilitySelected(selected) } }
    var hovering = false
    var choose: (() -> Void)?
    var paste: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self); choose?()
        if event.clickCount == 2 { paste?() }
    }
    override func rightMouseDown(with event: NSEvent) { choose?(); super.rightMouseDown(with: event) }
    override func accessibilityPerformPress() -> Bool { choose?(); return true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let color = clipboardTint(kind)
        color.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        let border = selected ? Style.blue : hovering ? Style.muted : Style.line
        border.setStroke(); NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12).stroke()
        if selected {
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 12, yRadius: 12)
            Style.blue.setStroke(); outline.lineWidth = 2; outline.stroke()
        }
    }
}

final class ClipboardPanel: NSObject {
    unowned let app: UtilityApp
    var history: ClipboardHistory { app.clipboard! }
    let categories = ["all", "text", "image", "files"]
    var category = "all"
    var selectedID: String?
    var visibleLimit = 100
    let search = NSSearchField()
    private let scroll = ClipboardScrollView()
    private let list = stack([], vertical: false, spacing: 12)
    private weak var toolbar: NSView?
    private var searchBox: Surface?
    private lazy var scrollHeight = scroll.heightAnchor.constraint(equalToConstant: 236)
    private let count = label("", size: 11, secondary: true)
    private var tabs: [ActionButton] = []
    private var cards: [Int: ClipboardCard] = [:]
    private var cardSlots: [NSView] = []
    private var displayedItems: [ClipboardRecord] = []
    private var boundsObserver: NSObjectProtocol?
    private var reloading = false
    private var refreshAppearance = false
    private var sourceApps: [String: (name: String, icon: NSImage)] = [:]
    private let relativeTime = RelativeDateTimeFormatter()
    private var preview: NSPopover?
    private var outsideClick: Any?
    var previewVisible: Bool { preview?.isShown == true }
    private(set) var results: [ClipboardRecord] = []
    private func filteredRecords() -> [ClipboardRecord] {
        let records = history.records, category = self.category, query = app.query
        if query.isEmpty { return category == "all" ? records : records.filter { $0.kind == category } }
        let matches: @Sendable (ClipboardRecord) -> Bool = { item in
            guard category == "all" || category == item.kind else { return false }
            let names = item.files.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "\n")
            return (item.text + "\n" + names).localizedCaseInsensitiveContains(query)
        }
        // Search immutable slices and restore history order before selection or paste can run.
        let batches = min(8, records.count / 100)
        guard batches > 1 else { return records.filter(matches) }
        let hits = OSAllocatedUnfairLock(initialState: IndexSet())
        DispatchQueue.concurrentPerform(iterations: batches) { batch in
            let first = batch * records.count / batches, end = (batch + 1) * records.count / batches
            let indices = IndexSet((first..<end).filter { matches(records[$0]) })
            hits.withLock { $0.formUnion(indices) }
        }
        return hits.withLock { $0 }.map { records[$0] }
    }
    var selectedIndex: Int { results.firstIndex { $0.id == selectedID } ?? 0 }
    var selected: ClipboardRecord? { results.first { $0.id == selectedID } }
    init(app: UtilityApp) {
        self.app = app; super.init()
        search.cell = ClipboardSearchCell(textCell: "")
        search.isEditable = true; search.isSelectable = true; search.cell?.usesSingleLineMode = true; search.cell?.isScrollable = true
        search.isBordered = false; search.isBezeled = false; search.drawsBackground = false
        search.focusRingType = .none; search.font = .systemFont(ofSize: 13)
        scrollHeight.isActive = true
        scroll.contentView.postsBoundsChangedNotifications = true
        boundsObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            self?.loadVisibleCards()
        }
    }
    deinit {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
    }
    func title(_ kind: String) -> String {
        switch kind {
        case "text": return app.t("文本", "Text")
        case "image": return app.t("图片", "Images")
        case "files": return app.t("文件", "Files")
        default: return app.t("全部", "All")
        }
    }
    func render() {
        guard let window = app.window else { return }
        closePreview(); refreshAppearance = true
        relativeTime.locale = Locale(identifier: app.english ? "en" : "zh_CN"); relativeTime.unitsStyle = .short
        let root = Surface(Style.adaptive(0xF4F6FA, 0x161D28), border: Style.line, radius: 16)
        let body = stack([], spacing: 12); body.distribution = .fill; body.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(body)
        NSLayoutConstraint.activate([body.topAnchor.constraint(equalTo: root.topAnchor, constant: 16), body.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16), body.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16), body.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8)])
        app.content = body
        let heading = label(app.t("多剪切板", "Clipboard"), size: 17, weight: .semibold)
        search.stringValue = app.query; search.placeholderString = app.t("搜索剪贴板历史", "Search clipboard history")
        search.delegate = app; search.sendsSearchStringImmediately = true
        search.setAccessibilityIdentifier("clipboard.search")
        tabs = categories.map { kind in
            let button = ActionButton(title(kind)) { [weak self] in self?.switchCategory(kind) }
            button.tone = .chip; button.backgroundTint = clipboardTint(kind); return button
        }
        let clear = ActionButton(app.t("清空", "Clear"), symbol: "trash") { [weak self] in self?.clear() }; clear.tone = .ghost
        let close = ActionButton(app.t("收起", "Close"), symbol: "close") { [weak self] in self?.dismiss() }; close.tone = .ghost
        let settings = LightAppWindowChrome.settingsButton(english: app.english) { [weak self] in self?.app.showSettings() }
        let trailing = stack([settings, close], vertical: false, spacing: 8)
        for button in [clear, close] { button.iconOnly = true; button.toolTip = button.title }
        let fieldBox = Surface(Style.surface, border: Style.line, radius: 10); searchBox = fieldBox
        fieldBox.setAccessibilityIdentifier("clipboard.search-box")
        search.removeFromSuperview(); search.translatesAutoresizingMaskIntoConstraints = false; fieldBox.addSubview(search)
        let shortcut = label("⌘F", size: 11, secondary: true); shortcut.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        let keycap = Surface(Style.canvas, border: Style.line, radius: 4); fill(shortcut, in: keycap, inset: 3)
        keycap.translatesAutoresizingMaskIntoConstraints = false; fieldBox.addSubview(keycap)
        NSLayoutConstraint.activate([
            fieldBox.widthAnchor.constraint(equalToConstant: 264), fieldBox.heightAnchor.constraint(equalToConstant: 36),
            search.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor, constant: 10), search.trailingAnchor.constraint(equalTo: keycap.leadingAnchor, constant: -6),
            search.centerYAnchor.constraint(equalTo: fieldBox.centerYAnchor), search.heightAnchor.constraint(equalToConstant: 24),
            keycap.trailingAnchor.constraint(equalTo: fieldBox.trailingAnchor, constant: -10), keycap.centerYAnchor.constraint(equalTo: fieldBox.centerYAnchor)
        ])
        let leading = stack([heading, count], vertical: false, spacing: 8)
        let centered = stack([fieldBox] + tabs + [clear], vertical: false, spacing: 8)
        toolbar = centered
        centered.identifier = NSUserInterfaceItemIdentifier("clipboard.toolbar")
        let controls = NSView(); body.addArrangedSubview(controls)
        for view in [leading, centered, trailing] { view.translatesAutoresizingMaskIntoConstraints = false; controls.addSubview(view) }
        NSLayoutConstraint.activate([
            controls.widthAnchor.constraint(equalTo: body.widthAnchor), controls.heightAnchor.constraint(equalToConstant: 36),
            leading.leadingAnchor.constraint(equalTo: controls.leadingAnchor), leading.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
            centered.centerXAnchor.constraint(equalTo: controls.centerXAnchor), centered.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
            centered.leadingAnchor.constraint(greaterThanOrEqualTo: leading.trailingAnchor, constant: 12),
            trailing.trailingAnchor.constraint(equalTo: controls.trailingAnchor), trailing.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
            trailing.leadingAnchor.constraint(greaterThanOrEqualTo: centered.trailingAnchor, constant: 12)
        ])
        scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        let document = FlippedView(); list.removeFromSuperview(); document.addSubview(list); list.translatesAutoresizingMaskIntoConstraints = false
        scroll.removeFromSuperview(); scroll.documentView = document; document.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            document.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor),
            list.leadingAnchor.constraint(equalTo: document.leadingAnchor), list.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            list.topAnchor.constraint(equalTo: document.topAnchor, constant: 2), list.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -8)
        ])
        body.addArrangedSubview(scroll); scroll.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        app.status = label("", size: 11, secondary: true)
        app.status.maximumNumberOfLines = 2; app.status.setContentCompressionResistancePriority(.required, for: .vertical)
        body.addArrangedSubview(app.status); app.status.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        window.contentView = root
        if let panel = window as? ClipboardWindow { panel.header = controls; panel.searchBox = fieldBox }
        reload(); updateSelection(scrollToSelection: true)
        if outsideClick == nil {
            outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                guard let self, let window = app.window, window.isVisible, NSApp.modalWindow == nil else { return }
                let point = NSEvent.mouseLocation
                guard !window.frame.contains(point), preview?.contentViewController?.view.window?.frame.contains(point) != true else { return }
                dismiss(restoreFocus: false)
            }
        }
    }
    func updateSearchFocus(_ focused: Bool) {
        searchBox?.border = focused ? Style.blue : Style.line
        searchBox?.needsDisplay = true
    }
    var layoutMetrics: [String: String] {
        guard let root = app.window?.contentView, let toolbar, let searchBox else { return [:] }
        root.layoutSubtreeIfNeeded()
        var metrics = ["renderedCards": String(cards.count), "toolbarMidX": String(Double(toolbar.convert(toolbar.bounds, to: root).midX)),
                "panelMidX": String(Double(root.bounds.midX)), "searchBoxHeight": String(Double(searchBox.frame.height))]
        if let cell = search.cell as? NSSearchFieldCell {
            let text = cell.searchTextRect(forBounds: search.bounds)
            metrics["searchTextX"] = String(Double(text.minX))
            metrics["searchTextMidY"] = String(Double(text.midY))
            metrics["searchMidY"] = String(Double(search.bounds.midY))
        }
        if let editor = search.currentEditor() {
            let rect = editor.convert(editor.bounds, to: search)
            metrics["searchEditorX"] = String(Double(rect.minX))
            metrics["searchEditorMidY"] = String(Double(rect.midY))
        }
        return metrics
    }
    func setContentHeight(_ height: CGFloat) { scrollHeight.constant = max(100, height - 100) }
    func reload(resetSelection: Bool = false) {
        guard app.window != nil else { return }
        reloading = true
        results = filteredRecords()
        let items = results
        if resetSelection || !items.contains(where: { $0.id == selectedID }) { selectedID = items.first?.id }
        if resetSelection { visibleLimit = 100; scroll.contentView.scroll(to: .zero) }
        closePreview()
        let previous = displayedItems
        displayedItems = Array(items.prefix(visibleLimit))
        let more = items.count > visibleLimit
        let rebuild = refreshAppearance || displayedItems.isEmpty || cardSlots.count != displayedItems.count ||
            (list.arrangedSubviews.count > cardSlots.count) != more
        refreshAppearance = false
        if rebuild {
            list.arrangedSubviews.forEach { list.removeArrangedSubview($0); $0.removeFromSuperview() }
            cards = [:]; cardSlots = []
        } else {
            for index in Array(cards.keys) where !previous.indices.contains(index) || previous[index] != displayedItems[index] {
                cards.removeValue(forKey: index)?.removeFromSuperview()
            }
        }
        count.stringValue = "\(items.count)" + app.t(" 条", " items")
        for (index, tab) in tabs.enumerated() { tab.state = .off; tab.selected = categories[index] == category }
        if items.isEmpty {
            let empty = stack([
                label(app.query.isEmpty ? app.t("还没有这类内容", "No items yet") : app.t("没有找到匹配内容", "No matching items"), size: 18, weight: .medium),
                label(app.query.isEmpty ? app.t("复制文本、图片或文件后，会自动出现在这里。", "Copy text, images or files to see them here.") : app.t("试试其他关键词，或清除搜索。", "Try another keyword or clear your search."), secondary: true)
            ], spacing: 10)
            let container = NSView(); empty.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(empty)
            list.addArrangedSubview(container)
            NSLayoutConstraint.activate([container.widthAnchor.constraint(equalTo: scroll.widthAnchor), container.heightAnchor.constraint(equalTo: list.heightAnchor), empty.centerXAnchor.constraint(equalTo: container.centerXAnchor), empty.centerYAnchor.constraint(equalTo: container.centerYAnchor)])
        }
        // Keep lightweight slots for scrolling, but build content only near the viewport.
        if rebuild {
            for _ in displayedItems {
                let slot = NSView(); cardSlots.append(slot); list.addArrangedSubview(slot)
                slot.widthAnchor.constraint(equalToConstant: 252).isActive = true
                slot.heightAnchor.constraint(equalTo: list.heightAnchor).isActive = true
            }
        }
        if rebuild && more {
            list.addArrangedSubview(ActionButton(app.t("显示更多", "Show more")) { [weak self] in
                guard let self else { return }; visibleLimit += 100; reload()
            })
        }
        app.window?.contentView?.layoutSubtreeIfNeeded()
        reloading = false
        loadVisibleCards()
        updateSelection(scrollToSelection: resetSelection)
        app.status.stringValue = app.t("←→ 选择   ↑↓ 分类   空格 预览   ↩ / 双击 粘贴   1–9 直达   ⌘C 复制   Esc 收起", "←→ Select   ↑↓ Categories   Space Preview   ↩ / Double-click Paste   1–9 Quick paste   ⌘C Copy   Esc Close")
        if app.targetPID == 0 { app.status.stringValue += app.t("  ·  无可回填目标，仅复制", "  ·  No paste target; copy only") }
    }
    private func loadVisibleCards() {
        guard !reloading, let document = scroll.documentView else { return }
        let visible = scroll.documentVisibleRect.insetBy(dx: -264, dy: 0)
        let indices = Set(cardSlots.indices.filter { index in
            cardSlots[index].convert(cardSlots[index].bounds, to: document).intersects(visible)
        })
        for index in Array(cards.keys) where !indices.contains(index) {
            cards.removeValue(forKey: index)?.removeFromSuperview()
        }
        for index in indices.sorted() where cards[index] == nil {
            let card = makeCard(displayedItems[index], index: index)
            card.selected = displayedItems[index].id == selectedID
            cards[index] = card; fill(card, in: cardSlots[index])
        }
    }
    private func makeCard(_ record: ClipboardRecord, index: Int) -> ClipboardCard {
        let card = ClipboardCard(); card.kind = record.kind
        card.setAccessibilityElement(true); card.setAccessibilityRole(.button)
        card.setAccessibilityLabel("\(index + 1) · \(title(record.kind)) · \(record.text.prefix(100))")
        card.setAccessibilityIdentifier("clipboard.card.\(index)")
        card.choose = { [weak self] in self?.select(index) }
        card.paste = { [weak self] in self?.history.performCopy(record, paste: true) }
        let type = label(title(record.kind), size: 12, weight: .semibold); type.textColor = Style.link
        let badge = label(index < 9 ? "\(index + 1)" : "", size: 12, weight: .semibold, secondary: true)
        badge.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let appIcon = NSImageView()
        if sourceApps[record.source] == nil {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: record.source)
            sourceApps[record.source] = (url?.deletingPathExtension().lastPathComponent ?? record.source,
                                       url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle))
        }
        appIcon.image = sourceApps[record.source]?.icon
        appIcon.imageScaling = .scaleProportionallyUpOrDown; appIcon.toolTip = record.source
        appIcon.widthAnchor.constraint(equalToConstant: 24).isActive = true; appIcon.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let top = stack([type, badge, NSView(), appIcon], vertical: false, spacing: 8)
        top.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let body = stack([top], spacing: 10); body.distribution = .fill; fill(body, in: card, inset: 14)
        if let name = record.image {
            let image = NSImageView(); image.imageScaling = .scaleProportionallyUpOrDown
            image.image = history.thumbnail(named: name)
            image.setContentHuggingPriority(.defaultLow, for: .vertical)
            image.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            image.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            image.heightAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
            body.addArrangedSubview(image)
        } else {
            let text = record.kind == "files" ? record.files.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "\n") : record.text
            if record.kind == "files", let path = record.files.first {
                let icon = NSImageView(); icon.image = NSWorkspace.shared.icon(forFile: path); icon.imageScaling = .scaleProportionallyDown
                icon.heightAnchor.constraint(equalToConstant: 62).isActive = true; body.addArrangedSubview(icon)
            }
            let preview = label(String(text.prefix(1800)), size: 14); preview.maximumNumberOfLines = record.kind == "files" ? 3 : max(3, Int((scrollHeight.constant - 116) / 20)); preview.lineBreakMode = .byWordWrapping; preview.preferredMaxLayoutWidth = 224
            preview.heightAnchor.constraint(lessThanOrEqualToConstant: max(60, scrollHeight.constant - 116)).isActive = true
            preview.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            body.addArrangedSubview(preview); body.addArrangedSubview(NSView())
        }
        let source = sourceApps[record.source]?.name ?? record.source
        let metadata = label(record.kind == "text" ? app.t("\(record.text.count) 个字符", "\(record.text.count) characters") : record.kind == "files" ? app.t("\(record.files.count) 个文件", "\(record.files.count) files") : record.text, size: 11, secondary: true)
        let actions = stack([metadata, NSView()], vertical: false, spacing: 4); actions.heightAnchor.constraint(equalToConstant: 32).isActive = true; body.addArrangedSubview(actions)
        let footer = label(source + " · " + relativeTime.localizedString(for: record.date, relativeTo: Date()), size: 10, secondary: true)
        footer.heightAnchor.constraint(equalToConstant: 14).isActive = true; footer.maximumNumberOfLines = 1; footer.lineBreakMode = .byTruncatingMiddle; body.addArrangedSubview(footer)
        for view in body.arrangedSubviews { view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }
        let menu = NSMenu()
        for (name, action) in [(app.t("粘贴", "Paste"), #selector(pasteSelected)), (app.t("复制", "Copy"), #selector(copySelected)), (app.t("预览", "Preview"), #selector(togglePreview)), (app.t("删除", "Delete"), #selector(deleteSelected))] {
            let item = NSMenuItem(title: name, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
        }
        card.menu = menu; return card
    }
    func select(_ index: Int) {
        let items = results; guard !items.isEmpty else { return }
        let next = min(max(index, 0), items.count - 1); selectedID = items[next].id; closePreview()
        if next >= visibleLimit { visibleLimit = ((next / 100) + 1) * 100; reload() }
        updateSelection(scrollToSelection: true)
    }
    private func updateSelection(scrollToSelection: Bool) {
        let index = selectedIndex
        if scrollToSelection, cardSlots.indices.contains(index) {
            app.window?.contentView?.layoutSubtreeIfNeeded(); cardSlots[index].scrollToVisible(cardSlots[index].bounds)
            loadVisibleCards()
        }
        for (offset, card) in cards { card.selected = selectedID != nil && offset == index }
    }
    func switchCategory(_ kind: String) {
        category = kind; app.query = ""; search.stringValue = ""; app.window?.makeFirstResponder(nil); reload(resetSelection: true)
    }
    func searchChanged() { category = "all"; reload(resetSelection: true) }
    @objc func pasteSelected() { if let selected { history.performCopy(selected, paste: true) } }
    @objc func copySelected() { if let selected { history.performCopy(selected, paste: false) } }
    @objc func deleteSelected() {
        guard let selected, presentReminder(title: app.t("删除这条历史？", "Delete this item?"), message: app.t("只删除历史记录和缓存，不会删除原文件。", "Only the history entry and cache are removed. Original files are kept."), primary: app.t("保留", "Keep"), secondary: app.t("删除", "Delete")) else { return }
        history.remove(selected.id)
    }
    private func clear() {
        guard presentReminder(title: app.t("清空所有历史？", "Clear all history?"), message: app.t("历史记录和图片缓存将被清除，原文件不受影响。", "History and cached images will be removed. Original files are kept."), primary: app.t("保留", "Keep"), secondary: app.t("清空", "Clear")) else { return }
        history.clear(); reload(resetSelection: true)
    }
    func closePreview() { preview?.close(); preview = nil }
    @objc func togglePreview() {
        if previewVisible { closePreview(); return }
        guard let record = selected else { return }
        updateSelection(scrollToSelection: true)
        app.window?.contentView?.layoutSubtreeIfNeeded()
        guard let card = cards[selectedIndex] else { return }
        let controller = NSViewController(); controller.view = Surface(Style.surface)
        controller.view.setFrameSize(NSSize(width: 560, height: 340))
        if let name = record.image {
            let image = NSImageView(); image.imageScaling = .scaleProportionallyUpOrDown
            let inset: CGFloat = 16
            let scale = max(2, app.window?.backingScaleFactor ?? 2)
            let maximumPixels = Int(ceil((controller.view.bounds.width - inset * 2) * scale))
            if let bitmap = history.scaledImage(named: name, maximumPixelSize: maximumPixels) {
                image.image = NSImage(cgImage: bitmap, size: .zero)
            }
            fill(image, in: controller.view, inset: inset)
        } else {
            let text = NSTextView(); text.isEditable = false; text.isRichText = false; text.drawsBackground = false
            text.font = .systemFont(ofSize: 14); text.textColor = Style.ink
            text.string = record.kind == "files" ? record.files.joined(separator: "\n") : record.text
            let scroller = NSScrollView(); scroller.hasVerticalScroller = true; scroller.drawsBackground = false; scroller.documentView = text
            fill(scroller, in: controller.view, inset: 16); controller.view.layoutSubtreeIfNeeded()
            text.setFrameSize(scroller.contentSize); text.isVerticallyResizable = true; text.autoresizingMask = [.width]; text.textContainer?.widthTracksTextView = true
        }
        let popover = NSPopover(); popover.contentViewController = controller; popover.behavior = .semitransient; popover.animates = false
        preview = popover; popover.show(relativeTo: card.bounds, of: card, preferredEdge: .maxY)
    }
    func dismiss(restoreFocus: Bool = true) {
        closePreview()
        let target = app.targetPID; app.targetPID = 0; app.window?.performClose(nil)
        if restoreFocus, target != 0, let application = NSRunningApplication(processIdentifier: target) {
            NSApp.yieldActivation(to: application); application.activate(options: [])
        }
    }
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let editing = app.window?.firstResponder as? NSTextView
        if editing?.hasMarkedText() == true { return false }
        if event.keyCode == 53 {
            if previewVisible { closePreview() } else { dismiss() }; return true
        }
        if flags == .command, event.keyCode == 3 { app.window?.makeFirstResponder(search); return true }
        if [36, 76].contains(event.keyCode), flags.isEmpty || flags == .shift {
            if !event.isARepeat { pasteSelected() }; return true
        }
        // Text editing retains digits, arrows, spaces and native copy/select-all shortcuts.
        if editing != nil { return false }
        if flags == .command, event.keyCode == 8 { copySelected(); return true }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 124: select(selectedIndex + 1)
        case 123: select(selectedIndex - 1)
        case 125, 126, 48:
            let step = event.keyCode == 126 ? -1 : 1
            switchCategory(categories[((categories.firstIndex(of: category) ?? 0) + step + categories.count) % categories.count])
        case 49: if !event.isARepeat { togglePreview() }
        case 51, 117: if !event.isARepeat { deleteSelected() }
        default:
            guard !event.isARepeat, let digit = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(digit), results.indices.contains(digit - 1) else { return false }
            history.performCopy(results[digit - 1], paste: true)
        }
        return true
    }
}

extension UtilityApp {
    func positionClipboard(_ values: [String: String], keepScreen: Bool = false) {
        let mouse = CGPoint(x: Double(values["mouseX"] ?? "") ?? Double(NSEvent.mouseLocation.x), y: Double(values["mouseY"] ?? "") ?? Double(NSEvent.mouseLocation.y))
        guard let window, let screen = (keepScreen ? window.screen : nil) ?? NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let work = screen.visibleFrame
        let values = clipboard?.settings ?? [:]
        let width = [60, 75, 90, 100].first { String($0) == values["panelWidth"] } ?? 100
        let height = [300, 356, 440, 520].first { String($0) == values["panelHeight"] } ?? 356
        let size = NSSize(width: min(work.width - 24, max(1040, (work.width - 24) * CGFloat(width) / 100)), height: min(CGFloat(height), work.height - 24))
        clipboardPanel?.setContentHeight(size.height)
        let origin = CGPoint(x: work.midX - size.width / 2, y: work.minY)
        window.setFrame(CGRect(origin: origin, size: size), display: true)
    }
    func renderClipboard() {
        if clipboardPanel == nil { clipboardPanel = ClipboardPanel(app: self) }
        clipboardPanel?.setContentHeight(window?.frame.height ?? 356)
        clipboardPanel?.render()
    }
}
