import AppKit
import ToolboxCore
import ToolboxUI

enum CaptureSelection {
    static let maskColor = Style.color(0x152A45).withAlphaComponent(0.32)

    static func outline(_ rect: CGRect, points: CGSize, pixels: CGSize) -> CGRect {
        let crop = Geometry.pixelRect(rect, points: points, pixels: pixels)
        guard !crop.isEmpty else { return .zero }
        let sx = pixels.width / points.width, sy = pixels.height / points.height
        return CGRect(x: crop.minX / sx, y: points.height - crop.maxY / sy, width: crop.width / sx, height: crop.height / sy)
    }
    static func handles(in rect: CGRect) -> [(center: CGPoint, edges: [CGRectEdge])] {
        [
            (CGPoint(x: rect.minX, y: rect.minY), [.minXEdge, .minYEdge]),
            (CGPoint(x: rect.midX, y: rect.minY), [.minYEdge]),
            (CGPoint(x: rect.maxX, y: rect.minY), [.maxXEdge, .minYEdge]),
            (CGPoint(x: rect.minX, y: rect.midY), [.minXEdge]),
            (CGPoint(x: rect.maxX, y: rect.midY), [.maxXEdge]),
            (CGPoint(x: rect.minX, y: rect.maxY), [.minXEdge, .maxYEdge]),
            (CGPoint(x: rect.midX, y: rect.maxY), [.maxYEdge]),
            (CGPoint(x: rect.maxX, y: rect.maxY), [.maxXEdge, .maxYEdge])
        ]
    }
    static func edges(at point: CGPoint, in rect: CGRect) -> [CGRectEdge] {
        guard !rect.isEmpty, rect.insetBy(dx: -10, dy: -10).contains(point) else { return [] }
        // On small crops a midpoint can also fall in a corner’s hit area.
        if rect.width < 20 || rect.height < 20 {
            let hits = handles(in: rect).filter { abs(point.x - $0.center.x) <= 3 && abs(point.y - $0.center.y) <= 3 }
            func distance(_ center: CGPoint) -> CGFloat { hypot(point.x - center.x, point.y - center.y) }
            if let nearest = hits.min(by: { distance($0.center) < distance($1.center) }) {
                return nearest.edges
            }
        }
        var edges: [CGRectEdge] = []
        if min(abs(point.x - rect.minX), abs(point.x - rect.maxX)) < 10 {
            edges.append(abs(point.x - rect.minX) <= abs(point.x - rect.maxX) ? .minXEdge : .maxXEdge)
        }
        if min(abs(point.y - rect.minY), abs(point.y - rect.maxY)) < 10 {
            edges.append(abs(point.y - rect.minY) <= abs(point.y - rect.maxY) ? .minYEdge : .maxYEdge)
        }
        return edges
    }
    static func cursor(for edges: [CGRectEdge]) -> (NSCursor, String)? {
        let horizontal = edges.contains(.minXEdge) ? -1 : edges.contains(.maxXEdge) ? 1 : 0
        let vertical = edges.contains(.minYEdge) ? -1 : edges.contains(.maxYEdge) ? 1 : 0
        let position: NSCursor.FrameResizePosition, name: String
        switch (horizontal, vertical) {
        case (-1, -1): position = .bottomLeft; name = "bottomLeft"
        case (-1, 1): position = .topLeft; name = "topLeft"
        case (1, -1): position = .bottomRight; name = "bottomRight"
        case (1, 1): position = .topRight; name = "topRight"
        case (-1, 0): position = .left; name = "left"
        case (1, 0): position = .right; name = "right"
        case (0, -1): position = .bottom; name = "bottom"
        case (0, 1): position = .top; name = "top"
        default: return nil
        }
        return (.frameResize(position: position, directions: [.inward, .outward]), name)
    }
}

/// Samples only the frozen source image. This view is never part of rendered().
final class CaptureMagnifier: NSView {
    private var image: CGImage?
    private var capturePixels = CGRect.zero
    private var edges: [CGRectEdge] = []
    private(set) var pixel = CGPoint.zero
    init() { super.init(frame: CGRect(x: 0, y: 0, width: 178, height: 200)); isHidden = true }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(image: CGImage, selection: CGRect, point: CGPoint, edges: [CGRectEdge], in area: CGRect) {
        self.image = image; self.edges = edges
        let sx = CGFloat(image.width) / area.width, sy = CGFloat(image.height) / area.height
        capturePixels = Geometry.pixelRect(selection, points: area.size, pixels: CGSize(width: image.width, height: image.height))
        pixel = CGPoint(x: edges.contains(.minXEdge) ? capturePixels.minX : edges.contains(.maxXEdge) ? capturePixels.maxX : min(max((point.x * sx).rounded(), capturePixels.minX), capturePixels.maxX),
                        y: edges.contains(.maxYEdge) ? capturePixels.minY : edges.contains(.minYEdge) ? capturePixels.maxY : min(max(((area.height - point.y) * sy).rounded(), capturePixels.minY), capturePixels.maxY))
        let anchor = CGPoint(x: pixel.x / sx, y: area.height - pixel.y / sy)
        var x = anchor.x + 24, y = anchor.y - 24 - frame.height
        if x + frame.width > area.maxX - 8 { x = anchor.x - 24 - frame.width }
        if y < area.minY + 8 { y = anchor.y + 24 }
        frame.origin = CGPoint(x: min(max(area.minX + 8, x), area.maxX - frame.width - 8),
                               y: min(max(area.minY + 8, y), area.maxY - frame.height - 8))
        isHidden = false; needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let image, let graphics = NSGraphicsContext.current else { return }
        let panel = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        Style.surface.setFill(); panel.fill(); Style.line.setStroke(); panel.stroke()
        let viewport = CGRect(x: 5, y: 27, width: 168, height: 168)
        // A source pixel occupies an exact 8pt cell. At screen edges, leave out-of-image cells blank.
        let sample = CGRect(x: pixel.x - 10, y: pixel.y - 10, width: 21, height: 21)
        let valid = sample.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        NSGraphicsContext.saveGraphicsState(); viewport.clip()
        Style.canvas.setFill(); viewport.fill(); graphics.imageInterpolation = .none
        if let crop = image.cropping(to: valid) {
            let target = CGRect(x: viewport.minX + (valid.minX - sample.minX) * 8, y: viewport.maxY - (valid.maxY - sample.minY) * 8,
                                width: valid.width * 8, height: valid.height * 8)
            NSImage(cgImage: crop, size: target.size).draw(in: target)
        }
        let selected = CGRect(x: viewport.minX + (capturePixels.minX - sample.minX) * 8,
                              y: viewport.maxY - (capturePixels.maxY - sample.minY) * 8, width: capturePixels.width * 8, height: capturePixels.height * 8)
        let dim = NSBezierPath(rect: viewport); dim.appendRect(selected); dim.windingRule = .evenOdd
        CaptureSelection.maskColor.setFill(); dim.fill()
        let grid = NSBezierPath(); grid.lineWidth = 0.5
        for offset in stride(from: CGFloat(0), through: 168, by: 8) {
            grid.move(to: CGPoint(x: viewport.minX + offset, y: viewport.minY)); grid.line(to: CGPoint(x: viewport.minX + offset, y: viewport.maxY))
            grid.move(to: CGPoint(x: viewport.minX, y: viewport.minY + offset)); grid.line(to: CGPoint(x: viewport.maxX, y: viewport.minY + offset))
        }
        NSColor.white.withAlphaComponent(0.35).setStroke(); grid.stroke()
        let guide = NSBezierPath(rect: CGRect(x: viewport.minX + 80, y: viewport.minY + 80, width: 8, height: 8))
        if edges.contains(.minXEdge) || edges.contains(.maxXEdge) {
            guide.move(to: CGPoint(x: viewport.minX + 80, y: viewport.minY)); guide.line(to: CGPoint(x: viewport.minX + 80, y: viewport.maxY))
        }
        if edges.contains(.minYEdge) || edges.contains(.maxYEdge) {
            guide.move(to: CGPoint(x: viewport.minX, y: viewport.minY + 88)); guide.line(to: CGPoint(x: viewport.maxX, y: viewport.minY + 88))
        }
        NSColor.black.setStroke(); guide.lineWidth = 3; guide.stroke()
        NSColor.white.setStroke(); guide.lineWidth = 1; guide.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular), .foregroundColor: Style.ink]
        ("8×" as NSString).draw(at: CGPoint(x: 8, y: 8), withAttributes: attributes)
        let coordinates = "\(Int(pixel.x)), \(Int(pixel.y)) px" as NSString
        coordinates.draw(at: CGPoint(x: bounds.maxX - coordinates.size(withAttributes: attributes).width - 8, y: 8), withAttributes: attributes)
    }
}
