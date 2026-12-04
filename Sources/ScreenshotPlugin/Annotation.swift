import AppKit
import CoreImage
import ToolboxUI

struct AnnotationStyle: Codable {
    private var rgba: [CGFloat] = [59 / 255, 123 / 255, 248 / 255, 1]
    var color: NSColor {
        get { NSColor(srgbRed: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3]) }
        set { let c = newValue.usingColorSpace(.sRGB) ?? .black; rgba = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent] }
    }
    var size: CGFloat = 3
    var opacity: CGFloat = 1
    var filled = false
    var rounded = false
    var effect = "plain"
    var region = false
    var strength: CGFloat = 12
    var fontName = "系统默认"
    var textStyle = "普通"
    private var textBackgroundRGBA: [CGFloat]?
    private var textStrokeRGBA: [CGFloat]?
    var textBackgroundColor: NSColor {
        get { let c = textBackgroundRGBA ?? [1, 1, 1, 1]; return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3]) }
        set { let c = newValue.usingColorSpace(.sRGB) ?? .white; textBackgroundRGBA = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent] }
    }
    var textStrokeColor: NSColor {
        get { let c = textStrokeRGBA ?? [1, 1, 1, 1]; return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3]) }
        set { let c = newValue.usingColorSpace(.sRGB) ?? .white; textStrokeRGBA = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent] }
    }
    var highlightShape = "rectangle"
    var font: NSFont { NSFont(name: fontName, size: size) ?? .systemFont(ofSize: size) }

    var textAttributes: [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if textStyle == "底色" { attributes[.backgroundColor] = textBackgroundColor }
        if textStyle == "描边" { attributes[.strokeWidth] = -3; attributes[.strokeColor] = textStrokeColor }
        return attributes
    }

    static func defaults(for tool: String) -> AnnotationStyle {
        var value = AnnotationStyle()
        switch tool {
        case "highlight": value.opacity = 0.5
        case "text": value.size = 22
        case "step": value.size = 14; value.filled = true
        case "rectangle", "ellipse": value.size = 2; value.color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        case "pencil": value.size = 4
        case "mosaic": value.size = 32; value.effect = "blur"
        default: break
        }
        return value
    }
}
struct Annotation {
    var tool: String
    var start: CGPoint
    var end: CGPoint
    var text = ""
    var style = AnnotationStyle()
    var points: [CGPoint] = []
    var number = 0
    var rect: CGRect { CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x), height: abs(start.y - end.y)) }

    var stepTextAttributes: [NSAttributedString.Key: Any] {
        [.font: style.font, .foregroundColor: style.color]
    }
    var stepDiameter: CGFloat { ceil(("步骤Ag" as NSString).size(withAttributes: stepTextAttributes).height) }
    var stepCircle: CGRect { CGRect(x: start.x - stepDiameter / 2, y: start.y - stepDiameter / 2, width: stepDiameter, height: stepDiameter) }
    var stepTextRect: CGRect {
        let size = (text as NSString).size(withAttributes: stepTextAttributes)
        return CGRect(x: stepCircle.maxX + 8, y: start.y - stepDiameter / 2, width: size.width, height: stepDiameter)
    }
    var resizeHandles: [CGPoint] {
        if ["line", "arrow"].contains(tool) { return [start, end] }
        guard ["rectangle", "ellipse"].contains(tool) else { return [] }
        return [CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY)]
            + [rect.minX, rect.midX, rect.maxX].flatMap { x in
                [CGPoint(x: x, y: rect.minY), CGPoint(x: x, y: rect.maxY)]
            }
    }
    func resized(handle: Int, to point: CGPoint, in bounds: CGRect, preserveAspectRatio: Bool = false) -> Annotation {
        let handles = resizeHandles
        guard handles.indices.contains(handle) else { return self }
        let grip = handles[handle]
        let boundedPoint = Self.endpoint(from: start, to: point, square: false, in: bounds)
        if ["line", "arrow"].contains(tool) {
            let fixed = handle == 0 ? end : start
            guard hypot(boundedPoint.x - fixed.x, boundedPoint.y - fixed.y) >= 1 else { return self }
            var result = self
            if handle == 0 { result.start = boundedPoint } else { result.end = boundedPoint }
            return result
        }
        let rect = self.rect
        if preserveAspectRatio, !rect.isEmpty,
           grip.x != rect.midX, grip.y != rect.midY {
            let fixed = CGPoint(x: grip.x == rect.minX ? rect.maxX : rect.minX,
                                y: grip.y == rect.minY ? rect.maxY : rect.minY)
            let dx = grip.x - fixed.x, dy = grip.y - fixed.y
            let xLimit = dx < 0 ? fixed.x - bounds.minX : bounds.maxX - fixed.x
            let yLimit = dy < 0 ? fixed.y - bounds.minY : bounds.maxY - fixed.y
            let maximumScale = min(xLimit / rect.width, yLimit / rect.height)
            guard maximumScale > 0 else { return self }
            // Project the pointer onto the original diagonal, then limit both axes together.
            let projectedScale = ((point.x - fixed.x) * dx + (point.y - fixed.y) * dy) / (dx * dx + dy * dy)
            let minimumScale = min(1, 1 / min(rect.width, rect.height))
            let scale = min(maximumScale, max(minimumScale, projectedScale))
            var result = self
            result.start = fixed
            result.end = CGPoint(x: fixed.x + dx * scale, y: fixed.y + dy * scale)
            return result
        }
        var low = rect.origin, high = CGPoint(x: rect.maxX, y: rect.maxY)
        if grip.x == rect.minX { low.x = min(boundedPoint.x, high.x - 1) }
        if grip.x == rect.maxX { high.x = max(boundedPoint.x, low.x + 1) }
        if grip.y == rect.minY { low.y = min(boundedPoint.y, high.y - 1) }
        if grip.y == rect.maxY { high.y = max(boundedPoint.y, low.y + 1) }
        var result = self; result.start = low; result.end = high; return result
    }
    mutating func move(dx: CGFloat, dy: CGFloat) {
        start.x += dx; start.y += dy; end.x += dx; end.y += dy
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }
    private var selectionPath: CGPath {
        let path = NSBezierPath()
        switch tool {
        case "rectangle":
            if style.rounded { path.appendRoundedRect(rect, xRadius: 8, yRadius: 8) } else { path.appendRect(rect) }
        case "ellipse": path.appendOval(in: rect)
        case "highlight":
            if style.highlightShape == "ellipse" { path.appendOval(in: rect) } else { path.appendRect(rect) }
        case "line", "arrow": path.move(to: start); path.line(to: end)
        case "pencil", "mosaic":
            if tool == "mosaic" && (style.region || points.isEmpty) { path.appendRect(rect) }
            else { return brushPath.cgPath }
        case "step":
            path.appendOval(in: stepCircle)
            if !text.isEmpty { path.appendRect(stepTextRect) }
        case "text":
            let size = (text as NSString).boundingRect(with: rect.size, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: style.textAttributes).size
            path.appendRect(CGRect(x: rect.minX, y: rect.maxY - min(rect.height, ceil(size.height)), width: min(rect.width, ceil(size.width)), height: min(rect.height, ceil(size.height))))
        default: path.appendRect(rect)
        }
        return path.cgPath
    }
    var arrowHead: NSBezierPath? {
        guard tool == "arrow", hypot(end.x - start.x, end.y - start.y) > 1 else { return nil }
        let angle = atan2(end.y - start.y, end.x - start.x)
        let length = min(max(12, style.size * 4), hypot(end.x - start.x, end.y - start.y) * 0.65)
        let head = NSBezierPath(); head.move(to: end)
        for delta in [-CGFloat.pi / 6, CGFloat.pi / 6] {
            head.line(to: CGPoint(x: end.x - length * cos(angle + delta), y: end.y - length * sin(angle + delta)))
        }
        head.close(); return head
    }
    var selectionBounds: CGRect {
        var bounds = selectionPath.boundingBoxOfPath
        if let arrowHead { bounds = bounds.union(arrowHead.bounds) }
        let padding = ["text", "highlight", "step"].contains(tool) ? 3 : max(3, style.size / 2)
        return bounds.insetBy(dx: -padding, dy: -padding)
    }
    func contains(_ point: CGPoint) -> Bool {
        let path = selectionPath
        let filled = ["text", "step", "highlight"].contains(tool)
            || (["rectangle", "ellipse"].contains(tool) && style.filled)
            || (tool == "mosaic" && (style.region || points.isEmpty))
        if filled && path.contains(point) { return true }
        if arrowHead?.contains(point) == true { return true }
        let width = ["text", "step", "highlight"].contains(tool) ? 2 : style.size
        return path.copy(strokingWithWidth: width + 10, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(point)
    }

    static func endpoint(from start: CGPoint, to end: CGPoint, square: Bool, in bounds: CGRect) -> CGPoint {
        let end = CGPoint(x: min(max(end.x, bounds.minX), bounds.maxX), y: min(max(end.y, bounds.minY), bounds.maxY))
        guard square else { return end }
        let dx = end.x - start.x, dy = end.y - start.y
        let xLimit = dx < 0 ? start.x - bounds.minX : bounds.maxX - start.x
        let yLimit = dy < 0 ? start.y - bounds.minY : bounds.maxY - start.y
        let side = min(max(abs(dx), abs(dy)), xLimit, yLimit)
        return CGPoint(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
    }

    var brushPath: NSBezierPath {
        let path = NSBezierPath(); path.lineWidth = style.size
        path.lineCapStyle = .round; path.lineJoinStyle = .round
        path.move(to: points.first ?? start)
        for point in points.dropFirst() { path.line(to: point) }
        if points.count < 2 { path.line(to: CGPoint(x: start.x + 0.01, y: start.y)) }
        return path
    }
}

/// The preview and export share this renderer; effects are cached per frozen source image.
final class AnnotationRenderer {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var effects: [String: CGImage] = [:]
    private var effectSource: CGImage?
    func reset() { effects.removeAll(); effectSource = nil }

    func draw(_ values: [Annotation], base: CGImage, in baseRect: CGRect) {
        // Clip outside every hole, so overlapping highlights remain bright rather than cancelling out.
        let highlights = values.filter { $0.tool == "highlight" }
        if let last = highlights.last, let cg = NSGraphicsContext.current?.cgContext {
            cg.saveGState()
            for a in highlights {
                let mask = CGMutablePath(); mask.addRect(baseRect)
                if a.style.highlightShape == "ellipse" { mask.addEllipse(in: a.rect) }
                else { mask.addRect(a.rect) }
                cg.addPath(mask); cg.clip(using: .evenOdd)
            }
            cg.setFillColor(NSColor.black.withAlphaComponent(last.style.opacity).cgColor)
            cg.fill(baseRect); cg.restoreGState()
        }
        for a in values where a.tool != "highlight" {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.setAlpha(a.style.opacity)
            a.style.color.setStroke(); a.style.color.setFill()
            let path = NSBezierPath(); path.lineWidth = a.style.size
            path.lineCapStyle = .round; path.lineJoinStyle = .round
            switch a.tool {
            case "rectangle", "ellipse":
                if a.tool == "ellipse" { path.appendOval(in: a.rect) }
                else if a.style.rounded { path.appendRoundedRect(a.rect, xRadius: 8, yRadius: 8) }
                else { path.appendRect(a.rect) }
                a.style.filled ? path.fill() : path.stroke()
            case "line", "arrow":
                path.move(to: a.start); path.line(to: a.end); path.stroke()
                a.arrowHead?.fill()
            case "pencil" where a.style.effect == "plain": a.brushPath.stroke()
            case "mosaic", "pencil":
                if effectSource !== base { effects.removeAll(); effectSource = base }
                let key = "\(a.style.effect)-\(a.style.strength)"
                if effects[key] == nil {
                    let input = CIImage(cgImage: base)
                    let scale = CGFloat(base.width) / baseRect.width
                    let filtered = a.style.effect == "pixel"
                        ? input.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: a.style.strength * scale])
                        : input.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: a.style.strength * scale])
                    effects[key] = context.createCGImage(filtered, from: input.extent, format: .RGBA8,
                                                         colorSpace: base.colorSpace?.model == .rgb ? base.colorSpace : nil)
                    // Keep a bounded cache when the strength slider changes repeatedly.
                    if effects.count > 12 { let current = effects[key]; effects.removeAll(); effects[key] = current }
                }
                if let image = effects[key] {
                    if a.style.region || a.points.isEmpty { a.rect.clip() }
                    else {
                        let stroke = a.brushPath.cgPath.copy(strokingWithWidth: a.style.size, lineCap: .round, lineJoin: .round, miterLimit: 1)
                        NSGraphicsContext.current?.cgContext.addPath(stroke)
                        NSGraphicsContext.current?.cgContext.clip()
                    }
                    NSGraphicsContext.current?.cgContext.draw(image, in: baseRect)
                }
            case "text":
                (a.text as NSString).draw(in: a.rect, withAttributes: a.style.textAttributes)
            case "step":
                let circle = a.stepCircle
                let outline = NSBezierPath(ovalIn: circle); outline.lineWidth = 2
                a.style.filled ? outline.fill() : outline.stroke()
                let text = String(a.number) as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont(name: a.style.fontName, size: a.style.size * 0.7) ?? .systemFont(ofSize: a.style.size * 0.7, weight: .semibold), .foregroundColor: a.style.filled ? NSColor.white : a.style.color]
                let size = text.size(withAttributes: attributes)
                text.draw(at: CGPoint(x: a.start.x - size.width / 2, y: a.start.y - size.height / 2), withAttributes: attributes)
                (a.text as NSString).draw(in: a.stepTextRect, withAttributes: a.stepTextAttributes)
            default: break
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
