import AppKit
import HotNewsCore
import ToolboxUI

final class HotNewsOrderPanel: Surface {
    var cells: [NSView] = []
    var handles: [FeedID: HotNewsHandle] = [:]
    var onMove: ((Int, Int) -> Void)?
    var target: Int? { didSet { if oldValue != target { needsDisplay = true } } }

    func focus(_ feed: FeedID) {
        guard let handle = handles[feed] else { return }
        let cell = cells[handle.index]
        cell.scrollToVisible(cell.bounds)
        window?.makeFirstResponder(handle)
    }

    func slot(at point: NSPoint) -> Int? {
        guard bounds.insetBy(dx: 1, dy: 1).intersection(visibleRect).contains(convert(point, from: nil)) else { return nil }
        // The empty right half of an odd final row also lands at the end.
        return cells.firstIndex { $0.bounds.contains($0.convert(point, from: nil)) } ?? cells.indices.last
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let target else { return }
        let cell = cells[target]
        let rect = cell.convert(cell.bounds, to: self).insetBy(dx: 1, dy: 1)
        Style.soft.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
        Style.accent.setFill()
        let marker = NSRect(x: rect.minX, y: rect.minY + 3, width: 3, height: rect.height - 6)
        NSBezierPath(roundedRect: marker, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

/// The handle owns the gesture so clicking a switch can never start a reorder.
final class HotNewsHandle: NSView {
    let index: Int
    private weak var panel: HotNewsOrderPanel?
    private var press: NSPoint?
    private var pointer = NSPoint.zero
    private var preview: NSView?
    private var offset = NSPoint.zero
    private var timer: Timer?

    init(panel: HotNewsOrderPanel, index: Int) {
        self.panel = panel
        self.index = index
        super.init(frame: .zero)
        widthAnchor.constraint(equalToConstant: 25).isActive = true
        heightAnchor.constraint(equalToConstant: 32).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func accessibilityPerformPress() -> Bool { window?.makeFirstResponder(self) == true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool {
        cancelDrag()
        needsDisplay = true
        return true
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { cancelDrag() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func draw(_ dirtyRect: NSRect) {
        let focused = window?.firstResponder === self
        if focused {
            Style.soft.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        (focused ? Style.link : Style.muted).setFill()
        for x: CGFloat in [-3, 3] {
            for y: CGFloat in [-6, 0, 6] {
                NSBezierPath(ovalIn: NSRect(x: bounds.midX + x - 1.5, y: bounds.midY + y - 1.5, width: 3, height: 3)).fill()
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelDrag(); return }
        guard let panel, press == nil else { return }
        let destination: Int
        switch event.keyCode {
        case 123: destination = index - 1
        case 124: destination = index + 1
        case 125: destination = index + 2
        case 126: destination = index - 2
        case 115: destination = 0
        case 119: destination = panel.cells.count - 1
        default: super.keyDown(with: event); return
        }
        if panel.cells.indices.contains(destination), destination != index { panel.onMove?(index, destination) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        press = event.locationInWindow
        NotificationCenter.default.addObserver(self, selector: #selector(cancelOperation(_:)),
            name: NSWindow.didResignKeyNotification, object: window)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press, let panel, panel.cells.count > 1, let root = window?.contentView else { return }
        pointer = event.locationInWindow
        if preview == nil {
            guard hypot(pointer.x - press.x, pointer.y - press.y) >= 4 else { return }
            let cell = panel.cells[index]
            let frame = cell.convert(cell.bounds, to: root)
            let start = root.convert(press, from: nil)
            offset = NSPoint(x: start.x - frame.minX, y: start.y - frame.minY)
            let floating = Surface(Style.surface, border: Style.accent, radius: 9)
            floating.frame = frame
            floating.identifier = NSUserInterfaceItemIdentifier("hot-news.drag-preview")
            if let bitmap = cell.bitmapImageRepForCachingDisplay(in: cell.bounds) {
                cell.cacheDisplay(in: cell.bounds, to: bitmap)
                let image = NSImage(size: frame.size)
                image.addRepresentation(bitmap)
                let snapshot = NSImageView(image: image)
                snapshot.imageScaling = .scaleProportionallyUpOrDown
                fill(snapshot, in: floating, inset: 1)
            }
            floating.wantsLayer = true
            floating.layer?.shadowOpacity = 0.16
            floating.layer?.shadowRadius = 8
            root.addSubview(floating)
            floating.layoutSubtreeIfNeeded()
            preview = floating
            cell.alphaValue = 0.32
            NSCursor.closedHand.push()
            let timer = Timer(timeInterval: 1.0 / 30, target: self, selector: #selector(scrollAtEdge(_:)), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        let location = root.convert(pointer, from: nil)
        // Leave the insertion marker visible when two handles line up exactly.
        preview?.setFrameOrigin(NSPoint(x: location.x - offset.x + 7, y: location.y - offset.y - 4))
        updateTarget()
    }

    private func updateTarget() {
        guard let panel else { return }
        let slot = panel.slot(at: pointer)
        panel.target = slot == index ? nil : slot
    }

    @objc private func scrollAtEdge(_ timer: Timer) {
        guard let scroll = enclosingScrollView, let document = scroll.documentView else { return }
        let viewport = scroll.contentView.convert(scroll.contentView.bounds, to: nil)
        guard viewport.insetBy(dx: 0, dy: -8).contains(pointer) else { return }
        let step: CGFloat
        if pointer.y < viewport.minY + 22 { step = 10 }
        else if pointer.y > viewport.maxY - 22 { step = -10 }
        else { return }
        let visible = scroll.documentVisibleRect
        let y = max(0, min(visible.minY + step, document.bounds.height - visible.height))
        guard y != visible.minY else { return }
        document.scroll(NSPoint(x: visible.minX, y: y))
        updateTarget()
    }

    override func mouseUp(with event: NSEvent) {
        let destination = preview == nil ? nil : panel?.slot(at: event.locationInWindow)
        cancelDrag()
        if let destination, destination != index { panel?.onMove?(index, destination) }
    }

    override func cancelOperation(_ sender: Any?) { cancelDrag() }
    private func cancelDrag() {
        guard press != nil else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        press = nil
        timer?.invalidate()
        timer = nil
        panel?.target = nil
        panel?.cells[index].alphaValue = 1
        if let preview {
            preview.removeFromSuperview()
            self.preview = nil
            NSCursor.pop()
        }
    }
}
