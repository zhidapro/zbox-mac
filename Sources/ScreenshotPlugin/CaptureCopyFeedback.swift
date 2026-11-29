import AppKit
import ToolboxUI

/// A brief success notice that never takes focus from the screenshot editor.
final class CaptureCopyFeedback {
    private var panel: NSPanel?
    private var timer: Timer?
    var isVisible: Bool { panel?.isVisible == true }

    func show(_ value: String, english: Bool, relativeTo window: NSWindow, centeredIn rect: CGRect) {
        hide()
        let panel = NSPanel(contentRect: .zero,
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.identifier = .init("capture-color-feedback")
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: window.level.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false; panel.backgroundColor = .clear
        let surface = Surface(Style.surface, border: Style.line, radius: 8)
        panel.contentView = surface
        let title = label(english ? "Color copied" : "颜色已复制", size: 13, weight: .medium)
        let body = label(value, size: 13, secondary: true)
        for text in [title, body] { text.maximumNumberOfLines = 1; text.cell?.wraps = false }
        let content = stack([title, body], vertical: false, spacing: 8)
        content.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        fill(content, in: surface)
        panel.setContentSize(content.fittingSize)
        let screenRect = window.convertToScreen(rect)
        panel.setFrameOrigin(CGPoint(x: screenRect.midX - panel.frame.width / 2,
                                     y: screenRect.midY - panel.frame.height / 2))
        self.panel = panel; panel.orderFrontRegardless()
        let timer = Timer(timeInterval: 2, repeats: false) { [weak self] _ in self?.hide() }
        self.timer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    func hide() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel?.close(); panel = nil
    }
    deinit { timer?.invalidate(); panel?.close() }
}
