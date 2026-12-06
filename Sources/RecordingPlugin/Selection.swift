import AppKit
import ToolboxCore
import ToolboxUI

final class RecordingPanel: NSPanel {
    override init(contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        hidesOnDeactivate = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    var escape: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { escape?() }
}

final class RecordingSelection: NSView {
    let screen: NSScreen
    let english: Bool
    var recording = false
    var selected: (CGRect) -> Void = { _ in }
    var start: () -> Void = {}
    var cancel: () -> Void = {}
    var rect = CGRect.zero
    private let windowFrames: [CGRect]
    private var hoverRect: CGRect = .zero {
        didSet { if oldValue != hoverRect { needsDisplay = true } }
    }
    private var clickCandidate: CGRect?
    var anchor = CGPoint.zero
    var original = CGRect.zero
    var mode = "new"
    private struct Handle {
        // -1 and 1 are the two edges on each axis; 0 is the midpoint.
        let x, y: Int
        let position: NSCursor.FrameResizePosition

        func center(in rect: CGRect) -> CGPoint {
            CGPoint(x: rect.midX + CGFloat(x) * rect.width / 2,
                    y: rect.midY + CGFloat(y) * rect.height / 2)
        }
        var cursor: NSCursor { .frameResize(position: position, directions: [.inward, .outward]) }
    }
    private static let handles: [Handle] = [
        Handle(x: -1, y: -1, position: .bottomLeft), Handle(x: 0, y: -1, position: .bottom), Handle(x: 1, y: -1, position: .bottomRight),
        Handle(x: -1, y: 0, position: .left), Handle(x: 1, y: 0, position: .right),
        Handle(x: -1, y: 1, position: .topLeft), Handle(x: 0, y: 1, position: .top), Handle(x: 1, y: 1, position: .topRight)
    ]
    private var pressedHandle: Handle?
    private var dragCursor: NSCursor?
    var countdown: Int? { didSet { needsDisplay = true } }
    var locked = false { didSet { if locked { hoverRect = .zero; NSCursor.arrow.set() } } }
    let toolbar = Surface(Style.surface, border: Style.line, radius: 12)
    let dimensions = label("", size: 12, secondary: true)
    // WindowServer returns these front to back. Read once before showing our panels.
    static func visibleWindowFrames(mainHeight: CGFloat) -> [CGRect] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0,
                  window[kCGWindowOwnerPID as String] as? pid_t != getpid(),
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width > 30, frame.height > 30 else { return nil }
            return Geometry.appKitRect(frame, mainHeight: mainHeight)
        }
    }
    init(screen: NSScreen, english: Bool, windows: [CGRect]) {
        windowFrames = windows.compactMap { frame in
            let clipped = frame.intersection(screen.frame)
            guard clipped.width >= 16, clipped.height >= 16 else { return nil }
            return clipped.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        }
        self.screen = screen; self.english = english; super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate], owner: self, userInfo: nil))
        let begin = ActionButton(english ? "Start" : "开始", primary: true) { [weak self] in self?.start() }
        let dismiss = ActionButton(english ? "Cancel" : "取消") { [weak self] in self?.cancel() }
        let row = stack([dimensions, NSView(), dismiss, begin], vertical: false, spacing: 12)
        toolbar.addSubview(row); fill(row, in: toolbar, inset: 12)
        addSubview(toolbar); toolbar.isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private func handle(at point: CGPoint) -> Handle? {
        guard !rect.isEmpty else { return nil }
        var nearest: Handle?
        var hitDistance: CGFloat = 10
        for handle in Self.handles {
            let center = handle.center(in: rect)
            let distance = hypot(center.x - point.x, center.y - point.y)
            if distance < hitDistance { hitDistance = distance; nearest = handle }
        }
        return nearest
    }
    private func updateCursor(at point: CGPoint) {
        if locked { NSCursor.arrow.set(); return }
        if let dragCursor { dragCursor.set(); return }
        guard bounds.contains(point), toolbar.isHidden || !toolbar.frame.contains(point) else { NSCursor.arrow.set(); return }
        (handle(at: point)?.cursor ?? (rect.contains(point) ? .openHand : .crosshair)).set()
    }
    func updateHover(at point: CGPoint) {
        guard !locked, rect.isEmpty, bounds.contains(point) else { return }
        hoverRect = windowFrames.first { $0.contains(point) } ?? bounds
    }
    override func cursorUpdate(with event: NSEvent) { updateCursor(at: convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateHover(at: point)
        updateCursor(at: point)
    }
    override func mouseExited(with event: NSEvent) { hoverRect = .zero; (dragCursor ?? .arrow).set() }
    override func mouseDown(with event: NSEvent) {
        guard !locked else { return }
        anchor = convert(event.locationInWindow, from: nil); original = rect
        pressedHandle = handle(at: anchor)
        mode = pressedHandle != nil ? "resize" : rect.contains(anchor) ? "move" : "new"
        dragCursor = pressedHandle?.cursor ?? (mode == "move" ? .closedHand : .crosshair)
        dragCursor?.set()
        if mode == "new" {
            rect = .zero
            updateHover(at: anchor)
            clickCandidate = hoverRect
        }
        toolbar.isHidden = true; needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard !locked else { return }
        let raw = convert(event.locationInWindow, from: nil)
        let p = CGPoint(x: max(0, min(bounds.width, raw.x)), y: max(0, min(bounds.height, raw.y)))
        if mode == "move" {
            rect.origin = CGPoint(x: max(0, min(bounds.width - original.width, original.minX + p.x - anchor.x)), y: max(0, min(bounds.height - original.height, original.minY + p.y - anchor.y)))
        } else if let handle = pressedHandle {
            var x1 = original.minX, x2 = original.maxX, y1 = original.minY, y2 = original.maxY
            if handle.x == -1 { x1 = p.x }; if handle.x == 1 { x2 = p.x }
            if handle.y == -1 { y1 = p.y }; if handle.y == 1 { y2 = p.y }
            rect = CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1))
            let x = x1 > x2 ? -handle.x : handle.x
            let y = y1 > y2 ? -handle.y : handle.y
            dragCursor = Self.handles.first { $0.x == x && $0.y == y }?.cursor
            dragCursor?.set()
        } else {
            if clickCandidate != nil, hypot(p.x - anchor.x, p.y - anchor.y) < 3 { return }
            clickCandidate = nil
            hoverRect = .zero
            rect = CGRect(x: min(anchor.x, p.x), y: min(anchor.y, p.y), width: abs(p.x - anchor.x), height: abs(p.y - anchor.y))
        }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard !locked else { return }
        if let clickCandidate { rect = clickCandidate }
        clickCandidate = nil
        hoverRect = .zero
        rect = rect.integral.intersection(bounds)
        if rect.width < 16 || rect.height < 16 {
            rect = .zero; toolbar.isHidden = true
            updateHover(at: convert(event.locationInWindow, from: nil))
        }
        else { selected(rect); updateToolbar() }
        pressedHandle = nil
        dragCursor = nil
        updateCursor(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }
    func updateToolbar() {
        dimensions.stringValue = "\(Int(rect.width)) × \(Int(rect.height))"
        let width: CGFloat = 340, height: CGFloat = 60
        toolbar.frame = CGRect(x: max(12, min(bounds.width - width - 12, rect.midX - width / 2)), y: max(12, rect.minY >= height + 12 ? rect.minY - height - 8 : min(bounds.height - height - 12, rect.maxY + 8)), width: width, height: height)
        toolbar.isHidden = locked
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancel() }
        else if event.keyCode == 36, !rect.isEmpty, !locked { start() }
        else { super.keyDown(with: event) }
    }
    private func strokeBorder(_ rect: CGRect, color: NSColor) {
        let pixel = convertFromBacking(NSSize(width: 1, height: 1)).width
        let aligned = backingAlignedRect(rect, options: .alignAllEdgesNearest)
        let edge = NSBezierPath(rect: aligned.insetBy(dx: pixel / 2, dy: pixel / 2))
        edge.lineWidth = pixel
        color.setStroke()
        edge.stroke()
    }
    override func draw(_ dirtyRect: NSRect) {
        if recording {
            strokeBorder(rect, color: Style.accent)
            return
        }
        // WindowServer otherwise passes clicks through the fully clear selected area.
        NSColor.white.withAlphaComponent(0.01).setFill(); bounds.fill()
        let mask = NSBezierPath(rect: bounds)
        let preview = rect.isEmpty ? hoverRect : rect
        if !preview.isEmpty { mask.appendRect(preview) }
        mask.windingRule = .evenOdd; NSColor.black.withAlphaComponent(0.36).setFill(); mask.fill()
        if rect.isEmpty, !locked {
            let text = (english ? "Click to select · Drag for a custom area · Esc to cancel" : "单击选取 · 拖动自定义范围 · Esc 取消") as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 18, weight: .medium), .foregroundColor: NSColor.white]
            let size = text.size(withAttributes: attrs)
            let origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.minY + 32)
            NSColor.black.withAlphaComponent(0.65).setFill()
            NSBezierPath(roundedRect: CGRect(origin: origin, size: size).insetBy(dx: -12, dy: -6), xRadius: 8, yRadius: 8).fill()
            text.draw(at: origin, withAttributes: attrs)
        }
        if !preview.isEmpty {
            strokeBorder(preview, color: Style.blue)
            if !rect.isEmpty, !locked {
                Style.blue.setFill()
                for handle in Self.handles {
                    let p = handle.center(in: rect)
                    CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8).fill()
                }
            }
        }
        if let countdown {
            let area = CGRect(x: rect.midX - 60, y: rect.midY - 60, width: 120, height: 120)
            NSColor.black.withAlphaComponent(0.65).setFill(); NSBezierPath(roundedRect: area, xRadius: 24, yRadius: 24).fill()
            let text = String(countdown) as NSString, attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 60, weight: .medium), .foregroundColor: NSColor.white]
            let size = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2), withAttributes: attrs)
        }
    }
}
