import AppKit
import ToolboxCore
import ToolboxUI

/// Image-only reference window; intentionally starts at the captured region.
final class CapturePinWindow: NSPanel, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let picture: CapturePinImageView
    private let originalSize: CGSize
    private var zoomFactor: CGFloat = 1
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(image: CGImage, rect: CGRect, english: Bool) {
        picture = CapturePinImageView(image: image, english: english)
        originalSize = rect.size
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = english ? "Capture and pin" : "截屏贴图"
        level = .floating; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false; isReleasedWhenClosed = false; hasShadow = true
        backgroundColor = .clear; isOpaque = false; delegate = self
        contentView = picture
        picture.zoom = { [weak self] factor in self?.zoom(by: factor) }
        picture.toolTip = english ? "Drag to move · Scroll to zoom · Esc to close" : "拖动移动 · 滚轮缩放 · Esc 关闭"
        picture.wantsLayer = true; picture.layer?.borderWidth = 1
        picture.layer?.borderColor = NSColor.separatorColor.cgColor
        picture.layer?.cornerRadius = 4; picture.layer?.masksToBounds = true
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close() } else { super.keyDown(with: event) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" { close(); return true }
        return super.performKeyEquivalent(with: event)
    }
    override func performClose(_ sender: Any?) { close() }
    override func cancelOperation(_ sender: Any?) { close() }
    private func zoom(by factor: CGFloat) {
        let screen = screen ?? NSScreen.main!
        let maximum = min(4, screen.visibleFrame.width / originalSize.width, screen.visibleFrame.height / originalSize.height)
        zoomFactor = min(maximum, max(0.1, zoomFactor * factor))
        let size = CGSize(width: originalSize.width * zoomFactor, height: originalSize.height * zoomFactor)
        let origin = CGPoint(x: max(screen.visibleFrame.minX, min(frame.midX - size.width / 2, screen.visibleFrame.maxX - size.width)),
                             y: max(screen.visibleFrame.minY, min(frame.midY - size.height / 2, screen.visibleFrame.maxY - size.height)))
        setFrame(CGRect(origin: origin, size: size), display: true)
    }
    func windowWillClose(_ notification: Notification) { onClose?() }
}

private final class CapturePinImageView: NSView {
    let image: CGImage
    let english: Bool
    var zoom: ((CGFloat) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    init(image: CGImage, english: Bool) { self.image = image; self.english = english; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) { NSImage(cgImage: image, size: bounds.size).draw(in: bounds) }
    override func mouseDown(with event: NSEvent) { window?.makeKey(); window?.makeFirstResponder(self); window?.performDrag(with: event) }
    override func scrollWheel(with event: NSEvent) {
        guard event.scrollingDeltaY != 0 else { return }
        zoom?(event.scrollingDeltaY > 0 ? 1.05 : 0.95)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { window?.close() } else { super.keyDown(with: event) }
    }
    override func cancelOperation(_ sender: Any?) { window?.close() }
    override func rightMouseDown(with event: NSEvent) {
        window?.makeKey()
        let menu = NSMenu()
        let copy = NSMenuItem(title: english ? "Copy image" : "复制图片", action: #selector(copyImage), keyEquivalent: "")
        copy.target = self; menu.addItem(copy)
        let close = NSMenuItem(title: english ? "Close pin" : "关闭贴图", action: #selector(closePin), keyEquivalent: "")
        close.target = self; menu.addItem(close)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func copyImage() {
        guard let data = pngData(image) else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setData(data, forType: .png)
    }
    @objc private func closePin() { window?.close() }
}
