import AppKit
import QuartzCore
import ToolboxCore
import ToolboxUI

final class PinImageView: NSView {
    let image: CGImage
    var zoom: ((CGFloat) -> Void)?
    init(_ image: CGImage) { self.image = image; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        let scale = min(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        NSImage(cgImage: image, size: size).draw(in: CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
    }
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { window?.makeKey(); window?.makeFirstResponder(self); window?.performDrag(with: event) }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { window?.close() } else { super.keyDown(with: event) } }
    override func scrollWheel(with event: NSEvent) { zoom?(event.scrollingDeltaY > 0 ? 1.05 : 0.95) }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu(); let close = NSMenuItem(title: "关闭贴图", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "")
        close.target = window; menu.addItem(close); NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

final class PinWindow: NSPanel, NSWindowDelegate {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    override func performClose(_ sender: Any?) { close() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" { close(); return true }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { close() } else { super.keyDown(with: event) } }
    var onClose: (() -> Void)?
    var onFocus: (() -> Void)?, openSettings: (() -> Void)?
    private var settingsButton: ActionButton!
    let image: CGImage
    private let picture: PinImageView
    let placementSlot: Int
    private let zoomLabel = label("100%", size: 11, secondary: true)
    private let opacityLabel = label("100%", size: 11, secondary: true)
    private var opacitySlider: NSSlider!
    private var zoomSlider: NSSlider!
    private let controls = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 480, height: 54), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private static let controlsGap: CGFloat = 8
    private var updatingPlacement = false
    private var zoomFactor: CGFloat = 1
    private let pointSize: CGSize
    init(image: CGImage, offset: Int, english: Bool = false) {
        self.image = image; picture = PinImageView(image); placementSlot = offset
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main!
        let scale = screen.backingScaleFactor
        pointSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        super.init(contentRect: CGRect(x: 0, y: 0, width: 450, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "贴图展示 \(offset + 1)"
        level = .floating; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false; isReleasedWhenClosed = false; hasShadow = true
        isMovableByWindowBackground = true; backgroundColor = .clear; isOpaque = false; delegate = self
        let opacity = NSSlider(value: 1, minValue: 0.15, maxValue: 1, target: self, action: #selector(changeOpacity(_:)))
        opacitySlider = opacity
        zoomLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        opacityLabel.widthAnchor.constraint(equalToConstant: 38).isActive = true
        opacity.widthAnchor.constraint(equalToConstant: 86).isActive = true
        opacity.controlSize = .small
        zoomSlider = NSSlider(value: 100, minValue: 10, maxValue: 400, target: self, action: #selector(changeZoom(_:)))
        zoomSlider.isContinuous = true; zoomSlider.controlSize = .small
        zoomSlider.identifier = .init("pin.zoom"); zoomSlider.setAccessibilityLabel(english ? "Zoom" : "缩放")
        zoomSlider.toolTip = english ? "Zoom image (10–400%)" : "缩放贴图（10–400%）"
        zoomSlider.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let divider = Surface(Style.line); divider.widthAnchor.constraint(equalToConstant: 1).isActive = true; divider.heightAnchor.constraint(equalToConstant: 22).isActive = true
        settingsButton = LightAppWindowChrome.settingsButton(english: english) { [weak self] in self?.openSettings?() }
        let bar = stack([
            IconView("pin", size: 18), label("置顶", size: 11, weight: .medium), zoomSlider, zoomLabel, divider,
            label("透明度", size: 11, secondary: true), opacity, opacityLabel, NSView(), settingsButton
        ], vertical: false, spacing: 9)
        bar.distribution = .fill
        controls.backgroundColor = .clear; controls.isOpaque = false; controls.hasShadow = true
        controls.hidesOnDeactivate = false; controls.isReleasedWhenClosed = false; controls.level = .floating
        controls.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let toolbar = Surface(Style.surface, border: Style.line, radius: 9); controls.contentView = toolbar; fill(bar, in: toolbar, inset: 9)
        controls.setContentSize(NSSize(width: max(480, bar.fittingSize.width + 18), height: 54))
        let root = Surface(Style.surface, border: Style.blue, radius: 7); contentView = root
        root.wantsLayer = true; root.layer?.cornerRadius = 7; root.layer?.masksToBounds = true
        fill(picture, in: root, inset: 2)
        picture.zoom = { [weak self] in self?.zoom(by: $0) }
        zoomFactor = min(1, (screen.visibleFrame.width * 0.65) / pointSize.width, (screen.visibleFrame.height * 0.65) / pointSize.height)
        resize()
        setFrameTopLeftPoint(CGPoint(x: screen.visibleFrame.midX - frame.width / 2 + CGFloat(offset * 28), y: screen.visibleFrame.midY + frame.height / 2 - CGFloat(offset * 28)))
        minSize = CGSize(width: 304, height: 96)
        if WindowPlacement.remember(self, key: "pin-\(offset)") {
            zoomFactor = max(0.1, min(4, (frame.height - 4) / pointSize.height))
            updateZoomControls()
        }
        positionControls(); addChildWindow(controls, ordered: .above)
    }
    func zoom(by multiplier: CGFloat) { zoomFactor = min(4, max(0.1, zoomFactor * multiplier)); resize() }
    private func resize() {
        let toolbarFrame = controls.parent == nil ? nil : controls.frame
        let top = toolbarFrame.map { $0.minY - Self.controlsGap } ?? frame.maxY
        // Round both edges around the same center. Independent origin and width rounding
        // by AppKit would carry a horizontal error into the next zoom.
        let halfWidth = (max(300, pointSize.width * zoomFactor) + 4) / 2
        let left = floor(frame.midX - halfWidth)
        let right = ceil(frame.midX + halfWidth)
        let height = ceil(max(50, pointSize.height * zoomFactor) + 4)
        updatingPlacement = true
        setFrame(CGRect(x: left, y: top - height, width: right - left, height: height), display: true)
        updatingPlacement = false
        if let toolbarFrame { positionControls(keeping: toolbarFrame) }
        updateZoomControls(); picture.needsDisplay = true
    }
    private func updateZoomControls() {
        zoomSlider.doubleValue = Double(zoomFactor * 100)
        zoomLabel.stringValue = "\(Int((zoomFactor * 100).rounded()))%"
    }
    @objc private func changeZoom(_ slider: NSSlider) {
        zoomFactor = CGFloat(slider.doubleValue.rounded()) / 100; resize()
    }
    private func positionControls(keeping previousFrame: CGRect? = nil) {
        guard !updatingPlacement, let screen = screen ?? NSScreen.main else { return }
        let work = screen.visibleFrame
        let gap = Self.controlsGap
        // AppKit rounds the resized image frame. Keep the sliders and buttons steady while zooming.
        if let previousFrame, work.contains(previousFrame), previousFrame.minY > frame.maxY {
            controls.setFrame(previousFrame, display: true)
            return
        }

        let highestImageTop = work.maxY - controls.frame.height - gap
        if frame.maxY > highestImageTop {
            updatingPlacement = true
            setFrameOrigin(CGPoint(x: frame.minX, y: frame.minY - ceil(frame.maxY - highestImageTop)))
            updatingPlacement = false
        }
        let x = max(work.minX, min(frame.midX - controls.frame.width / 2, work.maxX - controls.frame.width))
        controls.setFrameOrigin(CGPoint(x: x, y: frame.maxY + gap))
    }
    func setOpacity(_ value: Double) { alphaValue = min(1, max(0.15, value)); opacitySlider.doubleValue = alphaValue; opacityLabel.stringValue = "\(Int(alphaValue * 100))%" }
    func updateSettingsLabel(english: Bool) {
        LightAppWindowChrome.updateSettingsLabel(settingsButton, english: english)
        zoomSlider.setAccessibilityLabel(english ? "Zoom" : "缩放")
        zoomSlider.toolTip = english ? "Zoom image (10–400%)" : "缩放贴图（10–400%）"
    }
    func setFloating(_ floating: Bool) { level = floating ? .floating : .normal; controls.level = level }
    func windowDidBecomeKey(_ notification: Notification) { onFocus?() }
    func windowDidMove(_ notification: Notification) { if controls.parent != nil { positionControls() } }
    func windowDidResize(_ notification: Notification) { if controls.parent != nil { positionControls() } }
    func windowDidChangeScreen(_ notification: Notification) { if controls.parent != nil { positionControls() } }
    @objc private func changeOpacity(_ slider: NSSlider) { setOpacity(slider.doubleValue) }
    func windowWillClose(_ notification: Notification) { removeChildWindow(controls); controls.close(); onClose?() }
}

@main
final class PinApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let connection = PluginConnection()
    var windows: [PinWindow] = []
    var hidden = false
    var emptyWindow: NSWindow?
    var english = false
    static func main() {
        let app = NSApplication.shared; let delegate = PinApp(); app.delegate = delegate
        app.setActivationPolicy(.accessory); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        connection.receive = { [weak self] in self?.receive($0) }
        connection.inspect = { [weak self] in
            let windows = self?.windows ?? []
            return ["windows": String(windows.count), "visiblePins": String(windows.filter(\.isVisible).count),
                    "emptyVisible": String(self?.emptyWindow?.isVisible == true), "emptyWindowNumber": String(self?.emptyWindow?.windowNumber ?? 0),
                    "visibleToolbars": String(windows.flatMap { $0.childWindows ?? [] }.filter(\.isVisible).count)]
        }
        connection.start()
    }
    func receive(_ request: Message) {
        switch request.action {
        case "context":
            english = request.values["language"] == "en"; applyContext(request.values)
            windows.forEach { $0.updateSettingsLabel(english: english) }
            emptyWindow?.title = english ? "Image Pin" : "贴图展示"
            (emptyWindow?.contentView as? LightAppWindowChrome)?.update(english: english)
        case "open": showEmpty(request)
        case "pin.open":
            guard let path = request.values["path"], let image = imageFromFile(URL(fileURLWithPath: path)) else {
                connection.reply(request, "error", ["code": "invalid_image"]); return
            }
            show(image, request: request)
        case "pin.file":
            chooseFile(request)
        case "pin.clipboard":
            guard let image = NSImage(pasteboard: .general), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                showEmpty(request); return
            }
            show(cg, request: request)
        case "pin.toggle":
            hidden.toggle(); windows.forEach { hidden ? $0.orderOut(nil) : $0.orderFrontRegardless() }
            connection.reply(request, "ok", ["hidden": String(hidden)])
        case "pin.transform":
            if let first = windows.first {
                first.zoom(by: CGFloat(Double(request.values["zoom"] ?? "1") ?? 1))
                first.setOpacity(Double(request.values["opacity"] ?? "1") ?? 1)
                if request.values["move"] == "true" { first.setFrameOrigin(first.frame.origin.applying(CGAffineTransform(translationX: 20, y: 15))) }
            }
            connection.reply(request)
        case "stop":
            emptyWindow?.delegate = nil; emptyWindow?.close(); emptyWindow = nil
            windows.forEach { $0.onClose = nil; $0.close() }; windows.removeAll()
            connection.reply(request); NSApp.terminate(nil)
        default: connection.reply(request, "error", ["code": "unknown_action"])
        }
    }
    private func chooseFile(_ request: Message) {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                if let image = imageFromFile(url) { show(image, request: request) }
                else { showError("无法读取所选图片，请选择其他图片。") }
            }
        } else { connection.reply(request, "cancelled") }
        if windows.isEmpty && emptyWindow == nil { NSApp.terminate(nil) }
    }
    private func showEmpty(_ request: Message) {
        if emptyWindow == nil {
            let window = LightAppWindow(contentRect: CGRect(x: 0, y: 0, width: 470, height: 180), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = english ? "Image Pin" : "贴图展示"; window.isReleasedWhenClosed = false; window.delegate = self
            let root = Surface(Style.canvas)
            let message = label("剪贴板中没有图片，可选择本地图片作为贴图。", secondary: true)
            message.preferredMaxLayoutWidth = 422
            message.setContentCompressionResistancePriority(.required, for: .vertical)
            let choose = ActionButton("选择本地图片", symbol: "folder", primary: true) { [weak self] in self?.chooseFile(Message("pin.file")) }
            let close = ActionButton("关闭") { [weak window] in window?.performClose(nil) }
            let actions = stack([choose, close], vertical: false, spacing: 12)
            for button in [choose, close] {
                button.widthAnchor.constraint(equalToConstant: 132).isActive = true
                button.heightAnchor.constraint(equalToConstant: 36).isActive = true
            }
            let content = stack([label("暂无贴图", size: 21, weight: .semibold), message, actions])
            fill(content, in: root, inset: 24)
            window.contentView = root
            message.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            window.setContentSize(CGSize(width: 470, height: content.fittingSize.height + 48))
            LightAppWindowChrome.install(in: window, content: root, english: english, settings: { [weak self] in self?.showSettings() })
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
            window.setFrameOrigin(CGPoint(x: screen.visibleFrame.midX - window.frame.width / 2, y: screen.visibleFrame.midY - window.frame.height / 2))
            WindowPlacement.remember(window, key: "empty")
            emptyWindow = window
        }
        emptyWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        connection.reply(request, "pin.empty")
    }
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === emptyWindow else { return }
        emptyWindow = nil
        if windows.isEmpty { NSApp.terminate(nil) }
    }
    private func show(_ image: CGImage, request: Message) {
        emptyWindow?.delegate = nil; emptyWindow?.close(); emptyWindow = nil
        let slot = (0...windows.count).first { candidate in !windows.contains { $0.placementSlot == candidate } }!
        let window = PinWindow(image: image, offset: slot, english: english)
        window.openSettings = { [weak self] in self?.showSettings() }
        window.onFocus = { [weak self] in self?.windows.forEach { $0.setFloating(true) } }
        window.onClose = { [weak self, weak window] in
            guard let self else { return }
            windows.removeAll { $0 === window }
            connection.channel.send(Message("pin.count", ["windows": String(windows.count)]))
            if windows.isEmpty && emptyWindow == nil { NSApp.terminate(nil) }
        }
        windows.append(window); hidden = false; window.orderFrontRegardless(); window.displayIfNeeded(); CATransaction.flush()
        connection.reply(request, "pin.shown", ["windows": String(windows.count), "width": String(image.width), "height": String(image.height), "windowNumber": String(window.windowNumber)])
    }
    private func showSettings() {
        windows.forEach { $0.setFloating(false) }
        connection.channel.send(Message("settings.open"))
    }
}
