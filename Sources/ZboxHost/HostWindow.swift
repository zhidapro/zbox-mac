import ScreenshotSupport
import AppKit
import ImageIO
import ServiceManagement
import ToolboxCore
import ToolboxUI

final class PageView: NSView { override var isFlipped: Bool { true } }
// Decorative layers stay behind the existing controls and are disabled in dark mode.
class HostBackdrop: Surface {
    enum Region { case workspace, sidebar, header }
    var region: Region = .workspace
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard Style.skin != "minimal" else { return }
        guard NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .darkAqua else { return }
        let palette: (sidebarStart: UInt32, sidebarEnd: UInt32, workspaceStart: UInt32, workspaceEnd: UInt32, sidebarShape: UInt32, upperShape: UInt32, lowerShape: UInt32)
        switch Style.skin {
        case "clear-sky": palette = (0xE8EFF9, 0xF2F6FC, 0xEEF4FC, 0xFAFCFF, 0xD5E5FA, 0xDCE9FA, 0xE5EFFC)
        case "warm-workbench": palette = (0xE8E4DA, 0xF2EFE8, 0xF0EDE5, 0xFAF8F3, 0xD8CDB9, 0xE4DAC9, 0xEAE2D4)
        case "rose-white": palette = (0xEDE1E4, 0xF7F1F2, 0xF5EEF0, 0xFFFAFB, 0xEACCD5, 0xF1D5DD, 0xF4E1E6)
        case "lavender": palette = (0xE5E0FC, 0xF0ECFF, 0xF0ECFF, 0xF8F6FF, 0xDAD1FF, 0xDCD1FF, 0xE6DEFF)
        default: palette = (0xEDF1F7, 0xF7F9FC, 0xF2F6FC, 0xFFFFFF, 0xD9E5F8, 0xE0EAF9, 0xEBF1FA)
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()
        if region == .sidebar {
            NSGradient(starting: Style.color(palette.sidebarStart), ending: Style.color(palette.sidebarEnd))?.draw(in: bounds, angle: 90)
            Style.color(palette.sidebarShape).withAlphaComponent(0.35).setFill()
            NSBezierPath(ovalIn: CGRect(x: -170, y: -120, width: 310, height: 390)).fill()
        } else {
            NSGradient(starting: Style.color(palette.workspaceStart), ending: Style.color(palette.workspaceEnd))?.draw(in: bounds, angle: 90)
            Style.color(palette.upperShape).withAlphaComponent(0.25).setFill()
            NSBezierPath(ovalIn: CGRect(x: bounds.maxX - 220, y: bounds.maxY - 130, width: 340, height: 260)).fill()
            Style.color(palette.lowerShape).withAlphaComponent(0.25).setFill()
            NSBezierPath(ovalIn: CGRect(x: bounds.maxX - 145, y: bounds.maxY - 220, width: 340, height: 360)).fill()
        }
    }
}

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
    lazy var hoverState = LightAppHover(view: self)
    override func updateTrackingAreas() { super.updateTrackingAreas(); hoverState.updateTrackingAreas() }
    override func mouseEntered(with event: NSEvent) { hoverState.refresh() }
    override func mouseExited(with event: NSEvent) { hoverState.setHovered(false) }
    override func viewWillMove(toWindow newWindow: NSWindow?) { hoverState.setHovered(false); super.viewWillMove(toWindow: newWindow) }
    override func draw(_ dirtyRect: NSRect) {
        color = hoverState.hovered ? Style.soft : Style.surface
        guard Style.skin == "lavender", Style.colorIcons else { super.draw(dirtyRect); return }
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow(); shadow.shadowColor = Style.color(0x8062C2).withAlphaComponent(0.09)
        shadow.shadowBlurRadius = 10; shadow.shadowOffset = CGSize(width: 0, height: -3); shadow.set()
        color.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class WindowHeader: HostBackdrop {
    override var mouseDownCanMoveWindow: Bool { true }
    override func layout() { super.layout(); centerWindowButtons() }
    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin); centerWindowButtons()
    }
    func centerWindowButtons() {
        guard let window, !window.styleMask.contains(.fullScreen),
              let titlebar = window.standardWindowButton(.closeButton)?.superview,
              let parent = titlebar.superview else { return }
        let headerFrame = convert(bounds, to: parent)
        var frame = titlebar.frame
        frame.origin.y = headerFrame.minY; frame.size.height = headerFrame.height
        if titlebar.frame != frame { titlebar.frame = frame }
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(type) else { continue }
            let center = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: titlebar)
            button.setFrameOrigin(NSPoint(x: button.frame.minX, y: center.y - button.frame.height / 2))
        }
    }
}

final class LauncherTile: NSView, NSDraggingSource {
    static let type = NSPasteboard.PasteboardType("com.zhida.prototype.launcher")
    let id: String
    var open: (() -> Void)?
    var dragEnded: (() -> Void)?
    private let picture = NSImageView()
    private let icon: String
    private let imageForState: (Bool, Bool) -> NSImage?
    private lazy var hoverState = LightAppHover(view: self) { [weak self] in self?.refreshImage(hovered: $0) }
    private static weak var clicked: LauncherTile?
    private var pressed = false {
        didSet { needsDisplay = true }
    }
    private var dragged = false
    private var pressLocation = CGPoint.zero
    override var acceptsFirstResponder: Bool { true }
    init(id: String, name: String, icon: String, imageForState: @escaping (Bool, Bool) -> NSImage?,
         shortcut: (title: String, configured: Bool, help: String), shortcutUnavailable: Bool, showsShortcut: Bool) {
        self.id = id; self.icon = icon; self.imageForState = imageForState
        super.init(frame: CGRect(x: 0, y: 0, width: 180, height: 70))
        refreshImage(hovered: false); picture.translatesAutoresizingMaskIntoConstraints = false; addSubview(picture)
        let text = label(name, size: 12, weight: .semibold)
        text.lineBreakMode = .byTruncatingTail; text.maximumNumberOfLines = 1
        let content = stack([text], spacing: 3)
        if showsShortcut {
            let keys = NSTextField(labelWithString: shortcut.title)
            keys.font = .systemFont(ofSize: 11, weight: shortcut.configured ? .medium : .regular)
            keys.textColor = shortcut.configured && !shortcutUnavailable ? Style.secondary : Style.muted
            keys.lineBreakMode = .byTruncatingTail; keys.maximumNumberOfLines = 1
            keys.identifier = NSUserInterfaceItemIdentifier("launcher.shortcut." + id)
            if shortcutUnavailable {
                keys.attributedStringValue = NSAttributedString(string: shortcut.title, attributes: [.font: keys.font!, .foregroundColor: Style.muted, .strikethroughStyle: NSUnderlineStyle.single.rawValue])
            }
            content.addArrangedSubview(keys); toolTip = shortcut.help; setAccessibilityHelp(shortcut.help)
        }
        content.translatesAutoresizingMaskIntoConstraints = false; addSubview(content)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 70),
            picture.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14), picture.centerYAnchor.constraint(equalTo: centerYAnchor),
            picture.widthAnchor.constraint(equalToConstant: 40), picture.heightAnchor.constraint(equalToConstant: 40),
            content.leadingAnchor.constraint(equalTo: picture.trailingAnchor, constant: 12), content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            content.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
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
        let tile = root.hitTest(point) as? LauncherTile
        if tile !== clicked { clicked = nil }
        guard let tile, tile !== clicked, !tile.pressed, !tile.dragged else {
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
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshImage(hovered: hoverState.hovered)
    }
    private func refreshImage(hovered: Bool) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        picture.image = imageForState(hovered, dark) ?? Assets.toolImage(icon, hovered: hovered)
            ?? NSImage(systemSymbolName: "shippingbox", accessibilityDescription: nil)
    }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        (pressed ? Style.adaptive(0xDDE9FF, 0x283B60, rose: 0xECD4DA, lavender: 0xE0D5FF, minimal: (0xE8E8E8, 0x424242)) : hoverState.hovered ? Style.soft : Style.surface).setFill(); path.fill()
        (pressed ? Style.adaptive(0xA9C6FC, 0x5073AB, rose: 0xD5A8B5, lavender: 0xBFA7FF, minimal: (0x8A8A8A, 0x808080)) : Style.line).setStroke(); path.stroke()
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

private final class LauncherGrid: NSStackView {
    var preview: ((LauncherTile, NSPoint) -> Bool)?
    var drop: (() -> Bool)?
    var cancel: (() -> Void)?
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
    var query = ""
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
    var homeResults: NSStackView?
    private var homeTiles: [String: LauncherTile] = [:]
    private var homeRows: [NSStackView] = []
    private var visibleHomeIDs: [String]?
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
        title = Self.productName; titleVisibility = .hidden; titlebarAppearsTransparent = true
        minSize = CGSize(width: 900, height: 600); isReleasedWhenClosed = false
        collectionBehavior = .fullScreenNone
        center(); render()
        WindowPlacement.remember(self, directory: host.runtime.dataRoot.appendingPathComponent("window-state", isDirectory: true))
    }
    deinit { if let inputSourceObserver { DistributedNotificationCenter.default().removeObserver(inputSourceObserver) }; if let observer { NotificationCenter.default.removeObserver(observer) } }
    func refreshUpdate() {
        updateButton?.isHidden = host.updater.release == nil
        updateButton?.toolTip = host.updater.release.map { t("升级到 ZBox \($0.version)", "Update to ZBox \($0.version)") }
        updateCheckButton?.toolTip = host.updater.status
    }
    func navigate(_ destination: String) {
        if destination != page, !leaveUserModelEditor() { return }
        if destination != page, host.runtime.manifests[destination] != nil {
            settingsReturnPage = page == "home" ? "home" : "my"
        }
        page = destination; query = ""; homeQuery = ""; selectedSection = nil; render()
    }
    override func performClose(_ sender: Any?) { miniaturize(sender) }
    override func resignKey() { LightAppHover.clear(in: self); super.resignKey() }
    override func sendEvent(_ event: NSEvent) {
        if page == "home", event.type == .mouseMoved {
            LauncherTile.trackPointer(in: self, at: event.locationInWindow)
        }
        if let header = windowHeader, handleTitlebarDrag(event, in: header.convert(header.bounds, to: nil)) { return }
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
        acceptsMouseMovedEvents = page == "home"
        homeTiles.removeAll(); homeRows.removeAll(); visibleHomeIDs = nil; previewMove = nil
        if let inputSourceObserver { DistributedNotificationCenter.default().removeObserver(inputSourceObserver); self.inputSourceObserver = nil }
        inputRuleFilter = nil
        let preserve = renderedPage == page
        let outerOffset = preserve ? scroll?.contentView.bounds.origin : nil
        let innerOffset = preserve ? settingsScroll?.contentView.bounds.origin : nil
        renderedPage = page
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        categories.removeAll(); categoryButtons.removeAll()
        settingsBody = nil; categoryList = nil; settingsScroll = nil
        search = nil; homeResults = nil; marketResults = nil; replyResults = nil
        let root = HostBackdrop(Style.workspace); root.wantsLayer = true; contentView = root
        let header = WindowHeader(Style.surface); header.region = .header; windowHeader = header; header.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(header)
        let caption = label(Self.productName, size: 12, secondary: true)
        caption.translatesAutoresizingMaskIntoConstraints = false; header.addSubview(caption)
        let aboutButton = ActionButton("", symbol: "info") { [weak self] in self?.navigate("about") }
        aboutButton.iconOnly = true; aboutButton.glyphSize = 16
        aboutButton.widthAnchor.constraint(equalToConstant: LightAppWindowChrome.buttonSize.width).isActive = true
        aboutButton.heightAnchor.constraint(equalToConstant: LightAppWindowChrome.buttonSize.height).isActive = true
        aboutButton.identifier = NSUserInterfaceItemIdentifier("host.about")
        aboutButton.toolTip = t("关于我们", "About us"); aboutButton.setAccessibilityLabel(aboutButton.toolTip)
        let settings = LightAppWindowChrome.settingsButton(english: host.context["language"] == "en") { [weak self] in self?.navigate("general") }
        settings.identifier = NSUserInterfaceItemIdentifier("host.general-settings")
        settings.toolTip = t("通用设置", "General settings"); settings.setAccessibilityLabel(settings.toolTip)
        let headerActions = stack([aboutButton, settings], vertical: false, spacing: 8)
        headerActions.translatesAutoresizingMaskIntoConstraints = false; header.addSubview(headerActions)
        let sidebar = HostBackdrop(Style.sidebar); sidebar.region = .sidebar; sidebar.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(sidebar)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor), header.leadingAnchor.constraint(equalTo: root.leadingAnchor), header.trailingAnchor.constraint(equalTo: root.trailingAnchor), header.heightAnchor.constraint(equalToConstant: 44),
            caption.centerXAnchor.constraint(equalTo: header.centerXAnchor), caption.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            headerActions.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -12), headerActions.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor), sidebar.topAnchor.constraint(equalTo: header.bottomAnchor), sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor), sidebar.widthAnchor.constraint(equalToConstant: 208)
        ])
        let brand = stack([Assets.brand(size: 38), label(Self.productName, size: 18, weight: .semibold)], vertical: false, spacing: 10)
        brand.translatesAutoresizingMaskIntoConstraints = false; sidebar.addSubview(brand)
        let nav = stack([], spacing: 5); nav.translatesAutoresizingMaskIntoConstraints = false; sidebar.addSubview(nav)
        let active = page.hasPrefix("details:") ? "discover" : ["home", "discover", "statistics"].contains(page) ? page : "my"
        for (id, zh, en, icon) in [("home", "首页", "Home", "home"), ("discover", "发现", "Discover", "compass"), ("statistics", "统计", "Statistics", "chart"), ("my", "我的", "My", "user")] {
            let button = ActionButton(t(zh, en), symbol: icon) { [weak self] in self?.navigate(id) }
            button.tone = .navigation; button.selected = id == active; button.font = .systemFont(ofSize: 14, weight: id == active ? .semibold : .regular)
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true; nav.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: nav.widthAnchor).isActive = true
        }
        let footerRowHeight: CGFloat = 32
        let footerIconSize: CGFloat = 15
        let footerLabelSpacing: CGFloat = 4
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? t("开发版", "Development")
        let appInfo = stack([
            IconView("box", size: footerIconSize, color: Style.muted),
            label("\(Self.productName) \(version)", size: 12, secondary: true)
        ], vertical: false, spacing: footerLabelSpacing)
        let followButton = NSButton(title: t("公众号：AI造物说", "WeChat: AI造物说"), target: self, action: #selector(showWechatQRCode(_:)))
        followButton.isBordered = false
        followButton.attributedTitle = NSAttributedString(string: followButton.title, attributes: [
            .font: NSFont(name: "PingFangSC-Regular", size: 12) ?? .systemFont(ofSize: 12), .foregroundColor: Style.secondary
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
            label(t("开源仓库：", "Open source:"), size: 12, secondary: true)
        ], vertical: false, spacing: footerLabelSpacing)
        let repositories = stack([
            repositoryLabel,
            repositoryButton("Gitee", url: URL(string: "https://gitee.com/zhidapro/zbox-mac")!, tint: Style.adaptive(0xC71D23, 0xFF686E)),
            repositoryButton("GitHub", url: URL(string: "https://github.com/zhidapro/zbox-mac")!, tint: Style.adaptive(0x0969DA, 0x58A6FF))
        ], vertical: false, spacing: 4)
        let update = ActionButton(t("下载并安装更新", "Download and install update"), symbol: "download", primary: true) { [weak self] in self?.host.updater.start() }
        update.backgroundInset = 4; update.glyphSize = 14
        update.iconOnly = true; update.identifier = NSUserInterfaceItemIdentifier("app.update")
        update.widthAnchor.constraint(equalToConstant: footerRowHeight).isActive = true; update.heightAnchor.constraint(equalToConstant: footerRowHeight).isActive = true
        updateButton = update; refreshUpdate()
        let versionRow = stack([appInfo, NSView(), update], vertical: false, spacing: 6)
        let footerRows = [followButton, repositories, versionRow] as [NSView]
        let sidebarFooter = stack(footerRows, spacing: 0)
        NSLayoutConstraint.activate(footerRows.map { $0.heightAnchor.constraint(equalToConstant: footerRowHeight) })
        versionRow.widthAnchor.constraint(equalTo: sidebarFooter.widthAnchor).isActive = true
        sidebarFooter.translatesAutoresizingMaskIntoConstraints = false; sidebar.addSubview(sidebarFooter)
        NSLayoutConstraint.activate([
            brand.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 24), brand.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 29),
            nav.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 15), nav.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -15), nav.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 30),
            sidebarFooter.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16), sidebarFooter.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12), sidebarFooter.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -23)
        ])
        line(in: sidebar, horizontal: false)
        let footerDivider = Surface(Style.line); footerDivider.translatesAutoresizingMaskIntoConstraints = false; sidebar.addSubview(footerDivider)
        NSLayoutConstraint.activate([footerDivider.heightAnchor.constraint(equalToConstant: 1), footerDivider.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 15), footerDivider.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -15), footerDivider.bottomAnchor.constraint(equalTo: sidebarFooter.topAnchor, constant: -16)])
        line(in: header)

        let body = stack([], spacing: 23); body.translatesAutoresizingMaskIntoConstraints = false
        if page == "general" || host.runtime.names[page] != nil {
            scroll = nil
            root.addSubview(body)
            NSLayoutConstraint.activate([
                body.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: 38),
                body.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -38),
                body.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 32),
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
        let hasPageHeader = page == "discover" || page == "statistics"
        if hasPageHeader {
            pageHeader.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(pageHeader, positioned: .below, relativeTo: scroll)
            NSLayoutConstraint.activate([
                pageHeader.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 38),
                pageHeader.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -38),
                pageHeader.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 32)
            ])
        }
        let headerGap: CGFloat = hasPageHeader ? 12 : 0
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor), scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: hasPageHeader ? pageHeader.bottomAnchor : header.bottomAnchor, constant: headerGap),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            body.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 38), body.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -38),
            body.topAnchor.constraint(equalTo: document.topAnchor, constant: hasPageHeader ? body.spacing - headerGap : 32),
            body.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24)
        ])
        if page == "home" { home(body) }
        else if page == "my" { my(body) }
        else if page == "discover" { discover(body, header: pageHeader) }
        else if page.hasPrefix("details:") { pluginDetails(body, id: String(page.dropFirst(8))) }
        else if page == "statistics" { statistics(body, header: pageHeader) }
        else if page == "about" { about(body) }
        else if page == "feedback" { feedback(body) }
        root.layoutSubtreeIfNeeded()
        if let outerOffset { scroll.contentView.scroll(to: outerOffset); scroll.reflectScrolledClipView(scroll.contentView) }
        root.display()
    }
    func line(in parent: NSView, horizontal: Bool = true) {
        let line = Surface(Style.line); line.translatesAutoresizingMaskIntoConstraints = false; parent.addSubview(line)
        NSLayoutConstraint.activate(horizontal ? [line.leadingAnchor.constraint(equalTo: parent.leadingAnchor), line.trailingAnchor.constraint(equalTo: parent.trailingAnchor), line.bottomAnchor.constraint(equalTo: parent.bottomAnchor), line.heightAnchor.constraint(equalToConstant: 1)] : [line.topAnchor.constraint(equalTo: parent.topAnchor), line.bottomAnchor.constraint(equalTo: parent.bottomAnchor), line.trailingAnchor.constraint(equalTo: parent.trailingAnchor), line.widthAnchor.constraint(equalToConstant: 1)])
    }
    func add(_ view: NSView, to body: NSStackView) { body.addArrangedSubview(view); view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }
    func heading(_ text: String, _ subtitle: String) -> NSView { stack([label(text, size: 27, weight: .semibold), label(subtitle, size: 13, secondary: true)], spacing: 7) }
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
        search.widthAnchor.constraint(equalToConstant: 270).isActive = true
        search.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return search
    }
    func home(_ body: NSStackView) {
        let search = searchField(t("搜索轻应用", "Search light apps"), value: homeQuery, action: #selector(searchHome(_:))); self.search = search
        add(stack([heading(t("首页", "Home"), t("单击图标打开轻应用，拖动可调整顺序。", "Click to open a tool. Drag to reorder.")), NSView(), search], vertical: false, spacing: 20), to: body)
        let results = LauncherGrid()
        results.orientation = .vertical; results.alignment = .leading; results.spacing = 10
        results.registerForDraggedTypes([LauncherTile.type])
        results.preview = { [weak self] in self?.previewHomeDrag($0, at: $1) ?? false }
        results.drop = { [weak self] in self?.finishHomeDrag(commit: true) ?? false }
        results.cancel = { [weak self] in _ = self?.finishHomeDrag(commit: false) }
        homeResults = results; add(results, to: body)
        updateHomeTools()
    }
    @objc func searchHome(_ field: NSSearchField) {
        homeQuery = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines); updateHomeTools()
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
        guard let body = homeResults else { return }
        let installed = host.preferences.order.filter { host.runtime.states[$0]?.installed == true && (host.runtime.states[$0]?.enabled == true || HostTools.entry($0) == .settings) }
        let names = host.runtime.names
        let ids = installed.filter { id in
            if homeQuery.isEmpty || (names[id] ?? id).localizedCaseInsensitiveContains(homeQuery) { return true }
            switch id {
            case "official.input-source": return "Input Switch 输入法切换".localizedCaseInsensitiveContains(homeQuery)
            case "official.daily-reminder": return "Habit Reminders".localizedCaseInsensitiveContains(homeQuery)
            case "official.prompt-library": return "提示词库 提示词管理 提示词市场 Prompt Library promptlibrary tishiciku".localizedCaseInsensitiveContains(homeQuery)
            case "official.network-assistant": return "Network Assistant 网络助手 本机 IP 本机IP 局域网 网关 子网掩码 公网 IP IPv4 IPv6 网站连通性 网站分流".localizedCaseInsensitiveContains(homeQuery)
            case "official.hot-news": return "热点新闻 热搜 热榜 Trending News Hot News hotnews redianxinwen".localizedCaseInsensitiveContains(homeQuery)
            case "official.timestamp": return "Unix Timestamp Unix时间戳 Unix 时间戳 日期时间转换".localizedCaseInsensitiveContains(homeQuery)
            default: return false
            }
        }
        guard ids != visibleHomeIDs else { return }
        visibleHomeIDs = ids
        body.arrangedSubviews.filter { !($0 is NSStackView) }.forEach { $0.removeFromSuperview() }
        let showsShortcuts = host.preferences.showHomeShortcuts != false
        for id in ids where homeTiles[id] == nil {
            let shortcut = homeShortcut(id)
            let manifest = host.runtime.manifests[id], root = host.runtime.package(id)
            let tile = LauncherTile(id: id, name: id == "official.daily-reminder" ? t("习惯提醒", "Habit Reminders") : id == "official.translator" ? t("外语翻译", "Translator") : names[id] ?? id, icon: HostTools.icons[id] ?? "box", imageForState: { [weak self] hovered, dark in self?.homeImage(manifest, root: root, hovered: hovered, dark: dark) }, shortcut: shortcut, shortcutUnavailable: shortcut.configured && host.shortcutFailures[id] != nil, showsShortcut: showsShortcuts)
            tile.open = { [weak self] in self?.host.launchHomeTool(id) }
            tile.dragEnded = { [weak self] in _ = self?.finishHomeDrag(commit: false) }
            homeTiles[id] = tile
        }
        previewMove = nil
        layoutHomeTiles(ids, in: body)
        if installed.isEmpty { body.addArrangedSubview(label(t("暂无可用轻应用，可前往发现页查看。", "No light apps available on Home. Browse Discover for light apps."), secondary: true)) }
        else if ids.isEmpty { body.addArrangedSubview(label(t("没有找到相关轻应用，请尝试其他关键词。", "No matching tools. Try another keyword."), secondary: true)) }
    }

    func previewHomeDrag(_ source: LauncherTile, at location: NSPoint) -> Bool {
        guard let ids = visibleHomeIDs, let from = ids.firstIndex(of: source.id), homeTiles[source.id] === source,
              let body = homeResults else { return false }
        body.layoutSubtreeIfNeeded()
        let slots = homeRows.flatMap(\.arrangedSubviews).prefix(ids.count)
        guard let to = slots.firstIndex(where: {
            $0.convert($0.bounds, to: nil).insetBy(dx: -5, dy: -5).contains(location)
        }) else { _ = finishHomeDrag(commit: false); return false }
        if previewMove?.source == source.id && previewMove?.target == ids[to] { return true }
        var preview = ids
        preview.remove(at: from); preview.insert(source.id, at: to)
        previewMove = (source.id, ids[to])
        layoutHomeTiles(preview, in: body)
        return true
    }

    @discardableResult
    func finishHomeDrag(commit: Bool) -> Bool {
        guard let move = previewMove, let body = homeResults, let ids = visibleHomeIDs else { return false }
        previewMove = nil
        if commit, move.source != move.target,
           let target = host.preferences.order.firstIndex(of: move.target),
           let from = host.preferences.order.firstIndex(of: move.source) {
            host.preferences.order.remove(at: from); host.preferences.order.insert(move.source, at: target)
            host.savePreferences(); updateHomeTools()
        } else { layoutHomeTiles(ids, in: body) }
        return true
    }

    private func layoutHomeTiles(_ ids: [String], in body: NSStackView) {
        let rowCount = (ids.count + 2) / 3
        while homeRows.count > rowCount { homeRows.removeLast().removeFromSuperview() }
        for index in 0..<rowCount {
            if index == homeRows.count {
                let row = stack([], vertical: false, spacing: 10)
                row.distribution = .fillEqually; homeRows.append(row); add(row, to: body)
            }
            let row = homeRows[index]
            for column in 0..<3 {
                let position = index * 3 + column
                let tile = position < ids.count ? homeTiles[ids[position]] : nil
                let current = row.arrangedSubviews.indices.contains(column) ? row.arrangedSubviews[column] : nil
                if let current, tile === current || (tile == nil && !(current is LauncherTile)) { continue }
                current?.removeFromSuperview()
                tile?.removeFromSuperview()
                row.insertArrangedSubview(tile ?? NSView(), at: column)
            }
        }
    }
    func invalidateHomeIcons() { homeIcons.removeAllObjects() }

    private static func readHomeIcon(_ file: URL) -> NSImage? {
        guard file.pathExtension.lowercased() == "png" else { return NSImage(contentsOf: file) }
        // Keep 3x pixels for the 40 pt tile without retaining full-size PNGs.
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 120
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: bitmap, size: .zero)
    }

    private func bundledHomeIcon(for id: String, path: String, installed file: URL) -> NSImage? {
        guard let app = HostTools.byID[id] else { return nil }
        let skin = (path as NSString).deletingLastPathComponent
        let filename = (path as NSString).lastPathComponent
        guard ["clear-sky", "rose-white", "lavender", "minimal", "minimal-dark"].contains(skin),
              ["icon.png", "icon-hover.png"].contains(filename) else { return nil }
        let original = host.runtime.defaults.appendingPathComponent(id).appendingPathComponent(path)
        // Different installed versions can carry different artwork for the same path.
        guard let bundled = try? Data(contentsOf: original, options: .mappedIfSafe),
              let installed = try? Data(contentsOf: file, options: .mappedIfSafe), installed == bundled else { return nil }
        let suffix = filename == "icon-hover.png" ? "-hover" : ""
        return Assets.image("tools/\(skin)/\(app.icon)\(suffix)-120.png")
    }

    private func homeImage(_ manifest: Manifest?, root: URL, hovered: Bool, dark: Bool) -> NSImage? {
        guard let manifest else { return nil }
        func load(_ path: String?) -> NSImage? {
            guard let path else { return nil }
            let key = "\(root.path)/\(manifest.version ?? "")/\(path)" as NSString
            if let cached = homeIcons.object(forKey: key) { return cached }
            let base = root.resolvingSymlinksInPath().standardizedFileURL
            let file = base.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
            guard file.path.hasPrefix(base.path + "/"),
                  let image = bundledHomeIcon(for: manifest.id, path: path, installed: file) ?? loadHomeIcon(file) else { return nil }
            homeIcons.setObject(image, forKey: key)
            return image
        }
        return load(manifest.iconPath(skin: Style.skin, dark: dark, hovered: hovered))
            ?? load(manifest.iconPath(skin: "classic", dark: false, hovered: hovered))
            ?? (hovered ? homeImage(manifest, root: root, hovered: false, dark: dark) : nil)
    }
    func pluginImage(_ id: String, hovered: Bool = false) -> NSImage? {
        guard let manifest = host.runtime.manifests[id] else { return nil }
        return Assets.packageImage(manifest, root: host.runtime.package(id), hovered: hovered)
    }
    func menuCard(_ title: String, subtitle: String = "", icon: String, neutral: Bool = false, image: NSImage? = nil, hoverImage: NSImage? = nil, updateVersion: String? = nil, action: @escaping () -> Void) -> NSView {
        let button = CardButton(action: action)
        let text = stack(subtitle.isEmpty ? [label(title, size: 13, weight: .semibold)] : [label(title, size: 14, weight: .semibold), label(subtitle, size: 12, secondary: true)], spacing: 3)
        if let updateVersion {
            let update = label(t("有新版本", "Update available"), size: 11, weight: .medium)
            update.textColor = Style.blue; text.addArrangedSubview(update)
            button.toolTip = t("可升级至 \(updateVersion)", "Update to \(updateVersion)")
        }
        let picture: NSView
        if !neutral {
            let view = NSImageView(); view.image = image ?? Assets.toolImage(icon) ?? NSImage(systemSymbolName: "shippingbox", accessibilityDescription: nil)
            button.lightApp = true; button.hoverState.configure(view, hoverImage: hoverImage ?? (image == nil ? Assets.toolImage(icon, hovered: true) : nil))
            view.widthAnchor.constraint(equalToConstant: 40).isActive = true; view.heightAnchor.constraint(equalToConstant: 40).isActive = true; picture = view
        } else { picture = toolIcon(icon, neutral: neutral) }
        let content = stack([picture, text, NSView(), IconView("chevron", size: 15, color: Style.muted)], vertical: false, spacing: subtitle.isEmpty ? 10 : 13)
        content.translatesAutoresizingMaskIntoConstraints = false; button.addSubview(content)
        NSLayoutConstraint.activate([content.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 17), content.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -17), content.topAnchor.constraint(equalTo: button.topAnchor, constant: 17), content.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -17), button.heightAnchor.constraint(greaterThanOrEqualToConstant: subtitle.isEmpty ? 90 : 78)])
        button.setAccessibilityLabel(title); return button
    }
    func my(_ body: NSStackView) {
        title(body, t("我的", "My"), t("管理你的轻应用，把工具调成顺手的样子。", "Manage your light apps and make them work your way."))
        let preferences = label(t("设置与关于", "Settings and about"), size: 18, weight: .semibold)
        body.addArrangedSubview(preferences); body.setCustomSpacing(12, after: preferences)
        let settingsCards = [
            menuCard(t("通用设置", "General settings"), subtitle: t("启动、后台运行、外观与语言", "Startup, background, appearance and language"), icon: "settings", neutral: true) { [weak self] in self?.navigate("general") },
            menuCard(t("关于我们", "About us"), subtitle: t("了解 ZBox", "Meet ZBox"), icon: "info", neutral: true) { [weak self] in self?.navigate("about") }
        ]
        add(grid(settingsCards, columns: 2), to: body)
        settingsCards[1].heightAnchor.constraint(equalTo: settingsCards[0].heightAnchor).isActive = true
        let ids = host.preferences.order.filter { host.runtime.states[$0]?.installed == true && host.runtime.states[$0]?.enabled == true }
        let discover = ActionButton(t("发现更多", "Discover more"), symbol: "plus", primary: true) { [weak self] in self?.navigate("discover") }
        discover.font = .systemFont(ofSize: 12, weight: .medium); discover.heightAnchor.constraint(equalToConstant: 30).isActive = true
        let count = t("\(ids.count) 个", ids.count == 1 ? "1 app" : "\(ids.count) apps")
        add(stack([label(t("已启用的应用", "Enabled apps"), size: 18, weight: .semibold), label(count, size: 12, secondary: true), NSView(), discover], vertical: false, spacing: 8), to: body)
        add(grid(ids.map { id in
            let version = host.runtime.manifests[id]?.version ?? host.runtime.states[id]?.version ?? t("旧版", "Legacy")
            return menuCard(host.runtime.names[id] ?? id, subtitle: t("版本 \(version)", "Version \(version)"), icon: HostTools.icons[id] ?? "box", image: pluginImage(id), hoverImage: pluginImage(id, hovered: true), updateVersion: host.runtime.bundledUpdate(id)?.version) { [weak self] in self?.navigate(id) }
        }, columns: 3), to: body)
        body.addArrangedSubview(stack([IconView("settings", size: 18, color: Style.muted), label(t("点击轻应用可进入设置。可前往发现页启用其他轻应用。", "Choose a light app to open its settings. Go to Discover to enable other light apps."), size: 12, secondary: true)], vertical: false, spacing: 8))
    }
    func discover(_ body: NSStackView, header: NSStackView) {
        let search = searchField(t("搜索轻应用", "Search light apps"), value: marketQuery, action: #selector(searchMarket(_:))); self.search = search
        let head = stack([heading(t("发现", "Discover"), t("浏览轻应用，查看介绍和启用状态。", "Browse light apps, read about them, and check their status.")), NSView(), search], vertical: false, spacing: 20)
        add(head, to: header)
        let chips = stack([], vertical: false, spacing: 8)
        let categoryNames = [t("全部", "All"), t("办公效率", "Productivity"), t("研发设计", "Development"), t("内容创作", "Content Creation"), t("生活日常", "Everyday")]
        let ids = HostTools.ids.filter { host.runtime.states[$0]?.installed == true }
        for (index, title) in categoryNames.enumerated() {
            let count = index == 0 ? ids.count + discoveredImportedApps.count : ids.filter { HostTools.category($0) == index }.count
            let name = "\(title) \(count)"
            let chip = ActionButton(name) { [weak self] in self?.marketCategory = index; self?.render() }; chip.tone = .chip; chip.selected = marketCategory == index; chips.addArrangedSubview(chip)
        }
        add(stack([chips, NSView()], vertical: false, spacing: 12), to: header)
        let results = stack([], spacing: 23); marketResults = results; add(results, to: body)
        updateMarketTools()
    }
    func discoverySummary(_ item: HostTools.App) -> String {
        switch item.id {
        case "official.input-source": return t(item.summary, "Select input sources automatically for each app, preserving temporary manual choices.")
        case "official.recorder": return t(item.summary, "Record microphone and system audio, pause, resume and save automatically.")
        case "official.notes-export": return t(item.summary, "Export notes and attachments as Markdown or HTML.")
        case "official.prompt-library": return t(item.summary, "Organize prompts with groups and tags, fill variables, copy prompts and explore marketplaces.")
        case "official.wechat-editor": return t(item.summary, "Edit, save and format articles for WeChat.")
        case "official.sql": return t(item.summary, "Format, minify and clean standard SQL and locate syntax errors.")
        case "official.network-assistant": return t(item.summary, "View your local IP and public IPv4, check connectivity and compare website exits.")
        case "official.hot-news": return t(item.summary, "Browse and search trending stories by source. Open articles and topics in your browser.")
        case "official.timestamp": return t(item.summary, "Convert between Unix timestamps and dates, including batches and time zones.")
        case "official.image-workbench": return t(item.summary, "Compress, crop, combine and batch-process images locally.")
        default: return item.summary
        }
    }
    func updateMarketTools() {
        guard let body = marketResults else { return }
        body.arrangedSubviews.forEach { body.removeArrangedSubview($0); $0.removeFromSuperview() }
        let visible = HostTools.catalog.filter { item in
            let id = item.id
            guard host.runtime.states[id]?.installed == true else { return false }
            let category = HostTools.category(id)
            return (marketCategory == 0 || marketCategory == category) && (marketQuery.isEmpty || (item.name + item.summary + item.english).localizedCaseInsensitiveContains(marketQuery))
        }
        add(grid(visible.map { item in
            let id = item.id
            let categoryName = ["", t("办公效率", "Productivity"), t("研发设计", "Development"), t("内容创作", "Content Creation"), t("生活日常", "Everyday")][HostTools.category(id)]
            let picture = NSImageView(); picture.image = Assets.toolImage(item.icon) ?? NSImage(systemSymbolName: "shippingbox", accessibilityDescription: nil)
            picture.widthAnchor.constraint(equalToConstant: 36).isActive = true; picture.heightAnchor.constraint(equalToConstant: 36).isActive = true
            let top = stack([picture, stack([label(id == "official.input-source" ? t("输入法切换", "Input Switch") : id == "official.daily-reminder" ? t("习惯提醒", "Habit Reminders") : id == "official.recorder" ? t("录音机", "Voice Recorder") : id == "official.notes-export" ? t("导出备忘录", "Export Notes") : id == "official.wechat-editor" ? t("公众号排版", "WeChat Formatter") : id == "official.image-workbench" ? t("图像处理", "Image Studio") : ["official.sql", "official.timestamp", "official.network-assistant", "official.hot-news", "official.prompt-library"].contains(id) ? t(item.name, item.english) : item.name, size: 15, weight: .semibold), label(categoryName, size: 12, secondary: true)], spacing: 3)], vertical: false, spacing: 12)
            let details = ActionButton(t("查看详情", "Details"), symbol: "chevron") { [weak self] in
                self?.navigate("details:" + id)
            }; details.tone = .text; details.identifier = NSUserInterfaceItemIdentifier("details." + id)
            let description = label(discoverySummary(item), size: 12, secondary: true)
            description.heightAnchor.constraint(greaterThanOrEqualToConstant: 42).isActive = true
            let content = stack([top, description, stack([details, NSView(), pluginStatusBadge(id)], vertical: false)], spacing: 13)
            let card = DiscoveryCard(Style.surface, border: Style.line, radius: 10); fill(content, in: card, inset: 15)
            card.hoverState.configure(picture, hoverImage: Assets.toolImage(item.icon, hovered: true))
            for view in content.arrangedSubviews { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
            card.heightAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true
            return card
        }, columns: 3, gap: 16), to: body)
        let imported = marketCategory == 0 ? discoveredImportedApps.filter { marketQuery.isEmpty || $0.value.name.localizedCaseInsensitiveContains(marketQuery) } : []
        for (id, manifest) in imported {
            let details = ActionButton(t("查看详情", "Details")) { [weak self] in self?.navigate("details:" + id) }
            let metadata = stack([label(manifest.name, size: 15, weight: .semibold), NSView(), details, pluginStatusBadge(id)], vertical: false)
            add(metadata, to: body)
        }
        if visible.isEmpty && imported.isEmpty { body.addArrangedSubview(label(t("没有找到相关轻应用。", "No matching light apps."), secondary: true)) }
    }
    private var discoveredImportedApps: [(key: String, value: Manifest)] {
        host.runtime.manifests.filter { id, _ in
            host.runtime.states[id]?.installed == true && !HostTools.ids.contains(id) && !id.hasPrefix("dev.")
        }.sorted { $0.value.name < $1.value.name }
    }
    @objc func searchMarket(_ field: NSSearchField) { marketQuery = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines); updateMarketTools() }
    func back(_ body: NSStackView) {
        let destination = host.runtime.manifests[page] != nil ? settingsReturnPage : "my"
        let title = destination == "home" ? t("返回首页", "Back to Home") : t("返回我的", "Back to My")
        let button = ActionButton(title, symbol: "back") { [weak self] in self?.navigate(destination) }; button.tone = .text
        if page == "official.prompt-library" {
            let open = ActionButton(t("打开提示词库", "Open Prompt Library")) { [weak self] in self?.host.launchHomeTool("official.prompt-library") }
            open.identifier = NSUserInterfaceItemIdentifier("prompt-library.open")
            open.isEnabled = host.runtime.states[page]?.installed == true && host.runtime.states[page]?.enabled == true
            let header = stack([button, NSView(), open], vertical: false)
            add(header, to: body); body.setCustomSpacing(24, after: header)
        } else {
            body.addArrangedSubview(button); body.setCustomSpacing(24, after: button)
        }
    }
    func backAndSearch(_ body: NSStackView, title: String, subtitle: String) {
        back(body)
        let search = searchField(t("搜索本页设置", "Search this page"), value: query, action: #selector(searchPage(_:))); self.search = search
        add(stack([heading(title, subtitle), NSView(), search], vertical: false, spacing: 20), to: body)
        let categoryBox = NSView(); categoryBox.widthAnchor.constraint(equalToConstant: 144).isActive = true
        let links = stack([], spacing: 6); links.translatesAutoresizingMaskIntoConstraints = false; categoryBox.addSubview(links)
        NSLayoutConstraint.activate([links.leadingAnchor.constraint(equalTo: categoryBox.leadingAnchor), links.trailingAnchor.constraint(equalTo: categoryBox.trailingAnchor, constant: -8), links.topAnchor.constraint(equalTo: categoryBox.topAnchor)])
        line(in: categoryBox, horizontal: false)
        let settingsScroll = NSScrollView(); settingsScroll.hasVerticalScroller = true; settingsScroll.autohidesScrollers = true; settingsScroll.scrollerStyle = .overlay; settingsScroll.drawsBackground = false
        let document = PageView(); settingsScroll.documentView = document; document.translatesAutoresizingMaskIntoConstraints = false
        let details = stack([], spacing: 28); details.translatesAutoresizingMaskIntoConstraints = false; document.addSubview(details)
        NSLayoutConstraint.activate([document.widthAnchor.constraint(equalTo: settingsScroll.contentView.widthAnchor), details.topAnchor.constraint(equalTo: document.topAnchor), details.leadingAnchor.constraint(equalTo: document.leadingAnchor), details.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -8), details.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -16)])
        let surface = stack([categoryBox, settingsScroll], vertical: false, spacing: 30); surface.alignment = .top
        add(surface, to: body)
        categoryBox.heightAnchor.constraint(equalTo: surface.heightAnchor).isActive = true
        settingsScroll.heightAnchor.constraint(equalTo: surface.heightAnchor).isActive = true
        settingsScroll.widthAnchor.constraint(equalTo: surface.widthAnchor, constant: -174).isActive = true
        settingsBody = details; categoryList = links; self.settingsScroll = settingsScroll
    }
    @objc func searchPage(_ field: NSSearchField) {
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value != query else { return }
        query = value; selectedSection = nil; replyResults = nil
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        categories.removeAll(); categoryButtons.removeAll()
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
            if row.0.contains("提醒") || row.0.contains("Confirm before") { return t("应用提醒", "App reminders") }
            if title.contains("权限") || ["System permissions", "System permission"].contains(title) { return t("系统权限", "System permissions") }
            if ["底部窗口", "Bottom panel", "浮窗与操作", "外观界面"].contains(title) { return t("外观界面", "Appearance") }
            if ["历史保留", "Retention"].contains(title) { return t("应用数据", "App data") }
            return t("基础设置", "Basic settings")
        }
        for key in grouped.keys.sorted() {
            let destination = routed && key != t("基础设置", "Basic settings") ? pluginGroup(key) : body
            if title != key { destination.addArrangedSubview(label(title, size: 13, weight: .semibold)) }
            let indices = grouped[key]!
            add(rowGroup(indices.map { rows[$0] }, icons: indices.compactMap { $0 < icons.count ? icons[$0] : nil }), to: destination)
        }
    }
    func section(_ title: String, subtitle: String, rows: [(String, String, NSView)], applicationShortcuts: Bool = false) {
        let filtered = rows.filter { matches(title + " " + subtitle + " " + $0.0 + " " + $0.1) }
        guard !filtered.isEmpty, let target = settingsBody else { return }
        let group = stack([], spacing: 8)
        if !categories.isEmpty { let divider = Surface(Style.line); divider.heightAnchor.constraint(equalToConstant: 1).isActive = true; add(divider, to: group); group.setCustomSpacing(28, after: divider) }
        let heading = label(title, size: 18, weight: .semibold)
        if let (glyph, color) = generalGroupIcon(title) {
            group.addArrangedSubview(stack([IconView(glyph, size: 21, color: color), heading], vertical: false, spacing: 10))
        } else { group.addArrangedSubview(heading) }
        group.addArrangedSubview(label(subtitle, size: 12, secondary: true))
        group.setCustomSpacing(24, after: group.arrangedSubviews.last!)
        add(rowGroup(filtered, applicationShortcuts: applicationShortcuts), to: group); add(group, to: target); categories[title] = group
    }
    func rowGroup(_ rows: [(String, String, NSView)], icons: [String] = [], applicationShortcuts: Bool = false) -> NSView {
        let panel = Surface(Style.surface, border: Style.line, radius: 9)
        let contents = stack([], spacing: 0); contents.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(contents)
        NSLayoutConstraint.activate([contents.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 19), contents.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -19), contents.topAnchor.constraint(equalTo: panel.topAnchor), contents.bottomAnchor.constraint(equalTo: panel.bottomAnchor)])
        for (index, item) in rows.enumerated() {
            add(row(item.0, applicationShortcuts ? "" : item.1, item.2, icon: index < icons.count ? icons[index] : nil, leadingIcon: applicationShortcuts ? applicationIcon(item.1) : nil), to: contents)
            if index < rows.count - 1 { let divider = Surface(Style.line); divider.heightAnchor.constraint(equalToConstant: 1).isActive = true; add(divider, to: contents) }
        }
        return panel
    }
    func row(_ title: String, _ description: String, _ control: NSView, icon: String? = nil, leadingIcon: NSView? = nil) -> NSView {
        let text = stack(description.isEmpty ? [label(title, size: 14, weight: .semibold)] : [label(title, size: 14, weight: .semibold), label(description, size: 12, secondary: true)], spacing: 4)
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
            text.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: leadingIcon != nil ? 40 : icon == nil ? 0 : 64),
            text.trailingAnchor.constraint(equalTo: control.leadingAnchor, constant: -20),
            leadingIcon == nil ? text.topAnchor.constraint(equalTo: container.topAnchor, constant: 13) : text.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 13),
            leadingIcon == nil ? text.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -13) : text.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -13),
            text.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            control.trailingAnchor.constraint(equalTo: container.trailingAnchor), control.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            control.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 8), control.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -8),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: icon == nil ? 63 : 88)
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
            (t("随系统启动", "Launch at sign-in"), t("启动后进入后台，不自动打开主窗口。", "Start in the background without opening the main window."), toggle(SMAppService.mainApp.status == .enabled) { value in
                do { if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { showError("登录项设置失败：\(error.localizedDescription)") }
            }),
            (t("在后台保持运行", "Keep running in the background"), t("关闭主窗口后，已启用的工具仍可使用。", "Keep enabled tools available after closing the main window."), toggle(host.preferences.background) { [weak self] in self?.host.preferences.background = $0; self?.host.savePreferences() }),
            (t("显示菜单栏图标", "Show menu bar icon"), t("可从菜单栏打开主窗口或退出应用。", "Open the main window or quit from the menu bar."), toggle(host.preferences.menuBar) { [weak self] in self?.host.preferences.menuBar = $0; self?.host.savePreferences() }),
            (t("自动检查更新", "Automatically check for updates"), t("每天自动检查一次 ZBox 新版本；关闭后仍可手动检查。", "Automatically check for new ZBox versions once a day. Manual checks remain available when off."), automaticUpdates)
        ])
        section(t("通用快捷键", "General shortcuts"), subtitle: t("仅管理 ZBox 的通用操作，不包含各轻应用的动作。", "Manage ZBox actions here. Each light app has its own shortcuts."), rows: [(t("唤醒主窗口", "Open main window"), t("打开 ZBox 主窗口。", "Open the ZBox main window."), shortcut("host"))])
        if let group = categories[t("通用快捷键", "General shortcuts")] as? NSStackView { add(notice(t("轻应用的快捷键请在“我的 → 对应轻应用 → 快捷键”中设置。", "Configure light app shortcuts in My → app settings → Shortcuts.")), to: group) }
        section(t("桌面浮窗", "Desktop launcher"), subtitle: t("点击唤出、拖动移动、长按截图、拖入文件。", "Click to open, drag to move, hold to capture, or drop files."), rows: [
            (t("显示桌面浮窗", "Show desktop launcher"), t("可拖动并停留在屏幕任意位置。", "Drag and leave the launcher anywhere on your screen."), toggle(host.preferences.floatingLauncher == true) { [weak self] in self?.host.preferences.floatingLauncher = $0; self?.host.savePreferences() })
        ])
        let theme = Popup([(t("跟随系统", "System"), "system"), (t("浅色", "Light"), "light"), (t("深色", "Dark"), "dark")], selected: host.preferences.theme) { [weak self] in self?.host.preferences.theme = $0; self?.host.savePreferences(); self?.render() }
        let skin = Popup([(t("晴空蓝", "Sky Blue"), "clear-sky"), (t("暖白色", "Warm White"), "warm-workbench"), (t("玫瑰白", "Rose White"), "rose-white"), (t("薰衣草", "Lavender"), "lavender"), (t("极简风", "Minimal"), "minimal"), (t("经典蓝", "Classic Blue"), "classic")], selected: host.preferences.skin ?? "classic") { [weak self] in self?.host.preferences.skin = $0; self?.host.savePreferences(); self?.render() }
        skin.identifier = NSUserInterfaceItemIdentifier("general.skin")
        let language = Popup([(t("跟随系统", "System"), "auto"), ("简体中文", "zh-CN"), ("English", "en")], selected: host.preferences.language) { [weak self] in self?.host.preferences.language = $0; self?.host.savePreferences(); self?.render() }
        let homeShortcuts = toggle(host.preferences.showHomeShortcuts != false) { [weak self] in
            self?.host.preferences.showHomeShortcuts = $0; self?.host.savePreferences()
        }
        homeShortcuts.identifier = NSUserInterfaceItemIdentifier("general.showHomeShortcuts")
        section(t("外观与语言", "Appearance & language"), subtitle: t("主题与语言应用到所有轻应用。", "Theme and language apply to all light apps."), rows: [
            (t("主题", "Theme"), t("所有轻应用继承全局主题。", "All light apps use the global theme."), theme),
            (t("皮肤", "Skin"), t("极简风支持浅色与深色；其他皮肤仅应用于浅色。", "Minimal supports light and dark modes; other skins apply to light mode."), skin),
            (t("语言", "Language"), t("中文系统使用简体中文，其他系统使用英文。", "Chinese systems use Simplified Chinese; others use English."), language),
            (t("首页轻应用图标展示快捷键", "Show Home light app shortcuts"), t("开启时显示快捷键或状态标签；关闭后仅显示图标和名称。", "Show shortcuts or status labels. Turn off to show only icons and names."), homeShortcuts)
        ])
        categoryNavigation()
    }
    func pluginSettings(_ body: NSStackView, id: String) {
        guard let storedName = host.runtime.names[id] else { return }
        let name = id == "official.daily-reminder" ? t("习惯提醒", "Habit Reminders") : id == "official.translator" ? t("外语翻译", "Translator") : id == "official.screenshot" ? t("屏幕截图", "Screenshot") : storedName
        let capture = id == "official.screenshot", pin = id == "official.pin"
        backAndSearch(body, title: id == "official.recorder" ? t("录音机设置", "Recorder settings") : t(name + "设置", name + " settings"), subtitle: capture ? t("随手截取，清晰表达。", "Capture freely. Share clearly.") : pin ? "把参考留在视线里。" : t("管理轻应用的使用方式。", "Manage how you use this light app."))
        pluginSettingsContent(id)
    }
    func pluginGroup(_ title: String) -> NSStackView {
        if let group = pluginGroups[title] { return group }
        let group = stack([label(title, size: 18, weight: .semibold)], spacing: 12)
        pluginGroups[title] = group; return group
    }
    func pluginSettingsContent(_ id: String) {
        pluginGroups.removeAll()
        guard let storedName = host.runtime.names[id], let state = host.runtime.states[id] else { return }
        let name = id == "official.daily-reminder" ? t("习惯提醒", "Habit Reminders") : id == "official.translator" ? t("外语翻译", "Translator") : id == "official.screenshot" ? t("屏幕截图", "Screenshot") : storedName
        let capture = id == "official.screenshot", pin = id == "official.pin"

        let base = stack([label(t("基础设置", "Basic settings"), size: 18, weight: .semibold), label(id == "official.recorder" ? t("管理录音机的启用状态与使用偏好。", "Manage Voice Recorder and its preferences.") : t("管理\(name)的启用状态与使用偏好。", "Manage \(name) and its preferences."), size: 12, secondary: true)], spacing: 8)
        let statePanel = Surface(Style.canvas, border: Style.line, radius: 8)
        let enabledSwitch = toggle(state.enabled) { [weak self] enabled in
            self?.host.runtime.setEnabled(id, enabled) { _ in self?.host.refresh() }
        }
        enabledSwitch.setAccessibilityLabel(t("启用轻应用", "Enable light app"))
        let stateControl = stack([pluginStatusBadge(id), enabledSwitch], vertical: false, spacing: 12)
        let statusRow = row(t("启用轻应用", "Enable light app"), t("停用后释放快捷键与监听，保留已保存的设置。", "Disabling releases shortcuts and listeners and keeps saved settings."), stateControl)
        statusRow.translatesAutoresizingMaskIntoConstraints = false; statePanel.addSubview(statusRow)
        NSLayoutConstraint.activate([statusRow.leadingAnchor.constraint(equalTo: statePanel.leadingAnchor, constant: 16), statusRow.trailingAnchor.constraint(equalTo: statePanel.trailingAnchor, constant: -16), statusRow.topAnchor.constraint(equalTo: statePanel.topAnchor, constant: 5), statusRow.bottomAnchor.constraint(equalTo: statePanel.bottomAnchor, constant: -5)])
        base.setCustomSpacing(26, after: base.arrangedSubviews.last!)
        add(statePanel, to: base); statePanel.isHidden = !matches("基础设置 启用轻应用 停用后释放快捷键与监听，保留已保存的设置。")
        if let failure = host.runtime.failures[id] { add(notice(failure), to: base) }
        if let failure = host.runtime.automaticUpdateFailures[id] {
            add(notice(t("自动升级未完成，已保留原版本：", "Automatic update did not finish; the previous version was kept: ") + failure), to: base)
        }
        for (key, failure) in host.shortcutFailures where key == id || key.hasPrefix(id + ":") { add(notice(failure), to: base) }
        if capture {
            screenshotSettings(to: base)
        } else if pin {
            base.setCustomSpacing(24, after: statePanel)
            if query.isEmpty { base.addArrangedSubview(label("把图片放在桌面上，在其他应用前保持参考。", size: 12, secondary: true)) }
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
        if let update = host.runtime.bundledUpdate(id) {
            pluginRows(t("轻应用更新", "App update"), [(t("可用版本", "Available version"), update.version ?? "", ActionButton(t("更新轻应用", "Update app"), primary: true) { [weak self] in
                self?.host.runtime.updateBundled(id) { result in
                    switch result { case .success: self?.render(); case .failure(let error): showError(error.localizedDescription) }
                }
            })], to: base)
        }
        if host.runtime.manifests[id]?.runtime == "web", host.runtime.manifests[id]?.preparesClose != false, host.runtime.manifests[id]?.web?.window?.readOnly != true, id != "official.json" {
            let reminder = toggle(readToolSettings(id)["confirmBeforeClosing"] == "true") { [weak self] in
                self?.saveToolSetting(id, key: "confirmBeforeClosing", value: String($0))
            }
            reminder.setAccessibilityLabel(t("关闭前提醒", "Confirm before closing"))
            pluginRows(t("关闭提醒", "Close confirmation"), [(t("关闭前提醒", "Confirm before closing"), t("有输入内容时，关闭前弹窗确认。关闭提醒后将直接退出，当前输入不会保留。", "Confirm before closing when there is input. With this off, closing discards the current input immediately."), reminder)], to: base)
        }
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
            let header = stack([label(shortcutTitle, size: 18, weight: .semibold), NSView(), ActionButton(t("添加应用", "Add app"), symbol: "plus", primary: true) { [weak self] in self?.addSwitchApp() }], vertical: false, spacing: 10)
            group.insertArrangedSubview(header, at: 0); header.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
            if shortcuts.isEmpty { add(label(t("添加应用后，为每个应用设置独立快捷键。", "Add an app to assign its shortcut."), secondary: true), to: group) }
        }
        categoryNavigation()
    }
    func generalGroupIcon(_ title: String) -> (String, NSColor)? {
        guard page == "general", Style.skin == "clear-sky" else { return nil }
        switch title {
        case t("启动与后台", "Startup & background"): return ("settings", Style.blue)
        case t("通用快捷键", "General shortcuts"): return ("keyboard", Style.violet)
        case t("桌面浮窗", "Desktop launcher"): return ("monitor", Style.adaptive(0x3B7BF8, 0x93B6FF, clearSky: 0x279D98))
        case t("外观与语言", "Appearance & language"): return ("colorpicker", Style.amber)
        default: return nil
        }
    }
    func settingsGroupIcon(_ title: String) -> (String, NSColor)? {
        let glyph: String, sky: UInt32, lavender: UInt32
        switch title {
        case t("启动与后台", "Startup & background"): (glyph, sky, lavender) = ("startup", 0x3B7BF8, 0x6828FF)
        case t("通用快捷键", "General shortcuts"), t("应用快捷键", "App shortcuts"): (glyph, sky, lavender) = ("keyboard", 0x8065C7, 0x8A3EFF)
        case t("桌面浮窗", "Desktop launcher"): (glyph, sky, lavender) = ("launcher", 0x279D98, 0x00868D)
        case t("外观与语言", "Appearance & language"): (glyph, sky, lavender) = ("palette", 0xB0792C, 0xB15A20)
        case t("基础设置", "Basic settings"): (glyph, sky, lavender) = ("basic", 0x3B7BF8, 0x6828FF)
        case t("应用提醒", "App reminders"): (glyph, sky, lavender) = ("reminders", 0xB0792C, 0xB15A20)
        case t("系统权限", "System permissions"): (glyph, sky, lavender) = ("permissions", 0x279D98, 0x00868D)
        case t("外观界面", "Appearance"): (glyph, sky, lavender) = ("appearance", 0x8065C7, 0x8A3EFF)
        case t("应用数据", "App data"): (glyph, sky, lavender) = ("data", 0x279D98, 0x00868D)
        default: return nil
        }
        return ("settings-groups/" + glyph, Style.adaptive(0x3B7BF8, 0xA9B5C6, clearSky: sky, warm: 0x927658, rose: 0xA8103D, lavender: lavender, minimal: (0x343434, 0xB4B4B4)))
    }
    func categoryNavigation() {
        guard let links = categoryList, let scroll = settingsScroll else { return }
        let previousSection = selectedSection
        let ordered = settingsBody?.arrangedSubviews.compactMap { view in categories.first(where: { $0.value === view })?.key } ?? []
        for key in ordered {
            let button = ActionButton(key) { [weak self] in self?.selectCategory(key) }; button.tone = .category; button.alignment = .left
            if let (glyph, color) = settingsGroupIcon(key) { button.glyph = glyph; button.glyphTint = color }
            button.font = .systemFont(ofSize: 13); button.heightAnchor.constraint(equalToConstant: 44).isActive = true
            add(button, to: links); categoryButtons[key] = button
        }
        if categories.isEmpty { settingsBody?.addArrangedSubview(label("没有匹配的设置。清除搜索可显示全部内容。", secondary: true)) }
        scroll.contentView.postsBoundsChangedNotifications = true
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in self?.updateCategorySelection() }
        contentView?.layoutSubtreeIfNeeded(); updateCategorySelection()
        if let previousSection { selectCategory(previousSection) }
    }
    func selectCategory(_ key: String) {
        guard let view = categories[key], let document = settingsScroll?.documentView else { return }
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
        for (key, button) in categoryButtons { button.state = .off; button.selected = key == active }
        selectedSection = active
    }
    func containsMatch(_ view: NSView) -> Bool { (view as? NSTextField).map { matches($0.stringValue) } == true || view.subviews.contains(where: containsMatch) }
    func pluginStatusBadge(_ id: String) -> NSView {
        let enabled = host.runtime.states[id]?.enabled == true
        return badge(enabled ? t("已启用", "Enabled") : t("已停用", "Disabled"), neutral: !enabled)
    }
    func badge(_ text: String, neutral: Bool = false) -> NSView {
        let view = Surface(neutral ? Style.canvas : Style.soft, radius: 4)
        let text = label(text, size: 11, weight: .medium); text.textColor = neutral ? Style.secondary : Style.link
        text.setContentCompressionResistancePriority(.required, for: .horizontal); fill(text, in: view, inset: 6); return view
    }
    func notice(_ text: String) -> NSView {
        let view = Surface(Style.soft, border: Style.adaptive(0xD7E5FF, 0x344B73), radius: 8)
        fill(stack([IconView("info", size: 16, color: Style.link), label(text, size: 12, secondary: true)], vertical: false, spacing: 10), in: view, inset: 16); return view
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
        content.addArrangedSubview(label(Self.productName, size: 30, weight: .semibold))
        let tagline = label(t("把常用工具，放进一个轻巧的盒子里。", "Your everyday tools in one lightweight box."), size: 13, secondary: true)
        tagline.alignment = .center
        content.addArrangedSubview(tagline); content.setCustomSpacing(12, after: tagline)
        let check = ActionButton(t("检查更新", "Check for updates")) { [weak self] in self?.host.updater.check(manual: true) }
        check.font = .systemFont(ofSize: 12, weight: .medium)
        check.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let website = ActionButton(t("访问官网", "Visit website")) { [weak self] in self?.host.openWebsite() }
        website.font = check.font; website.heightAnchor.constraint(equalToConstant: 32).isActive = true
        updateCheckButton = check; refreshUpdate()
        let updates = stack([website, check], vertical: false, spacing: 10)
        content.addArrangedSubview(updates)
        let wechat = label(t("微信: zhidapro", "WeChat: zhidapro"), size: 13, secondary: true)
        wechat.isSelectable = true
        let email = label(t("邮箱: 380558146@qq.com", "Email: 380558146@qq.com"), size: 13, secondary: true)
        email.isSelectable = true
        let officialAccount = label(t("公众号：AI造物说", "WeChat Official Account: AI造物说"), size: 13, secondary: true)
        officialAccount.isSelectable = true
        let contacts = stack([wechat, email, officialAccount], vertical: false, spacing: 20)
        content.addArrangedSubview(contacts); content.setCustomSpacing(16, after: contacts)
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
    func fact(_ icon: String, _ text: String) -> NSView { stack([IconView(icon, size: 18, color: Style.blue), label(text, size: 12, secondary: true)], vertical: false, spacing: 8) }
    func feedback(_ body: NSStackView) {
        back(body); title(body, t("我要反馈", "Feedback"), t("你的每一条反馈，都帮助 ZBox 更顺手。", "Your feedback helps make ZBox better."))
        let card = Surface(Style.canvas, border: Style.line, radius: 16)
        let form = stack([], spacing: 14)
        add(stack([label(t("一起让 ZBox 更好用", "Help shape ZBox"), size: 18, weight: .semibold), NSView(), badge(t("意见与建议", "Ideas & feedback"), neutral: true)], vertical: false), to: form)
        add(label(t("描述遇到的问题，或分享你希望拥有的新功能。", "Describe an issue or share a feature you would love."), size: 13, secondary: true), to: form)
        form.addArrangedSubview(label(t("反馈类型", "Feedback type"), size: 13))
        let type = NSPopUpButton(); type.controlSize = .large; type.addItems(withTitles: [t("问题反馈", "Bug report"), t("功能建议", "Feature request"), t("使用体验", "Experience")]); form.addArrangedSubview(type)
        form.addArrangedSubview(label(t("问题描述 · 必填", "Description · required"), size: 13))
        let editor = NSTextView(); editor.font = NSFont(name: "PingFangSC-Regular", size: 13); editor.textColor = Style.ink
        editor.isHorizontallyResizable = false; editor.isVerticallyResizable = true; editor.autoresizingMask = .width
        editor.backgroundColor = Style.surface; editor.textContainerInset = NSSize(width: 12, height: 12); editor.isRichText = false
        let editorScroll = NSScrollView(); editorScroll.documentView = editor; editorScroll.hasVerticalScroller = true; editorScroll.borderType = .noBorder
        let editorBox = Surface(Style.surface, border: Style.line, radius: 7); fill(editorScroll, in: editorBox, inset: 1)
        editorBox.heightAnchor.constraint(equalToConstant: 180).isActive = true; add(editorBox, to: form)
        form.addArrangedSubview(label(t("联系方式 · 选填", "Contact · optional"), size: 13))
        let contact = NSTextField(); contact.placeholderString = t("邮箱，方便我们与你联系", "Your email address"); contact.font = .systemFont(ofSize: 13)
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
        add(stack([label(t("反馈渠道尚未接入，草稿仅保存到本机。", "Feedback service is not connected. Drafts are saved locally."), size: 12, secondary: true), NSView(), save], vertical: false), to: form)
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
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        (hoverState.hovered ? (lightApp ? Style.soft : Style.canvas) : Style.surface).setFill(); path.fill()
        (hoverState.hovered && !lightApp ? Style.adaptive(0xA8C4FF, 0x5073AB) : Style.line).setStroke(); path.stroke()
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
        widthAnchor.constraint(equalToConstant: 40).isActive = true; heightAnchor.constraint(equalToConstant: 23).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var intrinsicContentSize: NSSize { NSSize(width: 40, height: 23) }
    override func draw(_ dirtyRect: NSRect) {
        (state == .on ? Style.accent : Style.adaptive(0xC5CDD7, 0x516071, warm: 0xC7C2B9, minimal: (0xB0B0B0, 0x626262))).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 11.5, yRadius: 11.5).fill()
        (state == .on ? Style.primaryInk : NSColor.white).setFill(); NSBezierPath(ovalIn: CGRect(x: state == .on ? 20 : 3, y: 3, width: 17, height: 17)).fill()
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
        target = self; self.action = #selector(changed); isBordered = false; font = .systemFont(ofSize: 13)
        widthAnchor.constraint(equalToConstant: 145).isActive = true; heightAnchor.constraint(equalToConstant: 36).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        Style.surface.setFill(); path.fill(); Style.line.setStroke(); path.stroke()
        (titleOfSelectedItem ?? "").draw(at: CGPoint(x: 12, y: (bounds.height - 17) / 2), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Style.ink])
        Assets.draw("down", in: CGRect(x: bounds.width - 24, y: (bounds.height - 14) / 2, width: 14, height: 14))
    }
    @objc func changed() { callback(choices[indexOfSelectedItem].1) }
}
