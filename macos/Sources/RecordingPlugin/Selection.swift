import AppKit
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
    var anchor = CGPoint.zero
    var original = CGRect.zero
    var mode = "new"
    var handle = -1
    var countdown: Int? { didSet { needsDisplay = true } }
    var locked = false
    let toolbar = Surface(Style.surface, border: Style.line, radius: 12)
    let dimensions = label("", size: 12, secondary: true)
    init(screen: NSScreen, english: Bool) {
        self.screen = screen; self.english = english; super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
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
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    var handles: [CGPoint] { [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY)] }
    override func mouseDown(with event: NSEvent) {
        guard !locked else { return }
        anchor = convert(event.locationInWindow, from: nil); original = rect
        handle = rect.isEmpty ? -1 : handles.firstIndex(where: { hypot($0.x - anchor.x, $0.y - anchor.y) < 10 }) ?? -1
        mode = handle >= 0 ? "resize" : rect.contains(anchor) ? "move" : "new"
        if mode == "new" { rect = .zero }
        toolbar.isHidden = true; needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard !locked else { return }
        let raw = convert(event.locationInWindow, from: nil)
        let p = CGPoint(x: max(0, min(bounds.width, raw.x)), y: max(0, min(bounds.height, raw.y)))
        if mode == "move" {
            rect.origin = CGPoint(x: max(0, min(bounds.width - original.width, original.minX + p.x - anchor.x)), y: max(0, min(bounds.height - original.height, original.minY + p.y - anchor.y)))
        } else if mode == "resize" {
            var x1 = original.minX, x2 = original.maxX, y1 = original.minY, y2 = original.maxY
            if [0, 6, 7].contains(handle) { x1 = p.x }; if [2, 3, 4].contains(handle) { x2 = p.x }
            if [0, 1, 2].contains(handle) { y1 = p.y }; if [4, 5, 6].contains(handle) { y2 = p.y }
            rect = CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1))
        } else { rect = CGRect(x: min(anchor.x, p.x), y: min(anchor.y, p.y), width: abs(p.x - anchor.x), height: abs(p.y - anchor.y)) }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard !locked else { return }
        rect = rect.integral.intersection(bounds)
        if rect.width < 16 || rect.height < 16 { rect = .zero; toolbar.isHidden = true }
        else { selected(rect); updateToolbar() }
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
    override func draw(_ dirtyRect: NSRect) {
        if recording {
            NSColor.systemRed.withAlphaComponent(0.7).setStroke()
            for p in [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)] {
                let edge = NSBezierPath(); edge.move(to: CGPoint(x: p.x + (p.x == rect.minX ? 14 : -14), y: p.y)); edge.line(to: p)
                edge.line(to: CGPoint(x: p.x, y: p.y + (p.y == rect.minY ? 14 : -14))); edge.lineWidth = 2; edge.stroke()
            }
            return
        }
        // WindowServer otherwise passes clicks through the fully clear selected area.
        NSColor.white.withAlphaComponent(0.01).setFill(); bounds.fill()
        let mask = NSBezierPath(rect: bounds)
        if !rect.isEmpty { mask.appendRect(rect) }
        mask.windingRule = .evenOdd; NSColor.black.withAlphaComponent(0.36).setFill(); mask.fill()
        if rect.isEmpty {
            let text = (english ? "Drag to select a recording area · Esc to cancel" : "拖动选择录屏范围 · Esc 取消") as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 18, weight: .medium), .foregroundColor: NSColor.white]
            let size = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY), withAttributes: attrs)
        }
        if !rect.isEmpty {
            Style.blue.setStroke(); let edge = NSBezierPath(rect: rect); edge.lineWidth = 2; edge.stroke()
            if !locked { Style.blue.setFill(); for p in handles { CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8).fill() } }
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
