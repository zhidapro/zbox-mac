import ScreenshotSupport
import AppKit
import ImageIO
import ServiceManagement
import ToolboxCore
import ToolboxUI

final class PageView: NSView { override var isFlipped: Bool { true } }
/// A single owner prevents a delayed exit event from leaving multiple cards highlighted.
final class LightAppHover: NSObject {
    private static weak var current: LightAppHover?
    private weak var view: NSView?
    private var updateImage: ((Bool) -> Void)?
    private(set) var hovered = false

    init(view: NSView, updateImage: ((Bool) -> Void)? = nil) {
        self.view = view; self.updateImage = updateImage
    }
    func configure(_ picture: NSImageView, hoverImage: NSImage?) {
        let normal = picture.image
        updateImage = { [weak picture] active in picture?.image = active ? hoverImage ?? normal : normal }
    }
    func setHovered(_ value: Bool) {
        guard hovered != value else { return }
        if value {
            Self.current?.setHovered(false)
            Self.current = self
        } else if Self.current === self { Self.current = nil }
        hovered = value; updateImage?(value); view?.needsDisplay = true
    }
    static func clear(in window: NSWindow) {
        if current?.view?.window === window { current?.setHovered(false) }
    }
    func updateTrackingAreas(activateOnRefresh: Bool = true) {
        guard let view else { return }
        view.trackingAreas.forEach(view.removeTrackingArea)
        // On recent macOS versions visibleRect can extend beyond an unclipped card's bounds.
        let rect = view.bounds.intersection(view.visibleRect)
        if !rect.isEmpty { view.addTrackingArea(NSTrackingArea(rect: rect, options: [.activeInKeyWindow, .mouseEnteredAndExited], owner: view)) }
        if activateOnRefresh || hovered { refresh() }
    }
    func refresh() {
        guard let view, let window = view.window, window.isKeyWindow, window.isVisible, !view.isHiddenOrHasHiddenAncestor else { setHovered(false); return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setHovered(view.bounds.contains(point) && view.visibleRect.contains(point))
    }
}

final class DiscoveryCard: Surface {
    // Treat the whole card as the details button except for the explicit actions.
    weak var details: NSButton?
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { details?.performClick(nil) }
    }

    lazy var hoverState = LightAppHover(view: self)
    override func updateTrackingAreas() { super.updateTrackingAreas(); hoverState.updateTrackingAreas() }
    override func mouseEntered(with event: NSEvent) { hoverState.refresh() }
    override func mouseExited(with event: NSEvent) { hoverState.setHovered(false) }
    override func viewWillMove(toWindow newWindow: NSWindow?) { hoverState.setHovered(false); super.viewWillMove(toWindow: newWindow) }
    override func draw(_ dirtyRect: NSRect) {
        color = hoverState.hovered ? Style.soft : Style.surface
        super.draw(dirtyRect)
    }
}

final class WindowHeader: Surface {
    private static let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

    override var mouseDownCanMoveWindow: Bool { true }
    override func layout() { super.layout(); centerWindowButtons() }
    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin); centerWindowButtons()
    }
    func centerWindowButtons() {
        // Auto Layout can move a new header before sizing it. Leave AppKit's
        // title bar and its sharing indicator intact until the header is measured.
        guard !bounds.isEmpty, let window, !window.styleMask.contains(.fullScreen),
              let titlebar = window.standardWindowButton(.closeButton)?.superview,
              !titlebar.bounds.isEmpty, let container = titlebar.superview, !container.bounds.isEmpty,
              let frame = container.superview else { return }
        // AppKit only hit-tests the buttons inside the native title bar container.
        // Move it with the buttons so the taller header doesn't put them out of reach.
        let centerY = convert(bounds, to: frame).midY
        if container.frame.midY != centerY {
            container.setFrameOrigin(NSPoint(x: container.frame.minX, y: centerY - container.frame.height / 2))
        }
        for (index, type) in Self.buttonTypes.enumerated() {
            guard let button = window.standardWindowButton(type) else { continue }
            let center = convert(NSPoint(x: 30 + CGFloat(index * 20), y: bounds.midY), to: titlebar)
            button.setFrameOrigin(NSPoint(x: center.x - button.frame.width / 2, y: center.y - button.frame.height / 2))
        }
    }

    func containsWindowButton(at windowPoint: NSPoint) -> Bool {
        Self.buttonTypes.contains { type in
            guard let button = window?.standardWindowButton(type), !button.isHiddenOrHasHiddenAncestor else { return false }
            return button.convert(button.bounds, to: nil).contains(windowPoint)
        }
    }
}

final class LauncherTile: Surface, NSDraggingSource {
    static let type = NSPasteboard.PasteboardType("com.zhida.prototype.launcher")
    static let height: CGFloat = 68
    let id: String
    var open: (() -> Void)?
    var dragEnded: (() -> Void)?
    private let picture = NSImageView()
    private let icon: String
    private let imageForState: (Bool) -> NSImage?
    private lazy var hoverState = LightAppHover(view: self) { [weak self] in self?.refreshImage(hovered: $0) }
    private static weak var clicked: LauncherTile?
    private var pressed = false {
        didSet { needsDisplay = true }
    }
    private var dragged = false
    private var pressLocation = CGPoint.zero
    override var acceptsFirstResponder: Bool { true }
    init(id: String, name: String, icon: String, summary: String = "", imageForState: @escaping (Bool) -> NSImage?,
         shortcut: (title: String, configured: Bool, help: String), shortcutUnavailable: Bool, showsShortcut: Bool) {
        self.id = id; self.icon = icon; self.imageForState = imageForState
        super.init(Style.surface, border: Style.controlBorder, radius: 8)
        setFrameSize(NSSize(width: 238, height: Self.height))
        refreshImage(hovered: false)
        picture.imageScaling = .scaleProportionallyUpOrDown
        let text = hostLabel(name, .headline)
        text.lineBreakMode = .byTruncatingTail; text.maximumNumberOfLines = 1
        let content = stack([text], spacing: 5)
        if showsShortcut {
            let keys = ShortcutLabel(shortcut.title, keyCaps: false, unavailable: shortcutUnavailable)
            if !shortcut.configured {
                keys.font = HostTextStyle.caption.font
                keys.textColor = Style.muted
            }
            keys.identifier = NSUserInterfaceItemIdentifier("launcher.shortcut." + id)
            content.addArrangedSubview(keys)
            setAccessibilityHelp(shortcut.help)
        }
        for field in content.arrangedSubviews {
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            field.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        picture.translatesAutoresizingMaskIntoConstraints = false; addSubview(picture)
        content.translatesAutoresizingMaskIntoConstraints = false; addSubview(content)
        // Give longer localized names room by shrinking the icon in narrow windows.
        let iconWidth = picture.widthAnchor.constraint(equalToConstant: 46)
        iconWidth.priority = .init(999)
        NSLayoutConstraint.activate([
            picture.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            picture.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidth, picture.heightAnchor.constraint(equalTo: picture.widthAnchor),
            content.leadingAnchor.constraint(equalTo: picture.trailingAnchor, constant: 10),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 140),
            content.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        toolTip = [name, summary, showsShortcut ? shortcut.help : ""].filter { !$0.isEmpty }.joined(separator: "\n")
        setAccessibilityLabel(name); setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hoverState.updateTrackingAreas(activateOnRefresh: false)
    }
    // AppKit can synthesize entry on layout and send the first move only to the window.
    static func trackPointer(in window: NSWindow, at location: NSPoint) {
        guard window.isKeyWindow, let root = window.contentView else { return }
        let point = root.superview?.convert(location, from: nil) ?? location
        let hit = root.hitTest(point)
        let tile = hit as? LauncherTile
        if tile !== clicked { clicked = nil }
        guard let tile, tile !== clicked, !tile.pressed, !tile.dragged else {
            // Home search results also include discovery cards with their own hover tracking.
            if hit is DiscoveryCard || hit is NSButton { return }
            LightAppHover.clear(in: window)
            return
        }
        tile.setHovered(true)
    }
    override func mouseExited(with event: NSEvent) {
        if Self.clicked === self, !bounds.contains(convert(event.locationInWindow, from: nil)) { Self.clicked = nil }
        setHovered(false)
    }
    func setHovered(_ value: Bool) { hoverState.setHovered(value) }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            if Self.clicked === self { Self.clicked = nil }
            pressed = false; dragged = false; setHovered(false)
        }
        super.viewWillMove(toWindow: newWindow)
    }
    private func refreshImage(hovered: Bool) {
        picture.image = imageForState(hovered) ?? Assets.toolImage(icon, hovered: hovered)
            ?? NSImage(systemSymbolName: "shippingbox", accessibilityDescription: nil)
    }
    override func draw(_ dirtyRect: NSRect) {
        color = pressed ? Style.adaptive(0xDDE9FF, 0x324A6D) : hoverState.hovered ? Style.selection : Style.surface
        super.draw(dirtyRect)
    }
    override func mouseDown(with event: NSEvent) {
        Self.clicked = self
        if let window { LightAppHover.clear(in: window) }
        window?.makeFirstResponder(self); pressed = true; dragged = false
        pressLocation = event.locationInWindow
    }
    override func mouseUp(with event: NSEvent) {
        pressed = false
        if !dragged, event.clickCount == 1, bounds.contains(convert(event.locationInWindow, from: nil)) { activate() }
    }
    private func activate() {
        setHovered(false)
        displayIfNeeded()
        open?()
    }
    override func accessibilityPerformPress() -> Bool { activate(); return true }
    override func keyDown(with event: NSEvent) { if event.keyCode == 36 || event.keyCode == 49 { activate() } else { super.keyDown(with: event) } }
    override func resignFirstResponder() -> Bool { pressed = false; return super.resignFirstResponder() }
    override func mouseDragged(with event: NSEvent) {
        guard !dragged, hypot(event.locationInWindow.x - pressLocation.x, event.locationInWindow.y - pressLocation.y) >= 4 else { return }; dragged = true
        let item = NSPasteboardItem(); item.setString(id, forType: Self.type)
        let drag = NSDraggingItem(pasteboardWriter: item)
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return }
        cacheDisplay(in: bounds, to: rep); let image = NSImage(size: bounds.size); image.addRepresentation(rep)
        let grip = convert(pressLocation, from: nil), location = convert(event.locationInWindow, from: nil)
        drag.setDraggingFrame(bounds.offsetBy(dx: location.x - grip.x, dy: location.y - grip.y), contents: image)
        let session = beginDraggingSession(with: [drag], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        alphaValue = 0
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        alphaValue = 1; dragged = false; pressed = false; dragEnded?()
    }
}

final class LauncherGrid: NSView {
    private let columns = 4
    private let columnGap: CGFloat = 8
    private let rowGap: CGFloat = 10
    var preview: ((LauncherTile, NSPoint) -> Bool)?
    var drop: (() -> Bool)?
    var cancel: (() -> Void)?

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        let rows = (subviews.count + columns - 1) / columns
        let height = CGFloat(rows) * (LauncherTile.height + rowGap) - rowGap
        return NSSize(width: NSView.noIntrinsicMetric, height: max(0, height))
    }

    // Keep the drag source in the same container when the preview crosses rows.
    func setTiles(_ tiles: [LauncherTile]) {
        subviews = tiles
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let stride = (bounds.width + columnGap) / CGFloat(columns)
        for (index, tile) in subviews.enumerated() {
            let column = CGFloat(index % columns)
            let x = (column * stride).rounded()
            let y = CGFloat(index / columns) * (LauncherTile.height + rowGap)
            let width = ((column + 1) * stride).rounded() - columnGap - x
            tile.frame = NSRect(x: x, y: y, width: width, height: LauncherTile.height)
        }
    }

    func dropIndex(at location: NSPoint) -> Int? {
        layoutSubtreeIfNeeded()
        let point = convert(location, from: nil)
        return subviews.firstIndex { $0.frame.insetBy(dx: -columnGap / 2, dy: -rowGap / 2).contains(point) }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let tile = sender.draggingSource as? LauncherTile,
              preview?(tile, sender.draggingLocation) == true else { return [] }
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { cancel?() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard draggingUpdated(sender) == .move else { return false }
        return drop?() == true
    }
}

final class HostWindow: NSWindow {
    unowned let host: HostApp
    weak var updateButton: ActionButton?
    weak var updateCheckButton: ActionButton?
    private let wechatPopover = NSPopover()
    weak var windowHeader: WindowHeader?
    var modelEditor: UserModelEditor?
    weak var modelEditorView: UserModelEditorView?
    var page = "home"
    private var settingsReturnPage = "my"
    var localInspection: LocalInspection?
    var localReport: (id: String, text: String)?
    var refreshLocalData: (() -> Void)?
    var installedQuery = ""
    var query = ""
    var permissionButtons: [SystemPermission: ActionButton] = [:]
    var welcome = WelcomeSelection()
    var marketView = MarketViewState()
    var marketCategory = 0
    var marketQuery = ""
    var homeQuery = ""
    var usageRange = UsageRange.today
    var usagePlugin: String?
    weak var statisticsPanel: StatisticsPanel?
    var replyLibrary: ReplyLibrary?
    var inputRuleQuery = ""
    var inputRuleFilter: ((String) -> Void)?
    var inputSourceObserver: NSObjectProtocol?
    var replyResults: NSStackView?
    weak var replyFilter: NSPopUpButton?
    weak var replyCount: NSTextField?
    weak var replyFeedback: NSTextField?
    weak var promptCount: NSTextField?
    weak var promptExport: ActionButton?
    private(set) var homeResults: LauncherGrid?
    private weak var homeSearchHeader: NSTextField?
    private weak var homeSuggestions: NSStackView?
    private weak var homeCount: NSTextField?
    weak var homeReorderHint: NSView?
    private var homeTiles: [String: LauncherTile] = [:]
    private var visibleHomeTiles: [LauncherTile] = []
    private var previewMove: (source: String, target: String)?
    private let homeIcons = NSCache<NSString, NSImage>()
    private let loadHomeIcon: (URL) -> NSImage?
    var pendingRuntimeRender = false
    var marketResults: NSStackView?
    var categories: [String: NSView] = [:]
    var scroll: NSScrollView?
    var search: NSSearchField?
    var observer: NSObjectProtocol?
    var settingsBody: NSStackView?
    var categoryList: NSStackView?
    var settingsScroll: NSScrollView?
    var categoryButtons: [String: ActionButton] = [:]
    var selectedSection: String?
    private var renderedPage = ""
    var pluginGroups: [String: NSStackView] = [:]
    private static let productName = "ZBox"
    func t(_ zh: String, _ en: String) -> String { host.context["language"] == "en" ? en : zh }
    init(host: HostApp, loadHomeIcon: @escaping (URL) -> NSImage? = HostWindow.readHomeIcon) {
        self.host = host; self.loadHomeIcon = loadHomeIcon
        super.init(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        homeIcons.countLimit = 128
        isRestorable = false
        title = Self.productName; titleVisibility = .hidden; titlebarAppearsTransparent = true
        minSize = CGSize(width: 900, height: 600); isReleasedWhenClosed = false
        collectionBehavior = .fullScreenNone
        NotificationCenter.default.addObserver(self, selector: #selector(refreshPermissionButtons(_:)), name: NSApplication.didBecomeActiveNotification, object: nil)
        if host.runtime != nil, host.market.needsWelcome { page = "welcome" }
        center(); render()
        WindowPlacement.remember(self, directory: host.runtime.dataRoot.appendingPathComponent("window-state", isDirectory: true))
    }
    deinit { if let inputSourceObserver { DistributedNotificationCenter.default().removeObserver(inputSourceObserver) }; if let observer { NotificationCenter.default.removeObserver(observer) } }
    func refreshUpdate() {
        updateButton?.isHidden = host.updater.release == nil
        updateButton?.toolTip = host.updater.release.map { t("升级到 ZBox \($0.version)", "Update to ZBox \($0.version)") }
        updateCheckButton?.toolTip = host.updater.status
    }
    func navigate(_ requested: String) {
        let destination = isLocalApp(requested) && host.runtime.manifests[requested] == nil ? "details:" + requested : requested
        if destination != page, !leaveUserModelEditor() { return }
        if page == "local:import", destination != page {
            guard localInspection?.committing != true else { return }
            localInspection = nil
            host.advanceImportQueue()
        }
        if destination != page, page.hasPrefix("details:") { localReport = nil }
        if destination != page, host.runtime.manifests[destination] != nil {
            settingsReturnPage = page == "home" || (isLocalApp(destination) && page == "details:" + destination) ? page : "my"
        }
        if destination.hasPrefix("local:restore:"), !page.hasPrefix("details:") {
            marketView.detailsOrigin = "my"
            marketView.originOffset = page == "my" ? scroll?.contentView.bounds.origin : nil
        }
        let backToDetails = (destination == "details:" + page && settingsReturnPage == destination)
            || page.hasPrefix("local:restore:")
        if destination.hasPrefix("details:"), !page.hasPrefix("details:"), !backToDetails {
            let fromList = ["my", "discover", "home"].contains(page)
            marketView.detailsOrigin = fromList ? page : "my"
            marketView.originOffset = fromList ? scroll?.contentView.bounds.origin : nil
        }
        let returning = page.hasPrefix("details:") && destination == marketView.detailsOrigin
        page = destination; query = ""; selectedSection = nil
        if !returning && !page.hasPrefix("details:") { homeQuery = "" }
        if !returning && page == "my" { marketView.filter = .all; installedQuery = "" }
        render()
        if returning, let offset = marketView.originOffset, let scroll {
            scroll.contentView.scroll(to: offset)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        if destination == "discover" { host.market.refresh() }
    }
    override func performClose(_ sender: Any?) { miniaturize(sender) }
    override func close() {
        if let inspection = localInspection {
            if inspection.committing { miniaturize(nil); return }
            localInspection = nil
            host.advanceImportQueue()
        }
        super.close()
    }
    override func resignKey() { LightAppHover.clear(in: self); super.resignKey() }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, [36, 76].contains(event.keyCode),
           (page == "home" && !homeQuery.isEmpty) || (page == "discover" && !marketQuery.isEmpty),
           let editor = search?.currentEditor() as? NSTextView, firstResponder === editor, !editor.hasMarkedText() {
            if page == "home", let first = visibleHomeTiles.first {
                host.launchHomeTool(first.id)
            } else if let first = marketView.firstSearchMatch {
                navigate("details:" + first)
            }
            return
        }
        if page == "home", event.type == .mouseMoved {
            LauncherTile.trackPointer(in: self, at: event.locationInWindow)
        }
        if event.type == .leftMouseDown, let header = windowHeader,
           !header.containsWindowButton(at: event.locationInWindow),
           handleTitlebarDrag(event, in: header.convert(header.bounds, to: nil)) { return }
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let field = firstResponder as? ShortcutField, field.capturing { field.keyDown(with: event); return true }
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           ["w", "m"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "") { miniaturize(nil); return true }
        return super.performKeyEquivalent(with: event)
    }
    func render() {
        pendingRuntimeRender = false
        marketView.reset(for: host.market)
        let editing = search?.currentEditor() as? NSTextView
        let selection = renderedPage == page && firstResponder === editing ? editing?.selectedRange() : nil
        acceptsMouseMovedEvents = page == "home"
        homeTiles.removeAll(); visibleHomeTiles.removeAll(); previewMove = nil
        if let inputSourceObserver { DistributedNotificationCenter.default().removeObserver(inputSourceObserver); self.inputSourceObserver = nil }
        inputRuleFilter = nil
        let preserve = renderedPage == page
        let outerOffset = preserve ? scroll?.contentView.bounds.origin : nil
        let innerOffset = preserve ? settingsScroll?.contentView.bounds.origin : nil
        renderedPage = page
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        categories.removeAll(); categoryButtons.removeAll(); permissionButtons.removeAll()
        settingsBody = nil; categoryList = nil; settingsScroll = nil
        refreshLocalData = nil
        search = nil; homeResults = nil; marketResults = nil; replyResults = nil
        let root = Surface(Style.workspace); root.wantsLayer = true; contentView = root
        let header = makeWindowHeader()
        windowHeader = header; header.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor), header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        ])
        if page == "welcome" {
            renderWelcome(in: root, below: header)
            root.layoutSubtreeIfNeeded()
            if let outerOffset, let scroll {
                scroll.contentView.scroll(to: outerOffset)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            return
        }
        if renderLocalPage(in: root, below: header) {
            root.layoutSubtreeIfNeeded()
            if let outerOffset, let scroll {
                scroll.contentView.scroll(to: outerOffset)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            root.display()
            return
        }
        let body = stack([], spacing: 24); body.translatesAutoresizingMaskIntoConstraints = false
        if page == "general" || host.runtime.names[page] != nil {
            scroll = nil
            root.addSubview(body)
            NSLayoutConstraint.activate([
                body.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 32),
                body.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -32),
                body.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 24),
                body.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
            ])
            let previousSection = selectedSection
            if page == "general" { general(body) } else { pluginSettings(body, id: page) }
            root.layoutSubtreeIfNeeded()
            if let innerOffset, let settingsScroll {
                settingsScroll.contentView.scroll(to: innerOffset)
                settingsScroll.reflectScrolledClipView(settingsScroll.contentView)
                updateCategorySelection(preferred: previousSection)
            }
            root.display()
            return
        }

        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay; scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(scroll); self.scroll = scroll
        let document = PageView(); scroll.documentView = document; document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(body)
        let pageHeader = stack([], spacing: body.spacing)
        let hasPageHeader = ["home", "my", "discover", "statistics"].contains(page)
        if hasPageHeader {
            pageHeader.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(pageHeader)
            NSLayoutConstraint.activate([
                pageHeader.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 32),
                pageHeader.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -32),
                pageHeader.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 24)
            ])
        }
        let hasFooter = ["home", "discover", "my"].contains(page)
        if hasFooter {
            let footer = page == "home" ? homeFooter() : marketFooter(discover: page == "discover")
            footer.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(footer)
            let divider = Surface(Style.line); divider.translatesAutoresizingMaskIntoConstraints = false; footer.addSubview(divider)
            NSLayoutConstraint.activate([
                footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 32),
                footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -32),
                footer.bottomAnchor.constraint(equalTo: root.bottomAnchor), footer.heightAnchor.constraint(equalToConstant: page == "discover" ? 58 : 59),
                divider.topAnchor.constraint(equalTo: footer.topAnchor), divider.heightAnchor.constraint(equalToConstant: 1),
                divider.leadingAnchor.constraint(equalTo: footer.leadingAnchor), divider.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
                scroll.bottomAnchor.constraint(equalTo: footer.topAnchor)
            ])
        } else { scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor).isActive = true }
        let headerGap: CGFloat = page == "discover" ? 17 : ["home", "statistics"].contains(page) ? 24 : 0
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: hasPageHeader ? pageHeader.bottomAnchor : header.bottomAnchor, constant: headerGap),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            body.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 32),
            body.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -32),
            body.topAnchor.constraint(equalTo: document.topAnchor, constant: hasPageHeader ? 0 : 24),
            body.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: hasFooter ? 0 : -24)
        ])
        if page == "home" { home(body, header: pageHeader) }
        else if page == "my" { my(body, header: pageHeader) }
        else if page == "discover" { discover(body, header: pageHeader) }
        else if page.hasPrefix("details:") { pluginDetails(body, id: String(page.dropFirst(8))) }
        else if page == "statistics" { statistics(body, header: pageHeader) }
        else if page == "about" { about(body) }
        else if page == "feedback" { feedback(body) }
        root.layoutSubtreeIfNeeded()
        if let outerOffset { scroll.contentView.scroll(to: outerOffset); scroll.reflectScrolledClipView(scroll.contentView) }
        if let selection, let search, NSMaxRange(selection) <= (search.stringValue as NSString).length {
            makeFirstResponder(search)
            (search.currentEditor() as? NSTextView)?.setSelectedRange(selection)
        }
        root.display()
    }
    func line(in parent: NSView, horizontal: Bool = true) {
        let line = Surface(Style.line); line.translatesAutoresizingMaskIntoConstraints = false; parent.addSubview(line)
        NSLayoutConstraint.activate(horizontal ? [line.leadingAnchor.constraint(equalTo: parent.leadingAnchor), line.trailingAnchor.constraint(equalTo: parent.trailingAnchor), line.bottomAnchor.constraint(equalTo: parent.bottomAnchor), line.heightAnchor.constraint(equalToConstant: 1)] : [line.topAnchor.constraint(equalTo: parent.topAnchor), line.bottomAnchor.constraint(equalTo: parent.bottomAnchor), line.trailingAnchor.constraint(equalTo: parent.trailingAnchor), line.widthAnchor.constraint(equalToConstant: 1)])
    }
    func add(_ view: NSView, to body: NSStackView) { body.addArrangedSubview(view); view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }
    func heading(_ text: String, _ subtitle: String) -> NSView { stack([hostLabel(text, .pageTitle), hostLabel(subtitle, .subtitle)], spacing: 7) }
    func title(_ body: NSStackView, _ title: String, _ subtitle: String) { add(heading(title, subtitle), to: body) }
    func grid(_ views: [NSView], columns: Int, gap: CGFloat = 12) -> NSView {
        let rows = stack([], spacing: gap)
        for start in stride(from: 0, to: views.count, by: columns) {
            let items = (0..<columns).map { start + $0 < views.count ? views[start + $0] : NSView() }
            let row = stack(items, vertical: false, spacing: gap); row.distribution = .fillEqually
            add(row, to: rows)
        }
        return rows
    }
    func searchField(_ placeholder: String, value: String, action: Selector) -> NSSearchField {
        let search = SearchField(); search.placeholderString = placeholder; search.stringValue = value
        search.target = self; search.action = action; search.sendsWholeSearchString = false; search.sendsSearchStringImmediately = true; search.controlSize = .large
        search.setAccessibilityLabel(placeholder)
        search.font = HostTextStyle.subtitle.font
        search.widthAnchor.constraint(equalToConstant: 232).isActive = true
        search.heightAnchor.constraint(equalToConstant: 36).isActive = true
        return search
    }
    func home(_ body: NSStackView, header: NSStackView) {
        let search = searchField(t("搜索轻应用", "Search light apps"), value: homeQuery, action: #selector(searchHome(_:))); self.search = search
        let count = hostLabel("", .subtitle); count.textColor = Style.muted; homeCount = count
        let title = stack([hostLabel(t("轻应用", "Light apps"), .pageTitle), count], vertical: false, spacing: 8)
        title.alignment = .firstBaseline
        let bar = stack([title, NSView(), search, addLightAppTile()], vertical: false, spacing: 12)
        bar.heightAnchor.constraint(equalToConstant: 36).isActive = true; add(bar, to: header)
        body.spacing = 16
        let results = LauncherGrid()
        results.registerForDraggedTypes([LauncherTile.type])
        results.preview = { [weak self] in self?.previewHomeDrag($0, at: $1) ?? false }
        results.drop = { [weak self] in self?.finishHomeDrag(commit: true) ?? false }
        results.cancel = { [weak self] in _ = self?.finishHomeDrag(commit: false) }
        let section = hostLabel("", .tableHeader)
        homeSearchHeader = section; add(section, to: body)
        homeResults = results; add(results, to: body)
        let suggestions = stack([], spacing: 12)
        homeSuggestions = suggestions; add(suggestions, to: body)
        updateHomeTools()
    }
    @objc func searchHome(_ field: NSSearchField) {
        homeQuery = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        updateHomeTools()
        scroll?.contentView.scroll(to: .zero)
    }
    func homeShortcut(_ id: String) -> (title: String, configured: Bool, help: String) {
        if id == "official.input-source" { return (t("进入设置", "Settings"), false, t("管理应用输入法规则。", "Manage input source rules.")) }
        if id == "official.switch" {
            return (t("按应用设置", "Per app"), false, t("在应用快捷键中，为各应用分别设置快捷键。", "Configure shortcuts for individual apps in App shortcuts."))
        }
        if ["official.layout", "official.recorder"].contains(id) {
            return (t("按动作设置", "Per action"), false, t("在应用快捷键中，为各动作分别设置快捷键；无统一打开快捷键。", "Configure shortcuts for individual actions; no single opening shortcut is available."))
        }
        guard let binding = host.preferences.shortcuts[id] else {
            return (t("未设置", "Not set"), false, t("尚未设置；可到此轻应用的应用快捷键中设置。", "No shortcut configured; set one in this light app’s App shortcuts."))
        }
        let action: String
        switch id {
        case "official.screenshot": action = t("开始截图", "Start a screenshot")
        case "official.capture-pin": action = t("开始截屏贴图", "Capture and pin")
        case "official.recording": action = t("开始录屏", "Start screen recording")
        case "official.colorpicker": action = t("开始取色", "Pick a color")
        case "official.pin": action = t("从剪贴板创建贴图", "Pin an image from the clipboard")
        case "official.clipboard": action = t("打开 / 收起多剪切板面板", "Show / hide the clipboard panel")
        case "official.reply": action = t("打开快捷回复面板", "Open the quick reply panel")
        default: action = t("打开轻应用窗口", "Open the light app window")
        }
        let failure = host.shortcutFailures[id] == nil ? "" : t("（当前不可用，请到应用快捷键中修改）", " (unavailable; edit in App shortcuts)")
        return (binding.displayTitle, true, binding.displayTitle + " · " + action + failure)
    }
    func updateHomeTools() {
        guard let grid = homeResults else { return }
        let installed = host.preferences.order.filter {
            host.runtime.states[$0]?.installed == true && (host.runtime.states[$0]?.enabled == true || HostTools.entry($0) == .settings)
        }
        let names = host.runtime.names
        let ids = installed.filter { matchesMarketApp($0, query: homeQuery, name: names[$0]) }
        homeCount?.stringValue = String(ids.count)
        homeReorderHint?.isHidden = ids.count < 2
        let searching = !homeQuery.isEmpty
        homeSearchHeader?.isHidden = !searching || ids.isEmpty
        homeSearchHeader?.stringValue = t("已安装", "Installed") + " · \(ids.count)"
        grid.isHidden = ids.isEmpty
        if let suggestions = homeSuggestions {
            homeRecommendations(suggestions, hasTiles: !ids.isEmpty)
        }
        let showsShortcuts = host.preferences.showHomeShortcuts != false
        visibleHomeTiles = ids.map { id in
            if let tile = homeTiles[id] { return tile }
            var shortcut = host.runtime.states[id]?.enabled == false
                ? (title: t("已停用 · 设置", "Disabled · Settings"), configured: false, help: t("可打开设置。", "Open settings."))
                : homeShortcut(id)
            let manifest = host.runtime.manifests[id], root = host.runtime.package(id)
            let local = isLocalApp(id)
            var summary = HostTools.byID[id].map(marketCaption) ?? manifest?.localizedSummary(localLanguage) ?? ""
            if local {
                summary = id + "\n" + summary
                shortcut.title = t("本地", "Local") + (showsShortcuts ? " · " + shortcut.title : "")
            }
            let tile = LauncherTile(id: id, name: marketName(id, installed: names[id]), icon: HostTools.icons[id] ?? "box",
                                    summary: summary, imageForState: { [weak self] hovered in
                if let icon = HostTools.byID[id]?.icon, let image = Assets.toolImage(icon, hovered: hovered) { return image }
                return self?.homeImage(manifest, root: root, hovered: hovered)
            }, shortcut: shortcut, shortcutUnavailable: shortcut.configured && host.shortcutFailures[id] != nil, showsShortcut: showsShortcuts || local)
            tile.open = { [weak self] in self?.host.launchHomeTool(id) }
            tile.dragEnded = { [weak self] in _ = self?.finishHomeDrag(commit: false) }
            homeTiles[id] = tile
            return tile
        }
        previewMove = nil
        grid.setTiles(visibleHomeTiles)
    }

    func previewHomeDrag(_ source: LauncherTile, at location: NSPoint) -> Bool {
        guard let grid = homeResults, let from = visibleHomeTiles.firstIndex(of: source) else { return false }
        guard let to = grid.dropIndex(at: location) else { finishHomeDrag(commit: false); return false }
        let target = visibleHomeTiles[to].id
        if previewMove?.source == source.id && previewMove?.target == target { return true }
        var preview = visibleHomeTiles
        preview.remove(at: from); preview.insert(source, at: to)
        previewMove = (source.id, target)
        grid.setTiles(preview)
        return true
    }

    @discardableResult
    func finishHomeDrag(commit: Bool) -> Bool {
        guard let move = previewMove, let grid = homeResults else { return false }
        previewMove = nil
        if commit, move.source != move.target,
           let target = host.preferences.order.firstIndex(of: move.target),
           let from = host.preferences.order.firstIndex(of: move.source) {
            host.preferences.order.remove(at: from); host.preferences.order.insert(move.source, at: target)
            host.savePreferences(); updateHomeTools()
        } else { grid.setTiles(visibleHomeTiles) }
        return true
    }
    func invalidateHomeIcons() { homeIcons.removeAllObjects() }

    static func readHomeIcon(_ file: URL) -> NSImage? {
        guard file.pathExtension.lowercased() == "png" else { return NSImage(contentsOf: file) }
        // Decode once at icon resolution, including for imported high-resolution PNGs.
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 120
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: bitmap, size: .zero)
    }

    private func homeImage(_ manifest: Manifest?, root: URL, hovered: Bool) -> NSImage? {
        guard let manifest else { return nil }
        func load(_ path: String?) -> NSImage? {
            guard let path else { return nil }
            let key = "\(root.path)/\(manifest.version ?? "")/\(path)" as NSString
            if let cached = homeIcons.object(forKey: key) { return cached }
            let base = root.resolvingSymlinksInPath().standardizedFileURL
            let file = base.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
            guard file.path.hasPrefix(base.path + "/"),
                  let image = loadHomeIcon(file) else { return nil }
            homeIcons.setObject(image, forKey: key)
            return image
        }
        return load(manifest.iconPath(hovered: hovered))
            ?? (hovered ? homeImage(manifest, root: root, hovered: false) : nil)
    }
    func pluginImage(_ id: String, hovered: Bool = false) -> NSImage? {
        if let icon = HostTools.byID[id]?.icon, let image = Assets.toolImage(icon, hovered: hovered) { return image }
        guard let manifest = host.runtime.manifests[id] else { return nil }
        return Assets.packageImage(manifest, root: host.runtime.package(id), hovered: hovered)
    }
    func back(_ body: NSStackView) {
        let destination = host.runtime.manifests[page] != nil ? settingsReturnPage : "my"
        let title = destination.hasPrefix("details:") ? t("返回详情", "Back to details") :
            destination == "home" ? t("返回首页", "Back to Home") : t("返回我的", "Back to My")
        let button = ActionButton(title, symbol: "back") { [weak self] in self?.navigate(destination) }; button.tone = .text
        if ["official.prompt-library", "official.computer-info"].contains(page), let app = HostTools.byID[page] {
            let open = ActionButton(t("打开" + app.name, "Open " + app.english)) { [weak self] in self?.host.launchHomeTool(app.id) }
            open.identifier = NSUserInterfaceItemIdentifier(String(app.id.dropFirst("official.".count)) + ".open")
            open.isEnabled = host.runtime.states[page]?.installed == true && host.runtime.states[page]?.enabled == true
            let header = stack([button, NSView(), open], vertical: false)
            add(header, to: body); body.setCustomSpacing(24, after: header)
        } else {
            body.addArrangedSubview(button); body.setCustomSpacing(24, after: button)
        }
    }
    func backAndSearch(_ body: NSStackView, title: String, subtitle: String) {
        let search = searchField(t("搜索本页设置", "Search this page"), value: query, action: #selector(searchPage(_:))); self.search = search
        if page == "general" {
            let goBack = ActionButton(t("返回我的", "Back to My"), symbol: "back") { [weak self] in self?.navigate("my") }
            goBack.iconOnly = true; goBack.tone = .ghost; goBack.glyphSize = 21; goBack.toolTip = goBack.title
            goBack.widthAnchor.constraint(equalToConstant: 22).isActive = true
            let heading = hostLabel(title, .pageTitle); heading.toolTip = subtitle
            let bar = stack([goBack, heading, NSView(), search], vertical: false, spacing: 12)
            bar.heightAnchor.constraint(equalToConstant: 36).isActive = true; add(bar, to: body)
        } else {
            back(body)
            let text = heading(title, subtitle)
            if isLocalApp(page), let name = (text as? NSStackView)?.arrangedSubviews.first as? NSTextField {
                name.maximumNumberOfLines = 1
                name.lineBreakMode = .byTruncatingTail
                name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                name.toolTip = title
            }
            add(stack([text, NSView(), search], vertical: false, spacing: 20), to: body)
        }
        let categoryBox = NSView()
        // Allow the longest English group name to fit at the selected weight.
        let columnWidth: CGFloat = host.context["language"] == "en" ? 232 : 197
        categoryBox.widthAnchor.constraint(equalToConstant: columnWidth).isActive = true
        let links = stack([], spacing: 6); links.translatesAutoresizingMaskIntoConstraints = false; categoryBox.addSubview(links)
        NSLayoutConstraint.activate([links.leadingAnchor.constraint(equalTo: categoryBox.leadingAnchor), links.trailingAnchor.constraint(equalTo: categoryBox.trailingAnchor, constant: -19), links.topAnchor.constraint(equalTo: categoryBox.topAnchor)])
        line(in: categoryBox, horizontal: false)
        let settingsScroll = NSScrollView(); settingsScroll.hasVerticalScroller = true; settingsScroll.autohidesScrollers = true; settingsScroll.scrollerStyle = .overlay; settingsScroll.drawsBackground = false
        let document = PageView(); settingsScroll.documentView = document; document.translatesAutoresizingMaskIntoConstraints = false
        let details = stack([], spacing: page == "general" ? 21 : 28); details.translatesAutoresizingMaskIntoConstraints = false; document.addSubview(details)
        NSLayoutConstraint.activate([document.widthAnchor.constraint(equalTo: settingsScroll.contentView.widthAnchor), details.topAnchor.constraint(equalTo: document.topAnchor), details.leadingAnchor.constraint(equalTo: document.leadingAnchor), details.trailingAnchor.constraint(equalTo: document.trailingAnchor), details.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -16)])
        let surface = stack([categoryBox, settingsScroll], vertical: false, spacing: 32); surface.alignment = .top
        add(surface, to: body)
        categoryBox.heightAnchor.constraint(equalTo: surface.heightAnchor).isActive = true
        settingsScroll.heightAnchor.constraint(equalTo: surface.heightAnchor).isActive = true
        settingsScroll.widthAnchor.constraint(equalTo: surface.widthAnchor, constant: -columnWidth - 32).isActive = true
        settingsBody = details; categoryList = links; self.settingsScroll = settingsScroll
    }
    @objc func searchPage(_ field: NSSearchField) {
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value != query else { return }
        query = value; selectedSection = nil; replyResults = nil
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        categories.removeAll(); categoryButtons.removeAll(); permissionButtons.removeAll()
        for stack in [settingsBody, categoryList].compactMap({ $0 }) {
            stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        }
        settingsScroll?.contentView.scroll(to: .zero)
        if page == "general" { generalSettings() } else { pluginSettingsContent(page) }
    }
    func matches(_ text: String) -> Bool { query.isEmpty || text.localizedCaseInsensitiveContains(query) }
    func pluginRows(_ title: String, _ rows: [(String, String, NSView)], to body: NSStackView, icons: [String] = []) {
        let indexes = rows.indices.filter { matches(title + " " + rows[$0].0 + " " + rows[$0].1) || containsMatch(rows[$0].2) }
        guard !indexes.isEmpty else { return }
        let routed = !["home", "general", "my", "discover", "statistics", "about", "feedback"].contains(page)
        let grouped = Dictionary(grouping: indexes) { index -> String in
            let row = rows[index]
            if title == t("系统权限", "System permissions") { return title }
            if row.0.contains("提醒") || row.0.contains("Confirm before") { return t("应用提醒", "App reminders") }
            if ["底部窗口", "Bottom panel", "浮窗与操作", "外观界面"].contains(title) { return t("外观界面", "Appearance") }
            if ["历史保留", "Retention"].contains(title) { return t("应用数据", "App data") }
            return t("基础设置", "Basic settings")
        }
        for key in grouped.keys.sorted() {
            let destination = routed && key != t("基础设置", "Basic settings") ? pluginGroup(key) : body
            if title != key { destination.addArrangedSubview(hostLabel(title, .tableHeader)) }
            let indices = grouped[key]!
            add(rowGroup(indices.map { rows[$0] }, icons: indices.compactMap { $0 < icons.count ? icons[$0] : nil }), to: destination)
        }
    }
    func section(_ title: String, subtitle: String, rows: [(String, String, NSView)], applicationShortcuts: Bool = false) {
        let filtered = rows.filter { matches(title + " " + subtitle + " " + $0.0 + " " + $0.1) }
        guard !filtered.isEmpty, let target = settingsBody else { return }
        let group = stack([], spacing: page == "general" ? 0 : 12)
        if page == "general" {
            let heading = hostLabel(title, .sectionTitle)
            let bar = stack([heading, NSView()], vertical: false, spacing: 0)
            bar.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
            bar.toolTip = subtitle; bar.setAccessibilityHelp(subtitle)
            add(listHeader(bar, height: 37), to: group)
        } else {
            group.addArrangedSubview(hostLabel(title, .sectionTitle))
            group.addArrangedSubview(hostLabel(subtitle, .detail))
        }
        add(rowGroup(filtered, applicationShortcuts: applicationShortcuts), to: group); add(group, to: target); categories[title] = group
    }
    func rowGroup(_ rows: [(String, String, NSView)], icons: [String] = [], applicationShortcuts: Bool = false) -> NSView {
        let panel = Surface(Style.surface, border: page == "general" ? nil : Style.line, radius: 9)
        let inset: CGFloat = page == "general" ? 0 : 19
        let contents = stack([], spacing: 0); contents.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(contents)
        NSLayoutConstraint.activate([contents.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: inset), contents.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -inset), contents.topAnchor.constraint(equalTo: panel.topAnchor), contents.bottomAnchor.constraint(equalTo: panel.bottomAnchor)])
        for (index, item) in rows.enumerated() {
            add(row(item.0, applicationShortcuts ? "" : item.1, item.2, icon: index < icons.count ? icons[index] : nil, leadingIcon: applicationShortcuts ? applicationIcon(item.1) : nil), to: contents)
            if index < rows.count - 1 { let divider = Surface(Style.line); divider.heightAnchor.constraint(equalToConstant: 1).isActive = true; add(divider, to: contents) }
        }
        return panel
    }
    func row(_ title: String, _ description: String, _ control: NSView, icon: String? = nil, leadingIcon: NSView? = nil) -> NSView {
        let general = page == "general"
        let inset: CGFloat = general ? 16 : 0
        let padding: CGFloat = general ? 9 : 13
        let text = stack([hostLabel(title, .rowTitle)], spacing: 4)
        if !description.isEmpty { text.addArrangedSubview(hostLabel(description, .detail)) }
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for view in text.arrangedSubviews { view.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true }
        control.setContentHuggingPriority(.required, for: .horizontal); control.setContentCompressionResistancePriority(.required, for: .horizontal)
        let hasFixedWidth = control.constraints.contains {
            $0.isActive && $0.firstItem === control && $0.firstAttribute == .width &&
                $0.relation == .equal && $0.secondItem == nil && $0.priority == .required
        }
        if !hasFixedWidth { control.widthAnchor.constraint(equalToConstant: ceil(control.fittingSize.width)).isActive = true }
        control.setAccessibilityLabel(title)
        let container = NSView(); text.translatesAutoresizingMaskIntoConstraints = false; control.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(text); container.addSubview(control)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: inset + (leadingIcon != nil ? 40 : icon == nil ? 0 : 64)),
            text.trailingAnchor.constraint(equalTo: control.leadingAnchor, constant: -20),
            text.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: padding),
            text.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -padding),
            text.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            control.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset), control.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            control.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 8), control.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -8),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: general ? 61 : icon == nil ? 63 : 88)
        ])
        if let picture = leadingIcon ?? icon.map({ toolIcon($0, size: 44) }) {
            picture.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(picture)
            NSLayoutConstraint.activate([picture.leadingAnchor.constraint(equalTo: container.leadingAnchor), picture.centerYAnchor.constraint(equalTo: container.centerYAnchor)])
        }
        return container
    }
    func toggle(_ value: Bool, action: @escaping (Bool) -> Void) -> NSView { Toggle(value, action: action) }
    func shortcut(_ id: String) -> NSView {
        let field = ShortcutField(host.preferences.shortcuts[id]?.displayTitle ?? t("未设置", "Not set"))
        field.recordingPrompt = t("请按组合键…", "Press keys…")
        field.hasShortcut = host.preferences.shortcuts[id] != nil
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.toolTip = t("点击录入快捷键；录入时 × 或 Esc 取消，未录入时 × 清除；Delete 清除。", "Click to record; × or Esc cancels recording. Otherwise × clears the shortcut. Delete also clears.")
        field.cleared = { [weak self] in self?.host.clearShortcut(id) }
        field.saved = { [weak self] code, flags, key in
            guard let self else { return false }
            var prefix = ""; if flags.contains(.control) { prefix += "⌃ " }; if flags.contains(.option) { prefix += "⌥ " }
            if flags.contains(.shift) { prefix += "⇧ " }; if flags.contains(.command) { prefix += "⌘ " }
            return host.bind(id, code: code, flags: flags, display: prefix + key)
        }
        let clearTitle = t("清除快捷键", "Clear shortcut"), cancelTitle = t("取消录入", "Cancel recording")
        let clear = ActionButton(clearTitle, symbol: "close") { [weak field] in
            guard let field else { return }
            if field.capturing { field.window?.makeFirstResponder(nil) }
            else { field.cleared?() }
        }
        clear.iconOnly = true; clear.tone = .ghost; clear.toolTip = clearTitle
        clear.identifier = NSUserInterfaceItemIdentifier("shortcut.clear." + id)
        clear.isEnabled = field.hasShortcut
        field.captureChanged = { [weak field, weak clear] capturing in
            guard let field, let clear else { return }
            clear.isEnabled = capturing || field.hasShortcut
            // Keep the recording field focused until the cancel action runs.
            clear.refusesFirstResponder = capturing
            clear.title = capturing ? cancelTitle : clearTitle
            clear.toolTip = clear.title; clear.setAccessibilityLabel(clear.title)
        }
        clear.widthAnchor.constraint(equalToConstant: 32).isActive = true
        clear.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return stack([field, clear], vertical: false, spacing: 6)
    }
    func general(_ body: NSStackView) {
        backAndSearch(body, title: t("通用设置", "General settings"), subtitle: t("按你的习惯，调整工作方式。", "Make your workspace feel right."))
        generalSettings()
    }
    func generalSettings() {
        let automaticUpdates = toggle(host.preferences.automaticUpdateChecks != false) { [weak self] in
            self?.host.preferences.automaticUpdateChecks = $0; self?.host.savePreferences()
            self?.host.updater.synchronizeAutomaticChecks()
        }
        automaticUpdates.identifier = NSUserInterfaceItemIdentifier("general.automaticUpdateChecks")
        section(t("启动与后台", "Startup & background"), subtitle: t("管理启动方式和后台运行行为。", "Choose how the app starts and runs in the background."), rows: [
            (t("随系统启动", "Launch at sign-in"), t("登录后在后台启动 ZBox，不打开主窗口。", "Start in the background without opening the main window."), toggle(SMAppService.mainApp.status == .enabled) { value in
                do { if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { showError("登录项设置失败：\(error.localizedDescription)") }
            }),
            (t("在后台保持运行", "Keep running in the background"), t("关闭主窗口后，已启用的轻应用仍可使用。", "Keep enabled tools available after closing the main window."), toggle(host.preferences.background) { [weak self] in self?.host.preferences.background = $0; self?.host.savePreferences() }),
            (t("显示菜单栏图标", "Show menu bar icon"), t("从菜单栏打开主窗口或退出 ZBox。", "Open the main window or quit from the menu bar."), toggle(host.preferences.menuBar) { [weak self] in self?.host.preferences.menuBar = $0; self?.host.savePreferences() }),
            (t("自动检查更新", "Automatically check for updates"), t("每天检查一次 ZBox 新版本。", "Automatically check for new ZBox versions once a day. Manual checks remain available when off."), automaticUpdates)
        ])
        section(t("通用快捷键", "General shortcuts"), subtitle: t("轻应用的快捷键请在“我的 → 对应轻应用 → 应用快捷键”中设置。", "Manage ZBox actions here. Each light app has its own shortcuts."), rows: [(t("唤醒主窗口", "Open main window"), t("在其他应用中也能用这个快捷键打开 ZBox。", "Open ZBox from any app."), shortcut("host"))])
        section(t("桌面浮窗", "Desktop launcher"), subtitle: t("点击唤出、拖动移动、长按截图、拖入文件。", "Click to open, drag to move, hold to capture, or drop files."), rows: [
            (t("显示桌面浮窗", "Show desktop launcher"), t("点击浮窗唤醒主窗口，拖动可调整位置。", "Drag and leave the launcher anywhere on your screen."), toggle(host.preferences.floatingLauncher == true) { [weak self] in self?.host.preferences.floatingLauncher = $0; self?.host.savePreferences() })
        ])
        section(t("系统权限", "System permissions"),
                subtitle: t("授权仅在使用相关功能时请求。轻应用独立请求的权限请在系统设置中核对。", "Access is requested when you use a feature. Verify access for independent light apps in System Settings."),
                rows: permissionRows())
        let theme = Popup([(t("跟随系统", "System"), "system"), (t("浅色", "Light"), "light"), (t("深色", "Dark"), "dark")], selected: host.preferences.theme) { [weak self] in self?.host.preferences.theme = $0; self?.host.savePreferences(); self?.render() }
        theme.identifier = NSUserInterfaceItemIdentifier("general.theme")
        let language = Popup([(t("跟随系统", "System"), "auto"), ("简体中文", "zh-CN"), ("English", "en")], selected: host.preferences.language) { [weak self] in self?.host.preferences.language = $0; self?.host.savePreferences(); self?.render() }
        let homeShortcuts = toggle(host.preferences.showHomeShortcuts != false) { [weak self] in
            self?.host.preferences.showHomeShortcuts = $0; self?.host.savePreferences()
        }
        homeShortcuts.identifier = NSUserInterfaceItemIdentifier("general.showHomeShortcuts")
        section(t("外观与语言", "Appearance & language"), subtitle: t("主题与语言应用到所有轻应用。", "Theme and language apply to all light apps."), rows: [
            (t("主题", "Theme"), t("所有轻应用继承全局主题。", "All light apps use the global theme."), theme),
            (t("语言", "Language"), t("中文系统使用简体中文，其他系统使用英文。", "Chinese systems use Simplified Chinese; others use English."), language),
            (t("在首页显示轻应用快捷键", "Show Home light app shortcuts"), t("在轻应用名称下方显示快捷键或状态。", "Show shortcuts or status below each light app’s name."), homeShortcuts)
        ])
        categoryNavigation()
    }
    func pluginSettings(_ body: NSStackView, id: String) {
        guard let storedName = host.runtime.names[id] else { return }
        let name = marketName(id, installed: storedName)
        let capture = id == "official.screenshot", pin = id == "official.pin"
        backAndSearch(body, title: id == "official.recorder" ? t("录音机设置", "Recorder settings") : t(name + "设置", name + " settings"), subtitle: capture ? t("随手截取，清晰表达。", "Capture freely. Share clearly.") : pin ? "把参考留在视线里。" : t("管理轻应用的使用方式。", "Manage how you use this light app."))
        pluginSettingsContent(id)
    }
    func pluginGroup(_ title: String) -> NSStackView {
        if let group = pluginGroups[title] { return group }
        let group = stack([hostLabel(title, .sectionTitle)], spacing: 12)
        pluginGroups[title] = group; return group
    }
    func pluginSettingsContent(_ id: String) {
        pluginGroups.removeAll()
        guard let storedName = host.runtime.names[id], let state = host.runtime.states[id] else { return }
        if isLocalApp(id), let manifest = host.runtime.manifests[id] {
            localSettings(manifest)
            return
        }
        let name = marketName(id, installed: storedName)
        let capture = id == "official.screenshot", pin = id == "official.pin"

        let base = stack([hostLabel(t("基础设置", "Basic settings"), .sectionTitle), hostLabel(id == "official.recorder" ? t("管理录音机的启用状态与使用偏好。", "Manage Voice Recorder and its preferences.") : t("管理\(name)的启用状态与使用偏好。", "Manage \(name) and its preferences."), .detail)], spacing: 8)
        let statePanel = Surface(Style.canvas, border: Style.line, radius: 8)
        let enabledSwitch = toggle(state.enabled) { [weak self] enabled in
            self?.changeAvailability(id, enabled: enabled)
        }
        enabledSwitch.setAccessibilityLabel(t("启用轻应用", "Enable light app"))
        let stateControl = stack([pluginStatusBadge(id), enabledSwitch], vertical: false, spacing: 12)
        let statusRow = row(t("启用轻应用", "Enable light app"), t("停用后释放快捷键与监听，保留已保存的设置。", "Disabling releases shortcuts and listeners and keeps saved settings."), stateControl)
        statusRow.translatesAutoresizingMaskIntoConstraints = false; statePanel.addSubview(statusRow)
        NSLayoutConstraint.activate([statusRow.leadingAnchor.constraint(equalTo: statePanel.leadingAnchor, constant: 16), statusRow.trailingAnchor.constraint(equalTo: statePanel.trailingAnchor, constant: -16), statusRow.topAnchor.constraint(equalTo: statePanel.topAnchor, constant: 5), statusRow.bottomAnchor.constraint(equalTo: statePanel.bottomAnchor, constant: -5)])
        base.setCustomSpacing(26, after: base.arrangedSubviews.last!)
        add(statePanel, to: base); statePanel.isHidden = !matches("基础设置 启用轻应用 停用后释放快捷键与监听，保留已保存的设置。")
        if let failure = host.runtime.failures[id] { add(notice(failure), to: base) }
        for (key, failure) in host.shortcutFailures where key == id || key.hasPrefix(id + ":") { add(notice(failure), to: base) }
        if capture {
            screenshotSettings(to: base)
        } else if pin {
            base.setCustomSpacing(24, after: statePanel)
            if query.isEmpty { base.addArrangedSubview(hostLabel("把图片放在桌面上，在其他应用前保持参考。", .detail)) }
            pluginRows("创建贴图", [
                ("从剪贴板图片创建", "仅在点击时读取图片，不采集剪贴板历史。", ActionButton("创建贴图", primary: true) { [weak self] in self?.host.pinClipboard() }),
                ("从本地图片创建", "通过系统文件选择器选择图片。", ActionButton("选择图片", symbol: "folder") { [weak self] in self?.host.pinFile() })
            ], to: base, icons: ["clipboard", "image"])
            pluginRows("浮窗与操作", [("当前贴图", host.runtime.runs[id] == nil ? "当前没有运行中的贴图。" : "贴图正在运行，可统一隐藏或显示。", ActionButton("隐藏 / 显示全部", symbol: "eye") { [weak self] in self?.host.togglePins() })], to: base)
            if matches("拖动图片移动 滚轮缩放 透明度") { add(notice("拖动图片移动 · 滚轮或加减按钮缩放 · 滑条调整透明度。"), to: base) }
        } else if id == "official.recording" { recordingSettings(to: base) }
        else if id == "official.recorder" { recorderSettings(to: base) }
        else if id == "official.daily-reminder" { habitReminderSettings(to: base) }
        else if id == "official.hot-news" { hotNewsSettings(to: base) }
        else if id == "official.prompt-library" { promptLibrarySettings(to: base) }
        else if id == "official.input-source" { inputSourceSettings(to: base) }
        else if id == "official.notes-export" { notesExportSettings(to: base) }
        else if id == "official.translator" { translatorSettings(to: base) }
        else if id == "official.network-assistant" { networkAssistantSettings(to: base) }
        else if id == "official.computer-info" { computerInfoSettings(to: base) }
        else if id == "official.timestamp" { timestampSettings(to: base) }
        else if id == "official.colorpicker" { colorPickerSettings(to: base) }
        else if id == "official.capture-pin" { capturePinSettings(to: base) }
        else if HostTools.ids.contains(id) { businessSettings(id, to: base) }
        else {
            let manifest = host.runtime.manifests[id]
            pluginRows("使用轻应用", [("打开" + name, manifest?.summary ?? "独立运行此轻应用。", ActionButton("打开") { [weak self] in self?.host.openTool(id) })], to: base)
            if manifest?.web?.userConfiguredModels == true { userModelSettings(id, to: base) }
            if let version = manifest?.version { pluginRows("版本信息", [("当前版本", version, badge(manifest?.runtime == "web" ? "Web" : "原生", neutral: true))], to: base) }
        }
        if let manifest = host.runtime.manifests[id] {
            let range = "ZBox ≥ " + (manifest.minimumHostVersion ?? "0.1.0") + (manifest.maximumHostVersion.map { " · ≤ " + $0 } ?? "")
            pluginRows(t("版本与兼容性", "Version & compatibility"), [(t("轻应用版本", "App version"), (manifest.version ?? t("旧版", "Legacy")) + " · " + range, badge(manifest.runtime == "web" ? "WEB" : t("原生", "Native"), neutral: true))], to: base)
        }
        if host.market.hasUpdate(id), let update = host.market.info(id) {
            pluginRows(t("轻应用更新", "App update"), [(t("可用版本", "Available version"), update.manifest.version ?? "", marketAction(id))], to: base)
            if let failure = host.market.failures[id] { add(notice(failure), to: base) }
        }
        if host.runtime.manifests[id]?.runtime == "web", host.runtime.manifests[id]?.preparesClose != false, host.runtime.manifests[id]?.web?.window?.readOnly != true, id != "official.json" {
            let reminder = toggle(readToolSettings(id)["confirmBeforeClosing"] == "true") { [weak self] in
                self?.saveToolSetting(id, key: "confirmBeforeClosing", value: String($0))
            }
            reminder.setAccessibilityLabel(t("关闭前提醒", "Confirm before closing"))
            pluginRows(t("关闭提醒", "Close confirmation"), [(t("关闭前提醒", "Confirm before closing"), t("有输入内容时，关闭前弹窗确认。关闭提醒后将直接退出，当前输入不会保留。", "Confirm before closing when there is input. With this off, closing discards the current input immediately."), reminder)], to: base)
        }
        pluginRows(t("系统权限", "System permissions"), permissionRows(for: id), to: base)
        if query.isEmpty || containsMatch(base) { add(base, to: settingsBody!); categories[t("基础设置", "Basic settings")] = base }
        if id == "official.wechat-editor" {
            let group = pluginGroup(t("应用数据", "App data"))
            add(rowGroup([(t("文章与保存目录", "Articles and save location"), t("在公众号排版的文章管理中选择目录、迁移和管理文章。", "Choose a folder, migrate and manage articles in WeChat Formatter."), ActionButton(t("打开轻应用", "Open light app")) { [weak self] in self?.host.openTool(id) })]), to: group)
        }
        if id == "official.clipboard" { clipboardBlacklistSettings() }
        if id == "official.reply" { replySettings() }
        if id == "official.input-source" { inputSourceRuleSettings() }
        for key in [t("应用提醒", "App reminders"), t("系统权限", "System permissions"), t("外观界面", "Appearance"), t("应用数据", "App data")] {
            if let group = pluginGroups[key] { add(group, to: settingsBody!); categories[key] = group }
        }
        if id == "official.input-source" { categoryNavigation(); return }
        var shortcuts: [(String, String, NSView)] = [(id == "official.capture-pin" ? t("开始截屏贴图", "Capture and pin") : capture ? "开始截图" : pin ? "从剪贴板创建贴图" : id == "official.colorpicker" ? t("开始取色", "Pick a color") : "打开" + name, "停用轻应用后，释放对应快捷键。", shortcut(id))]
        if id == "official.reply" { shortcuts = [(t("打开快捷调用", "Open quick replies"), t("从正在输入的应用唤起，可将短语粘贴到原输入框。", "Open from the app you are typing in to paste into the original field."), shortcut(id))] }
        if id == "official.hot-news" { shortcuts = [(t("打开热点新闻", "Open Trending News"), t("打开或唤起同一个窗口，停用后释放。", "Open or focus the same window. Disabling the app releases the shortcut."), shortcut(id))] }
        if id == "official.prompt-library" { shortcuts = [(t("打开提示词库", "Open Prompt Library"), t("打开或唤起同一个窗口，停用后释放。", "Open or focus the same window. Disabling the app releases the shortcut."), shortcut(id))] }
        if id == "official.daily-reminder" { shortcuts = [(t("打开习惯提醒", "Open Habit Reminders"), t("打开或唤起同一个窗口，停用后释放。", "Open or focus the same window; released when disabled."), shortcut(id))] }
        if id == "official.notes-export" { shortcuts = [(t("打开导出备忘录", "Open Export Notes"), t("打开或唤起同一个窗口，停用后释放。", "Open or focus the same window; released when disabled."), shortcut(id))] }
        if id == "official.image-workbench" { shortcuts = [(t("打开图像处理", "Open Image Studio"), t("打开或唤起同一个窗口，停用后释放。", "Open or focus the same window; released when disabled."), shortcut(id))] }
        if id == "official.wechat-editor" { shortcuts = [(t("打开公众号排版", "Open WeChat Formatter"), t("打开或唤起同一个窗口，停用后释放。", "Open or focus the same window; released when disabled."), shortcut(id))] }
        if id == "official.network-assistant" { shortcuts = [(t("打开网络助手", "Open Network Assistant"), t("打开或唤起同一个窗口，停用后释放。", "Open or focus the same window. Disabling the app releases the shortcut."), shortcut(id))] }
        if id == "official.computer-info" { shortcuts = [(t("打开电脑信息", "Open Computer Info"), t("打开或唤起同一个窗口，停用后释放。", "Open or focus the same window. Disabling the app releases the shortcut."), shortcut(id))] }
        if id == "official.timestamp" { shortcuts = [(t("打开 Unix时间戳", "Open Unix Timestamp"), t("打开或唤起同一个窗口，停用后释放。", "Open or focus the same window. Disabling the app releases the shortcut."), shortcut(id))] }
        if id == "official.translator" { shortcuts = [(t("打开外语翻译", "Open Translator"), t("按基础设置决定是否读取剪贴板并自动翻译；停用后释放。", "Uses the clipboard preference in Basic settings; released when disabled."), shortcut(id))] }
        if id == "official.recorder" { shortcuts = [(t("开始录音", "Start recording"), "recorder.start"), (t("暂停 / 继续", "Pause / resume"), "recorder.pause-toggle"), (t("停止并保存", "Stop & save"), "recorder.stop")].map { (title, action) in (title, t("全局生效，停用后释放。", "Global shortcut; released when disabled."), shortcut(id + ":" + action)) } }
        if id == "official.layout" { shortcuts = zip(OfficialTools.layouts, OfficialTools.layoutNames).map { (action, title) in (title, "操作当前前台应用窗口。", shortcut(id + ":" + action)) } }
        if id == "official.switch" {
            shortcuts = (host.preferences.appPaths ?? [:]).sorted { $0.value < $1.value }.map { key, path in
                (URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent, path, stack([shortcut(key), ActionButton(t("移除", "Remove")) { [weak self] in
                    guard let self else { return }; host.preferences.appPaths?[key] = nil; host.preferences.shortcuts[key] = nil; host.updateHotkeys(); host.savePreferences(); render()
                }], vertical: false, spacing: 8))
            }
        }
        let shortcutTitle = t("应用快捷键", "App shortcuts")
        section(shortcutTitle, subtitle: t("点击录入；录入时 × 或 Esc 取消，未录入时 × 清除；Delete 清除。", "Click to record; × or Esc cancels recording. Otherwise × clears the shortcut. Delete also clears."), rows: shortcuts, applicationShortcuts: id == "official.switch")
        if id == "official.switch", matches(shortcutTitle) || categories[shortcutTitle] != nil {
            let group: NSStackView
            if let existing = categories[shortcutTitle] as? NSStackView { group = existing }
            else { group = stack([], spacing: 12); add(group, to: settingsBody!); categories[shortcutTitle] = group }
            if let heading = group.arrangedSubviews.first(where: { ($0 as? NSTextField)?.stringValue == shortcutTitle }) { group.removeArrangedSubview(heading); heading.removeFromSuperview() }
            let header = stack([hostLabel(shortcutTitle, .sectionTitle), NSView(), ActionButton(t("添加应用", "Add app"), symbol: "plus", primary: true) { [weak self] in self?.addSwitchApp() }], vertical: false, spacing: 10)
            group.insertArrangedSubview(header, at: 0); header.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
            if shortcuts.isEmpty { add(hostLabel(t("添加应用后，为每个应用设置独立快捷键。", "Add an app to assign its shortcut."), .detail), to: group) }
        }
        categoryNavigation()
    }
    func settingsGroupIcon(_ title: String) -> String? {
        let glyph: String
        switch title {
        case t("启动与后台", "Startup & background"): glyph = "startup"
        case t("通用快捷键", "General shortcuts"), t("应用快捷键", "App shortcuts"): glyph = "keyboard"
        case t("桌面浮窗", "Desktop launcher"): glyph = "launcher"
        case t("外观与语言", "Appearance & language"): glyph = "palette"
        case t("基础设置", "Basic settings"): glyph = "basic"
        case t("应用提醒", "App reminders"): glyph = "reminders"
        case t("系统权限", "System permissions"): glyph = "permissions"
        case t("外观界面", "Appearance"): glyph = "appearance"
        case t("应用数据", "App data"): glyph = "data"
        default: return nil
        }
        return "settings-groups/" + glyph
    }
    func categoryNavigation() {
        guard let links = categoryList, let scroll = settingsScroll else { return }
        let previousSection = selectedSection
        let ordered = settingsBody?.arrangedSubviews.compactMap { view in categories.first(where: { $0.value === view })?.key } ?? []
        for key in ordered {
            let button = ActionButton(key) { [weak self] in self?.selectCategory(key) }; button.tone = .category; button.alignment = .left
            button.glyph = settingsGroupIcon(key); button.glyphSize = 17
            button.font = HostTextStyle.subtitle.font; button.heightAnchor.constraint(equalToConstant: 42).isActive = true
            add(button, to: links); categoryButtons[key] = button
        }
        if categories.isEmpty { settingsBody?.addArrangedSubview(hostLabel("没有匹配的设置。清除搜索可显示全部内容。", .detail)) }
        scroll.contentView.postsBoundsChangedNotifications = true
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in self?.updateCategorySelection() }
        contentView?.layoutSubtreeIfNeeded(); updateCategorySelection()
        if let previousSection { selectCategory(previousSection) }
    }
    func selectCategory(_ key: String) {
        guard let view = categories[key], let document = settingsScroll?.documentView else { return }
        if key == t("应用数据", "App data") { refreshLocalData?() }
        contentView?.layoutSubtreeIfNeeded()
        document.scroll(view.convert(view.bounds, to: document).origin)
        updateCategorySelection(preferred: key)
    }
    func updateCategorySelection(preferred: String? = nil) {
        guard let scroll = settingsScroll, let document = scroll.documentView else { return }
        let visible = scroll.documentVisibleRect
        let ordered = categories.map { (key: $0.key, frame: $0.value.convert($0.value.bounds, to: document)) }
            .sorted { $0.frame.minY < $1.frame.minY }
        let atBottom = visible.minY > 0 && visible.maxY >= document.bounds.maxY - 1
        let active = ordered.first { $0.key == preferred && $0.frame.intersects(visible) }?.key
            ?? (atBottom ? ordered.last?.key : ordered.last { $0.frame.minY <= visible.minY + 28 }?.key)
            ?? ordered.first?.key
        for (key, button) in categoryButtons where button.selected != (key == active) {
            button.state = .off
            button.selected = key == active
            button.font = button.selected ? HostTextStyle.rowTitle.font : HostTextStyle.subtitle.font
        }
        selectedSection = active
    }
    func containsMatch(_ view: NSView) -> Bool { (view as? NSTextField).map { matches($0.stringValue) } == true || view.subviews.contains(where: containsMatch) }
    func pluginStatusBadge(_ id: String) -> NSView {
        let enabled = host.runtime.states[id]?.enabled == true
        return badge(enabled ? t("已启用", "Enabled") : t("已停用", "Disabled"), neutral: !enabled)
    }
    func badge(_ text: String, neutral: Bool = false) -> NSView {
        let view = Surface(neutral ? Style.canvas : Style.soft, radius: 4)
        let text = hostLabel(text, .badge); text.textColor = neutral ? Style.secondary : Style.link
        text.setContentCompressionResistancePriority(.required, for: .horizontal); fill(text, in: view, inset: 6); return view
    }
    func notice(_ text: String) -> NSView {
        let view = Surface(Style.soft, border: Style.adaptive(0xD7E5FF, 0x344B73), radius: 8)
        fill(stack([IconView("info", size: 16, color: Style.link), hostLabel(text, .caption)], vertical: false, spacing: 10), in: view, inset: 16); return view
    }
    private func repositoryButton(_ name: String, url: URL, tint: NSColor) -> ActionButton {
        let title = t("在 \(name) 查看源码", "View source on \(name)")
        let icon = name.lowercased()
        let button = ActionButton(title, symbol: icon) { NSWorkspace.shared.open(url) }
        button.identifier = NSUserInterfaceItemIdentifier("host.repository.\(icon)")
        button.toolTip = title
        button.tone = .ghost
        button.iconOnly = true
        button.glyphSize = 16
        button.glyphTint = tint
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return button
    }
    private var wechatBannerImage: NSImage? { Assets.image("brand/about-wechat.png") }
    @objc private func showWechatQRCode(_ sender: NSButton) {
        if wechatPopover.isShown { wechatPopover.performClose(sender); return }
        // Source pixels in the About banner, including the QR code’s four-module white border.
        let qrRect = CGRect(x: 77, y: 77, width: 452, height: 452)
        guard let banner = wechatBannerImage?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let code = banner.cropping(to: qrRect) else { return }
        let size = NSSize(width: 226, height: 226)
        let imageView = NSImageView(image: NSImage(cgImage: code, size: size))
        imageView.setAccessibilityLabel(t("AI造物说公众号二维码", "WeChat QR code for AI造物说"))
        let controller = NSViewController()
        controller.view = imageView
        controller.preferredContentSize = size
        wechatPopover.contentViewController = controller
        wechatPopover.behavior = .transient
        wechatPopover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }
    func about(_ body: NSStackView) {
        body.spacing = 16
        back(body); title(body, t("关于我们", "About us"), t("让小工具，成为日常工作里的好帮手。", "Small tools that make everyday work easier."))
        let card = Surface(Style.canvas, border: Style.line, radius: 18)
        let content = stack([], spacing: 8); content.alignment = .centerX
        let brand = Assets.brand(size: 56)
        content.addArrangedSubview(brand)
        content.addArrangedSubview(hostLabel(Self.productName, .display))
        let tagline = hostLabel(t("把常用工具，放进一个轻巧的盒子里。", "Your everyday tools in one lightweight box."), .detail)
        tagline.alignment = .center
        content.addArrangedSubview(tagline); content.setCustomSpacing(12, after: tagline)
        let check = ActionButton(t("检查更新", "Check for updates")) { [weak self] in self?.host.updater.check(manual: true) }
        check.font = HostTextStyle.control.font
        check.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let website = ActionButton(t("访问官网", "Visit website")) { [weak self] in self?.host.openWebsite() }
        website.font = check.font; website.heightAnchor.constraint(equalToConstant: 32).isActive = true
        updateCheckButton = check; refreshUpdate()
        let updates = stack([website, check], vertical: false, spacing: 10)
        content.addArrangedSubview(updates)
        let wechat = hostLabel(t("微信: zhidapro", "WeChat: zhidapro"), .detail)
        wechat.isSelectable = true
        let email = hostLabel(t("邮箱: 380558146@qq.com", "Email: 380558146@qq.com"), .detail)
        email.isSelectable = true
        let officialAccount = hostLabel(t("公众号：AI造物说", "WeChat Official Account: AI造物说"), .detail)
        officialAccount.isSelectable = true
        let contacts = stack([wechat, email, officialAccount], vertical: false, spacing: 20)
        content.addArrangedSubview(contacts); content.setCustomSpacing(16, after: contacts)
        let footerIconSize: CGFloat = 15
        let footerLabelSpacing: CGFloat = 4
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? t("开发版", "Development")
        let appInfo = stack([
            IconView("box", size: footerIconSize, color: Style.muted),
            hostLabel("\(Self.productName) \(version)", .caption)
        ], vertical: false, spacing: footerLabelSpacing)
        let followButton = NSButton(title: t("公众号二维码", "WeChat QR code"), target: self, action: #selector(showWechatQRCode(_:)))
        followButton.isBordered = false
        followButton.attributedTitle = NSAttributedString(string: followButton.title, attributes: [
            .font: HostTextStyle.caption.font, .foregroundColor: Style.secondary
        ])
        followButton.image = NSImage(size: NSSize(width: footerIconSize, height: footerIconSize), flipped: false) { rect in
            Assets.draw("wechat", in: rect, color: Style.muted)
            return true
        }
        followButton.image?.cacheMode = .never
        followButton.imagePosition = .imageLeading
        followButton.toolTip = t("显示公众号二维码", "Show the WeChat QR code")
        let branchIcon = NSImageView()
        branchIcon.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil)
        branchIcon.contentTintColor = Style.muted
        NSLayoutConstraint.activate([
            branchIcon.widthAnchor.constraint(equalToConstant: footerIconSize),
            branchIcon.heightAnchor.constraint(equalToConstant: footerIconSize)
        ])
        let repositoryLabel = stack([
            branchIcon,
            hostLabel(t("开源仓库：", "Open source:"), .caption)
        ], vertical: false, spacing: footerLabelSpacing)
        let repositories = stack([
            repositoryLabel,
            repositoryButton("Gitee", url: URL(string: "https://gitee.com/zhidapro/zbox-mac")!, tint: Style.adaptive(0xC71D23, 0xFF686E)),
            repositoryButton("GitHub", url: URL(string: "https://github.com/zhidapro/zbox-mac")!, tint: Style.adaptive(0x0969DA, 0x58A6FF))
        ], vertical: false, spacing: 4)
        content.addArrangedSubview(stack([appInfo, followButton, repositories], vertical: false, spacing: 24))
        let facts = stack([fact("grid", t("按需安装", "On demand")), fact("shield", t("内容本地处理", "Local processing")), fact("monitor", "macOS")], vertical: false, spacing: 32)
        content.addArrangedSubview(facts); content.setCustomSpacing(16, after: facts)
        let wechatBanner = NSImageView()
        wechatBanner.image = wechatBannerImage
        wechatBanner.imageScaling = .scaleProportionallyDown
        wechatBanner.setAccessibilityLabel(t("微信搜一搜：AI造物说，或扫描二维码", "Search WeChat for AI造物说, or scan the QR code"))
        wechatBanner.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        wechatBanner.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        let bannerRow = NSView(); add(bannerRow, to: content)
        wechatBanner.translatesAutoresizingMaskIntoConstraints = false; bannerRow.addSubview(wechatBanner)
        let preferredWidth = wechatBanner.widthAnchor.constraint(equalToConstant: 420)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            preferredWidth, wechatBanner.widthAnchor.constraint(lessThanOrEqualTo: bannerRow.widthAnchor),
            wechatBanner.heightAnchor.constraint(equalTo: wechatBanner.widthAnchor, multiplier: 624.0 / 1710.0),
            wechatBanner.centerXAnchor.constraint(equalTo: bannerRow.centerXAnchor),
            wechatBanner.topAnchor.constraint(equalTo: bannerRow.topAnchor), wechatBanner.bottomAnchor.constraint(equalTo: bannerRow.bottomAnchor)
        ])
        fill(content, in: card, inset: 24); add(card, to: body)
    }
    func fact(_ icon: String, _ text: String) -> NSView { stack([IconView(icon, size: 18, color: Style.blue), hostLabel(text, .caption)], vertical: false, spacing: 8) }
    func feedback(_ body: NSStackView) {
        back(body); title(body, t("我要反馈", "Feedback"), t("你的每一条反馈，都帮助 ZBox 更顺手。", "Your feedback helps make ZBox better."))
        let card = Surface(Style.canvas, border: Style.line, radius: 16)
        let form = stack([], spacing: 14)
        add(stack([hostLabel(t("一起让 ZBox 更好用", "Help shape ZBox"), .sectionTitle), NSView(), badge(t("意见与建议", "Ideas & feedback"), neutral: true)], vertical: false), to: form)
        add(hostLabel(t("描述遇到的问题，或分享你希望拥有的新功能。", "Describe an issue or share a feature you would love."), .detail), to: form)
        form.addArrangedSubview(hostLabel(t("反馈类型", "Feedback type"), .rowTitle))
        let type = NSPopUpButton(); type.controlSize = .large; type.addItems(withTitles: [t("问题反馈", "Bug report"), t("功能建议", "Feature request"), t("使用体验", "Experience")]); form.addArrangedSubview(type)
        form.addArrangedSubview(hostLabel(t("问题描述 · 必填", "Description · required"), .rowTitle))
        let editor = NSTextView(); editor.font = HostTextStyle.body.font; editor.textColor = Style.ink
        editor.isHorizontallyResizable = false; editor.isVerticallyResizable = true; editor.autoresizingMask = .width
        editor.backgroundColor = Style.surface; editor.textContainerInset = NSSize(width: 12, height: 12); editor.isRichText = false
        let editorScroll = NSScrollView(); editorScroll.documentView = editor; editorScroll.hasVerticalScroller = true; editorScroll.borderType = .noBorder
        let editorBox = Surface(Style.surface, border: Style.line, radius: 7); fill(editorScroll, in: editorBox, inset: 1)
        editorBox.heightAnchor.constraint(equalToConstant: 180).isActive = true; add(editorBox, to: form)
        form.addArrangedSubview(hostLabel(t("联系方式 · 选填", "Contact · optional"), .rowTitle))
        let contact = NSTextField(); contact.placeholderString = t("邮箱，方便我们与你联系", "Your email address"); contact.font = HostTextStyle.body.font
        contact.heightAnchor.constraint(equalToConstant: 36).isActive = true; add(contact, to: form)
        let save = ActionButton(t("保存反馈草稿", "Save feedback draft"), primary: true) { [weak self] in
            guard let self else { return }
            guard !editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                _ = presentReminder(title: t("请填写问题描述", "Add a description"), message: t("写下遇到的问题或建议，再保存反馈草稿。", "Describe the issue or suggestion before saving your draft."), primary: t("返回编辑", "Keep editing")); return
            }
            let panel = NSSavePanel(); panel.allowedContentTypes = [.plainText]; panel.nameFieldStringValue = "\(Self.productName)-反馈.txt"
            do { panel.directoryURL = try OutputDirectory.file.prepare() }
            catch {
                _ = presentReminder(title: t("无法保存反馈", "Unable to save feedback"), message: error.localizedDescription, primary: t("返回编辑", "Keep editing")); return
            }
            if panel.runModal() == .OK, let url = panel.url {
                do { try "\(type.titleOfSelectedItem ?? "")\n\n\(editor.string)\n\n\(contact.stringValue)".write(to: url, atomically: true, encoding: .utf8) }
                catch { _ = presentReminder(title: t("无法保存反馈", "Unable to save feedback"), message: error.localizedDescription, primary: t("返回编辑", "Keep editing")) }
            }
        }
        add(stack([hostLabel(t("反馈渠道尚未接入，草稿仅保存到本机。", "Feedback service is not connected. Drafts are saved locally."), .caption), NSView(), save], vertical: false), to: form)
        fill(form, in: card, inset: 26); add(card, to: body)
    }
}

/// Full card remains clickable; child labels and icons do not intercept the action.
final class CardButton: NSControl {
    let invoke: () -> Void
    var lightApp = false
    lazy var hoverState = LightAppHover(view: self)
    init(action: @escaping () -> Void) { invoke = action; super.init(frame: .zero); setAccessibilityRole(.button) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { bounds.contains(convert(point, from: superview)) ? self : nil }
    override func draw(_ dirtyRect: NSRect) {
        let focused = window?.firstResponder === self
        guard !lightApp || focused else { return }
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        if !lightApp {
            (hoverState.hovered ? Style.canvas : Style.surface).setFill(); path.fill()
        }
        if focused { Style.link.setStroke() }
        else { (hoverState.hovered ? Style.adaptive(0xA8C4FF, 0x5073AB) : Style.line).setStroke() }
        path.stroke()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); hoverState.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hoverState.refresh() }
    override func mouseExited(with event: NSEvent) { hoverState.setHovered(false) }
    override func viewWillMove(toWindow newWindow: NSWindow?) { hoverState.setHovered(false); super.viewWillMove(toWindow: newWindow) }
    override func mouseDown(with event: NSEvent) { invoke() }
    override func keyDown(with event: NSEvent) { if event.keyCode == 36 || event.keyCode == 49 { invoke() } else { super.keyDown(with: event) } }
    override func accessibilityPerformPress() -> Bool { invoke(); return true }
}

final class Toggle: NSButton {
    let callback: (Bool) -> Void
    init(_ value: Bool, action: @escaping (Bool) -> Void) {
        callback = action; super.init(frame: .zero); setButtonType(.pushOnPushOff); title = ""; state = value ? .on : .off
        isBordered = false; target = self; self.action = #selector(changed); setAccessibilityRole(.checkBox)
        widthAnchor.constraint(equalToConstant: 36).isActive = true; heightAnchor.constraint(equalToConstant: 21).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var intrinsicContentSize: NSSize { NSSize(width: 36, height: 21) }
    override func draw(_ dirtyRect: NSRect) {
        (state == .on ? Style.accent : Style.adaptive(0xC3CDDD, 0x516071)).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 11.5, yRadius: 11.5).fill()
        (state == .on ? Style.primaryInk : NSColor.white).setFill(); NSBezierPath(ovalIn: CGRect(x: state == .on ? 17 : 2, y: 2, width: 17, height: 17)).fill()
        if window?.firstResponder === self { Style.link.setStroke(); NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 11, yRadius: 11).stroke() }
    }
    @objc func changed() { needsDisplay = true; callback(state == .on) }
}
final class Popup: NSPopUpButton {
    let choices: [(String, String)]
    let callback: (String) -> Void
    init(_ choices: [(String, String)], selected: String, action: @escaping (String) -> Void) {
        self.choices = choices; callback = action; super.init(frame: .zero, pullsDown: false)
        addItems(withTitles: choices.map { $0.0 }); selectItem(at: choices.firstIndex { $0.1 == selected } ?? 0)
        target = self; self.action = #selector(changed); isBordered = false; font = HostTextStyle.body.font
        widthAnchor.constraint(equalToConstant: 145).isActive = true; heightAnchor.constraint(equalToConstant: 36).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        Style.surface.setFill(); path.fill(); Style.line.setStroke(); path.stroke()
        (titleOfSelectedItem ?? "").draw(at: CGPoint(x: 12, y: (bounds.height - 17) / 2), withAttributes: [.font: HostTextStyle.body.font, .foregroundColor: Style.ink])
        Assets.draw("down", in: CGRect(x: bounds.width - 24, y: (bounds.height - 14) / 2, width: 14, height: 14))
    }
    @objc func changed() { callback(choices[indexOfSelectedItem].1) }
}
