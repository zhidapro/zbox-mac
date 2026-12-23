import AppKit
import ToolboxCore
import ToolboxUI

final class PickerView: NSView {
    let bitmap: NSBitmapImageRep
    let screenshot: NSImage
    var settings: ColorPickerSettings
    var english: Bool
    var pixel = CGPoint.zero
    var location = CGPoint.zero
    var pick: ((ScreenColor) -> Void)?
    var cancel: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }

    init(screen: NSScreen, image: CGImage, settings: ColorPickerSettings, english: Bool) throws {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw WireError.invalid }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let converted = context.makeImage() else { throw WireError.invalid }
        bitmap = NSBitmapImageRep(cgImage: converted)
        screenshot = NSImage(cgImage: image, size: screen.frame.size)
        self.settings = settings; self.english = english
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        setAccessibilityLabel(english ? "Screen color picker" : "屏幕取色")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    var color: ScreenColor { sample(Int(pixel.x), Int(pixel.y)) }
    func sample(_ x: Int, _ y: Int) -> ScreenColor {
        // The bitmap is already sRGB. colorAt() constructs a calibrated NSColor and would
        // reinterpret these components in generic RGB on a subsequent usingColorSpace call.
        var components = [Int](repeating: 0, count: 4)
        bitmap.getPixel(&components, atX: max(0, min(bitmap.pixelsWide - 1, x)), y: max(0, min(bitmap.pixelsHigh - 1, y)))
        return ScreenColor(red: UInt8(components[0]), green: UInt8(components[1]), blue: UInt8(components[2]))
    }
    func nsColor(_ value: ScreenColor) -> NSColor {
        NSColor(srgbRed: CGFloat(value.red) / 255, green: CGFloat(value.green) / 255, blue: CGFloat(value.blue) / 255, alpha: 1)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseEntered(with event: NSEvent) { window?.makeKey(); window?.makeFirstResponder(self); mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) { update(at: convert(event.locationInWindow, from: nil)) }
    func update(at point: CGPoint) {
        let old = cardRect
        location = point
        pixel = ScreenColor.pixel(at: point, points: bounds.size, pixels: CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
        setNeedsDisplay(old.insetBy(dx: -4, dy: -4)); setNeedsDisplay(cardRect.insetBy(dx: -4, dy: -4))
    }
    override func mouseDown(with event: NSEvent) { update(at: convert(event.locationInWindow, from: nil)); pick?(color) }
    override func rightMouseDown(with event: NSEvent) { cancel?() }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: cancel?()
        case 36, 76: pick?(color)
        case 123, 124, 125, 126:
            let dx = event.keyCode == 123 ? -1 : event.keyCode == 124 ? 1 : 0
            let dy = event.keyCode == 126 ? -1 : event.keyCode == 125 ? 1 : 0
            pixel.x = max(0, min(CGFloat(bitmap.pixelsWide - 1), pixel.x + CGFloat(dx)))
            pixel.y = max(0, min(CGFloat(bitmap.pixelsHigh - 1), pixel.y + CGFloat(dy)))
            // Warp to the center of the selected backing pixel, preserving one-pixel precision on Retina.
            let point = CGPoint(x: (pixel.x + 0.5) * bounds.width / CGFloat(bitmap.pixelsWide), y: bounds.height - (pixel.y + 0.5) * bounds.height / CGFloat(bitmap.pixelsHigh))
            let global = window!.convertPoint(toScreen: point)
            CGWarpMouseCursorPosition(CGPoint(x: global.x, y: NSScreen.screens[0].frame.maxY - global.y))
            update(at: point)
        default: super.keyDown(with: event)
        }
    }
    var cardRect: CGRect {
        let size = CGSize(width: 236, height: 226)
        let x = location.x + 24 + size.width > bounds.maxX ? location.x - size.width - 24 : location.x + 24
        return CGRect(x: max(8, min(bounds.maxX - size.width - 8, x)), y: max(8, min(bounds.maxY - size.height - 8, location.y - size.height - 24)), width: size.width, height: size.height)
    }
    override func draw(_ dirtyRect: NSRect) {
        screenshot.draw(in: bounds)
        guard window?.isKeyWindow == true else { return }
        let card = cardRect
        Style.surface.setFill(); NSBezierPath(roundedRect: card, xRadius: 12, yRadius: 12).fill()
        Style.line.setStroke(); NSBezierPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12).stroke()
        let grid = CGRect(x: card.minX + 63, y: card.maxY - 122, width: 110, height: 110)
        for row in 0..<11 { for column in 0..<11 {
            nsColor(sample(Int(pixel.x) + column - 5, Int(pixel.y) + row - 5)).setFill()
            CGRect(x: grid.minX + CGFloat(column) * 10, y: grid.maxY - CGFloat(row + 1) * 10, width: 10, height: 10).fill()
        } }
        NSColor.black.withAlphaComponent(0.2).setStroke()
        let lines = NSBezierPath(); lines.lineWidth = 0.5
        for index in 0...11 {
            let n = CGFloat(index) * 10
            lines.move(to: CGPoint(x: grid.minX + n, y: grid.minY)); lines.line(to: CGPoint(x: grid.minX + n, y: grid.maxY))
            lines.move(to: CGPoint(x: grid.minX, y: grid.minY + n)); lines.line(to: CGPoint(x: grid.maxX, y: grid.minY + n))
        }
        lines.stroke()
        let center = CGRect(x: grid.midX - 5, y: grid.midY - 5, width: 10, height: 10)
        NSColor.white.setStroke(); let outer = NSBezierPath(rect: center.insetBy(dx: -1, dy: -1)); outer.lineWidth = 3; outer.stroke()
        NSColor.black.setStroke(); let inner = NSBezierPath(rect: center); inner.lineWidth = 1; inner.stroke()
        nsColor(color).setFill(); NSBezierPath(roundedRect: CGRect(x: card.minX + 14, y: card.minY + 63, width: 20, height: 20), xRadius: 4, yRadius: 4).fill()
        func text(_ value: String, _ y: CGFloat, font: NSFont, color: NSColor = Style.secondary, x: CGFloat = 14) {
            (value as NSString).draw(at: CGPoint(x: card.minX + x, y: card.minY + y), withAttributes: [.font: font, .foregroundColor: color])
        }
        text(color.text(settings), 66, font: .monospacedSystemFont(ofSize: 12, weight: .medium), color: Style.ink, x: 42)
        text(settings.format == "rgb" ? color.hex : color.rgb, 44, font: .monospacedSystemFont(ofSize: 11, weight: .medium))
        text(english ? "Click / Enter: copy" : "点击 / Enter 复制", 25, font: ZBoxTextStyle.caption.font)
        text(english ? "Arrows: move · Esc: cancel" : "方向键微调 · Esc / 右键取消", 7, font: ZBoxTextStyle.caption.font)
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}
