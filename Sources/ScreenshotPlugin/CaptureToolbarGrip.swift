import AppKit
import ToolboxUI

final class CaptureToolbarGrip: NSView {
    var onBegin: (() -> Void)?
    var onDrag: ((CGPoint) -> Void)?
    var onEnd: (() -> Void)?
    private var anchor: CGPoint?
    override var intrinsicContentSize: NSSize { NSSize(width: 20, height: 32) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: anchor == nil ? .openHand : .closedHand) }
    override func draw(_ dirtyRect: NSRect) {
        Style.secondary.setFill()
        for x in [7.0, 13.0] { for y in [10.0, 16.0, 22.0] {
            NSBezierPath(ovalIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)).fill()
        } }
    }
    override func mouseDown(with event: NSEvent) {
        anchor = event.locationInWindow; onBegin?(); NSCursor.closedHand.set()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        onDrag?(CGPoint(x: event.locationInWindow.x - anchor.x, y: event.locationInWindow.y - anchor.y))
        NSCursor.closedHand.set()
    }
    override func mouseUp(with event: NSEvent) { anchor = nil; onEnd?(); NSCursor.openHand.set() }
    func cancel() { anchor = nil; NSCursor.openHand.set() }
}

final class CaptureHintClose: NSButton {
    var closeHint: (() -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame); isBordered = false; title = ""; target = self; action = #selector(close)
        setButtonType(.momentaryPushIn)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func close() { closeHint?() }
    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted { NSColor.white.withAlphaComponent(0.15).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill() }
        Assets.draw("close", in: CGRect(x: bounds.midX - 7, y: bounds.midY - 7, width: 14, height: 14), color: .white)
    }
}
