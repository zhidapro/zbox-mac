import AppKit
import ToolboxUI

/// System tooltips can appear behind the screen-saver-level capture windows.
final class CaptureTooltips {
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var timer: Timer?
    private weak var hovered: NSView?
    private var panel: NSPanel?

    func start() {
        stop()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }
    private func handle(_ event: NSEvent) {
        guard event.type == .mouseMoved, let window = event.window, window.level.rawValue >= NSWindow.Level.screenSaver.rawValue,
              let content = window.contentView else { hide(); return }
        var view = content.hitTest(content.convert(event.locationInWindow, from: nil))
        while let candidate = view, (candidate.toolTip ?? "").isEmpty { view = candidate.superview }
        guard let view, let text = view.toolTip, !text.isEmpty else { hide(); return }
        guard hovered !== view else { return }
        hide(); hovered = view
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self, weak view] _ in
            MainActor.assumeIsolated {
                guard let self, let view, self.hovered === view, view.window?.isVisible == true else { return }
                self.show(text, below: view)
            }
        }
    }
    private func show(_ text: String, below view: NSView) {
        guard let window = view.window, let screen = window.screen else { return }
        let caption = label(text, .caption)
        caption.textColor = Style.ink
        let size = (text as NSString).boundingRect(with: CGSize(width: 300, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: caption.font!]).size
        let width = ceil(size.width) + 20, height = ceil(size.height) + 16
        let source = window.convertToScreen(view.convert(view.bounds, to: nil))
        let bounds = screen.visibleFrame
        let x = min(max(bounds.minX + 8, source.midX - width / 2), bounds.maxX - width - 8)
        let y = source.minY - height - 6 >= bounds.minY ? source.minY - height - 6 : source.maxY + 6
        let panel = NSPanel(contentRect: CGRect(x: x, y: min(y, bounds.maxY - height), width: width, height: height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.identifier = .init("capture-tooltip")
        panel.level = NSWindow.Level(rawValue: window.level.rawValue + 1)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = Surface(Style.surface, border: Style.line, radius: 5)
        panel.contentView = surface; fill(caption, in: surface, inset: 8)
        self.panel = panel; panel.orderFrontRegardless()
    }
    private func hide() {
        timer?.invalidate(); timer = nil; hovered = nil
        panel?.orderOut(nil); panel?.close(); panel = nil
    }
    func stop() {
        hide()
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
    }
    deinit {
        timer?.invalidate()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
    }
}
