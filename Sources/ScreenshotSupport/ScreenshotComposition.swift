import Foundation
import CoreGraphics
import ImageIO
import ToolboxCore

public enum ScreenshotBackground: Equatable, Sendable {
    case image(String)
    case color(UInt32)

    public var file: String? {
        if case let .image(file) = self { return file }
        return nil
    }
    public var rgb: UInt32? {
        if case let .color(rgb) = self { return rgb }
        return nil
    }
}

public struct ScreenshotSettings: Sendable {
    public var cornerRadius: Int
    public var top: Int
    public var right: Int
    public var bottom: Int
    public var left: Int
    public var background: ScreenshotBackground?
    public var backgroundFile: String? { background?.file }
    public var showToolbarHint: Bool
    public var translationProvider: String

    public init(_ values: [String: String] = [:]) {
        showToolbarHint = values["showToolbarHint"] != "false"
        cornerRadius = Int(values["cornerRadius"] ?? "0") ?? 0
        top = Int(values["paddingTop"] ?? "64") ?? 64
        right = Int(values["paddingRight"] ?? "64") ?? 64
        bottom = Int(values["paddingBottom"] ?? "64") ?? 64
        left = Int(values["paddingLeft"] ?? "64") ?? 64
        if values["backgroundMode"] == "color" {
            let hex = values["backgroundColor"] ?? ""
            background = .color(hex.count == 6 ? UInt32(hex, radix: 16) ?? 0xFFFFFF : 0xFFFFFF)
        } else if let file = values["backgroundFile"], !file.isEmpty {
            background = .image(file)
        }
        translationProvider = values["translationProvider"] == "bing" ? "bing" : "youdao"
    }
}

public enum ScreenshotCompositionError: Error {
    case invalidRadius, invalidPadding, unreadableBackground, backgroundTooSmall(Int, Int), allocationFailed

    public func message(english: Bool) -> String {
        switch self {
        case .invalidRadius: return english ? "Enter a non-negative whole number for the corner radius." : "圆角大小必须是非负整数。"
        case .invalidPadding: return english ? "Use non-negative padding that fits within the supported output dimensions." : "间距必须为非负整数，且合成尺寸不能超出支持范围。"
        case .unreadableBackground: return english ? "The background copy is missing or unreadable. Choose a background again in Settings." : "背景副本已丢失或无法读取，请在设置中重新选择背景图片。"
        case .backgroundTooSmall(let w, let h): return english ? "This image is \(w) × \(h) px. Choose an image at least 1920 px wide and 1080 px high." : "所选图片为 \(w) × \(h) px，请选择宽度至少 1920 px、高度至少 1080 px 的图片。"
        case .allocationFailed: return english ? "There is not enough memory to compose this image. Try a smaller capture or background." : "内存不足，无法合成图片，请缩小截图范围或更换较小的背景图片。"
        }
    }
}

public struct ScreenshotLayout {
    public let width: Int
    public let height: Int
    public let captureRect: CGRect // CoreGraphics coordinates, origin at bottom left.
    public let radius: CGFloat
    public let scale: Double

    public init(width: Int, height: Int, background: CGSize? = nil, settings: ScreenshotSettings) throws {
        guard width > 0, height > 0 else { throw ScreenshotCompositionError.allocationFailed }
        guard settings.cornerRadius >= 0 else { throw ScreenshotCompositionError.invalidRadius }
        scale = 1
        if background != nil || settings.background != nil {
            let limit = Int(Int32.max)
            guard settings.left >= 0, settings.right >= 0, settings.top >= 0, settings.bottom >= 0,
                  width <= limit, settings.left <= limit - width, settings.right <= limit - width - settings.left,
                  height <= limit, settings.top <= limit - height, settings.bottom <= limit - height - settings.top else {
                throw ScreenshotCompositionError.invalidPadding
            }
            self.width = width + settings.left + settings.right
            self.height = height + settings.top + settings.bottom
            captureRect = CGRect(x: settings.left, y: settings.bottom, width: width, height: height)
        } else {
            self.width = width; self.height = height
            captureRect = CGRect(x: 0, y: 0, width: width, height: height)
        }
        radius = min(CGFloat(settings.cornerRadius), captureRect.width / 2, captureRect.height / 2)
    }

    public func raster(maximumDimension: Int?) -> (width: Int, height: Int, captureRect: CGRect) {
        let previewScale = maximumDimension.map { min(1, Double(max(1, $0)) / Double(max(self.width, self.height))) } ?? 1
        let width = max(1, Int(Double(self.width) * previewScale)), height = max(1, Int(Double(self.height) * previewScale))
        let sx = CGFloat(width) / CGFloat(self.width), sy = CGFloat(height) / CGFloat(self.height)
        let x = min(CGFloat(width - 1), (captureRect.minX * sx).rounded())
        let y = min(CGFloat(height - 1), (captureRect.minY * sy).rounded())
        let rect = CGRect(x: x, y: y, width: max(1, (captureRect.maxX * sx).rounded() - x),
                          height: max(1, (captureRect.maxY * sy).rounded() - y))
        return (width, height, rect)
    }
}

public enum ScreenshotComposition {
    public static func bitmapContext(for source: CGImage, width: Int, height: Int) -> CGContext? {
        let rgb = source.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: rgb ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Preview uses the same pixel-space layout and drawing, downsampled only for display.
    public static func render(_ source: CGImage, settings: ScreenshotSettings, background: CGImage? = nil,
                              maximumPreviewDimension: Int? = nil) throws -> CGImage {
        if settings.backgroundFile != nil, background == nil { throw ScreenshotCompositionError.unreadableBackground }
        let layout = try ScreenshotLayout(width: source.width, height: source.height,
                                          background: background.map { CGSize(width: $0.width, height: $0.height) }, settings: settings)
        let rgb = settings.background?.rgb
        if rgb == nil, background == nil, layout.radius == 0, maximumPreviewDimension == nil { return source }
        let (width, height, rect) = layout.raster(maximumDimension: maximumPreviewDimension)
        let sx = CGFloat(width) / CGFloat(layout.width), sy = CGFloat(height) / CGFloat(layout.height)
        let capture = try rounded(source, width: Int(rect.width), height: Int(rect.height), radius: layout.radius * min(sx, sy))
        if rgb == nil, background == nil { return capture }
        guard let context = bitmapContext(for: source, width: width, height: height) else {
            throw ScreenshotCompositionError.allocationFailed
        }
        context.interpolationQuality = .high
        if let rgb {
            context.setFillColor(CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                                         blue: CGFloat(rgb & 255) / 255, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        } else if let background {
            let scale = max(CGFloat(width) / CGFloat(background.width), CGFloat(height) / CGFloat(background.height))
            let w = CGFloat(background.width) * scale, h = CGFloat(background.height) * scale
            context.draw(background, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
        }
        context.interpolationQuality = .none
        context.draw(capture, in: rect)
        guard let image = context.makeImage() else { throw ScreenshotCompositionError.allocationFailed }
        return image
    }

    /// Round at the final pixel size. Only corner coverage changes; the image is never supersampled or blurred.
    private static func rounded(_ source: CGImage, width: Int, height: Int, radius: CGFloat) throws -> CGImage {
        if radius == 0, width == source.width, height == source.height { return source }
        guard let context = bitmapContext(for: source, width: width, height: height),
              let data = context.data else { throw ScreenshotCompositionError.allocationFailed }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let r = min(Double(radius), Double(width) / 2, Double(height) / 2), squared = r * r
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        // Read the opacity inside each arc before masking. This also preserves the opacity of translucent windows.
        let insetX = min(Int(ceil(r)), (width - 1) / 2), insetY = min(Int(ceil(r)), (height - 1) / 2)
        func opacity(_ x: Int, _ y: Int) -> Int { Int(bytes[y * context.bytesPerRow + x * 4 + 3]) }
        let upperLeft = opacity(insetX, insetY), upperRight = opacity(width - 1 - insetX, insetY)
        let lowerLeft = opacity(insetX, height - 1 - insetY), lowerRight = opacity(width - 1 - insetX, height - 1 - insetY)
        // Integral of the quarter-circle boundary. Integrating the covered pixel area avoids the
        // small-radius approximation and asymmetric coverage of a rasterized Bezier clip path.
        func integral(_ x: Double) -> Double { (x * sqrt(max(0, squared - x * x)) + squared * asin(min(1, x / r))) / 2 }
        for y in 0..<min(Int(ceil(r)), (height + 1) / 2) {
            for x in 0..<min(Int(ceil(r)), (width + 1) / 2) {
                let right = r - Double(x), top = r - Double(y)
                if right * right + top * top <= squared { continue }
                let left = max(0, right - 1), bottom = max(0, top - 1)
                var coverage = 0.0
                if left * left + bottom * bottom < squared {
                    let full = sqrt(max(0, squared - top * top)), empty = sqrt(max(0, squared - bottom * bottom))
                    let low = max(left, full), high = min(right, empty)
                    let area = max(0, min(right, full) - left) * (top - bottom)
                        + (high > low ? integral(high) - integral(low) - bottom * (high - low) : 0)
                    coverage = 1 - (right - left) * (top - bottom) + area
                }
                let mirrorX = width - 1 - x, mirrorY = height - 1 - y
                coverage = 1 - (1 - coverage) * (mirrorX == x ? 2 : 1) * (mirrorY == y ? 2 : 1)
                let alpha = min(1, max(0, coverage))
                func mask(_ px: Int, _ py: Int, interiorAlpha: Int) {
                    let offset = py * context.bytesPerRow + px * 4
                    // Intersect the two silhouettes. Applying coverage a second time erodes native antialiased corners.
                    let oldAlpha = Int(bytes[offset + 3])
                    let newAlpha = Int((alpha * Double(max(oldAlpha, interiorAlpha))).rounded())
                    guard oldAlpha > newAlpha else { return }
                    for channel in 0..<3 {
                        bytes[offset + channel] = UInt8((Int(bytes[offset + channel]) * newAlpha + oldAlpha / 2) / oldAlpha)
                    }
                    bytes[offset + 3] = UInt8(newAlpha)
                }
                mask(x, y, interiorAlpha: upperLeft)
                if mirrorX != x { mask(mirrorX, y, interiorAlpha: upperRight) }
                if mirrorY != y { mask(x, mirrorY, interiorAlpha: lowerLeft); if mirrorX != x { mask(mirrorX, mirrorY, interiorAlpha: lowerRight) } }
            }
        }
        guard let image = context.makeImage() else { throw ScreenshotCompositionError.allocationFailed }
        return image
    }
}

public struct ScreenshotBackgroundAsset {
    public let file: String
    public let name: String
    public let width: Int
    public let height: Int
}

public struct ScreenshotBackgroundStore: Sendable {
    public let directory: URL
    public init(directory: URL? = nil) {
        let folder = "backgrounds/official.screenshot"
        self.directory = directory ?? OutputDirectory.root(preserving: [folder]).appendingPathComponent(folder, isDirectory: true)
    }
    private func url(_ file: String) throws -> URL {
        guard file == (file as NSString).lastPathComponent, UUID(uuidString: (file as NSString).deletingPathExtension) != nil,
              ["png", "jpg"].contains((file as NSString).pathExtension) else { throw ScreenshotCompositionError.unreadableBackground }
        return directory.appendingPathComponent(file)
    }
    public func load(_ file: String) throws -> CGImage {
        let path = try url(file)
        guard (try? path.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({ $0.isRegularFile == true && $0.isSymbolicLink != true }) == true else {
            throw ScreenshotCompositionError.unreadableBackground
        }
        return try Self.decode(path)
    }
    public static func decode(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?, ["public.png", "public.jpeg"].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(width, height)] as CFDictionary) else {
            throw ScreenshotCompositionError.unreadableBackground
        }
        guard image.width >= 1920, image.height >= 1080 else { throw ScreenshotCompositionError.backgroundTooSmall(image.width, image.height) }
        return image
    }
    /// Commit settings only after the copied image passes validation. Roll back the new copy if committing fails.
    public func replace(with source: URL?, previous: String?, commit: (ScreenshotBackgroundAsset?) throws -> Void) throws {
        var newFile: URL?
        if let source {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let staging = directory.appendingPathComponent(UUID().uuidString + ".import")
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.copyItem(at: source.resolvingSymlinksInPath(), to: staging)
            let image = try Self.decode(staging)
            guard let stagedSource = CGImageSourceCreateWithURL(staging as CFURL, nil) else { throw ScreenshotCompositionError.unreadableBackground }
            let type = CGImageSourceGetType(stagedSource) as String?
            let file = UUID().uuidString + (type == "public.png" ? ".png" : ".jpg")
            let destination = try url(file)
            try FileManager.default.moveItem(at: staging, to: destination); newFile = destination
            do { try commit(ScreenshotBackgroundAsset(file: file, name: source.lastPathComponent, width: image.width, height: image.height)) }
            catch { try? FileManager.default.removeItem(at: destination); throw error }
        } else { try commit(nil) }
        if let previous, let old = try? url(previous), old != newFile { try? FileManager.default.removeItem(at: old) }
    }
    public func removeManagedFiles() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            if (try? url(file.lastPathComponent)) != nil { try FileManager.default.removeItem(at: file) }
        }
    }
}
