import Foundation
import CoreGraphics
import ImageIO

public struct ScreenshotSettings: Sendable {
    public var cornerRadius: Int
    public var top: Int
    public var right: Int
    public var bottom: Int
    public var left: Int
    public var backgroundFile: String?
    public var showToolbarHint: Bool
    public var translationProvider: String

    public init(_ values: [String: String] = [:]) {
        showToolbarHint = values["showToolbarHint"] != "false"
        cornerRadius = Int(values["cornerRadius"] ?? "0") ?? 0
        top = Int(values["paddingTop"] ?? "64") ?? 64
        right = Int(values["paddingRight"] ?? "64") ?? 64
        bottom = Int(values["paddingBottom"] ?? "64") ?? 64
        left = Int(values["paddingLeft"] ?? "64") ?? 64
        backgroundFile = values["backgroundFile"].flatMap { $0.isEmpty ? nil : $0 }
        translationProvider = values["translationProvider"] == "bing" ? "bing" : "youdao"
    }
}

public enum ScreenshotCompositionError: Error {
    case invalidRadius, invalidPadding, unreadableBackground, backgroundTooSmall(Int, Int), allocationFailed

    public func message(english: Bool) -> String {
        switch self {
        case .invalidRadius: return english ? "Enter a non-negative whole number for the corner radius." : "圆角大小必须是非负整数。"
        case .invalidPadding: return english ? "Padding must be non-negative and leave at least 1 × 1 px for the capture." : "间距必须为非负整数，并为截图至少保留 1 × 1 px 空间。"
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
        if let background {
            let bw = Int(background.width), bh = Int(background.height)
            guard settings.left >= 0, settings.right >= 0, settings.top >= 0, settings.bottom >= 0,
                  settings.right < bw, settings.left < bw - settings.right,
                  settings.bottom < bh, settings.top < bh - settings.bottom else { throw ScreenshotCompositionError.invalidPadding }
            scale = min(1, Double(bw - settings.left - settings.right) / Double(width), Double(bh - settings.top - settings.bottom) / Double(height))
            let w = max(1, Int(floor(Double(width) * scale))), h = max(1, Int(floor(Double(height) * scale)))
            self.width = w + settings.left + settings.right; self.height = h + settings.top + settings.bottom
            captureRect = CGRect(x: settings.left, y: settings.bottom, width: w, height: h)
        } else {
            self.width = width; self.height = height; scale = 1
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
    /// Preview uses the same pixel-space layout and drawing, downsampled only for display.
    public static func render(_ source: CGImage, settings: ScreenshotSettings, background: CGImage? = nil,
                              maximumPreviewDimension: Int? = nil) throws -> CGImage {
        if settings.backgroundFile != nil, background == nil { throw ScreenshotCompositionError.unreadableBackground }
        let layout = try ScreenshotLayout(width: source.width, height: source.height,
                                          background: background.map { CGSize(width: $0.width, height: $0.height) }, settings: settings)
        if background == nil, layout.radius == 0, maximumPreviewDimension == nil { return source }
        let (width, height, rect) = layout.raster(maximumDimension: maximumPreviewDimension)
        let sx = CGFloat(width) / CGFloat(layout.width), sy = CGFloat(height) / CGFloat(layout.height)
        let capture = try rounded(source, width: Int(rect.width), height: Int(rect.height), radius: layout.radius * min(sx, sy))
        if background == nil { return capture }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ScreenshotCompositionError.allocationFailed
        }
        context.interpolationQuality = .high
        if let background {
            let scale = max(CGFloat(width) / CGFloat(background.width), CGFloat(height) / CGFloat(background.height))
            let w = CGFloat(background.width) * scale, h = CGFloat(background.height) * scale
            context.draw(background, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
        }
        context.draw(capture, in: rect)
        guard let image = context.makeImage() else { throw ScreenshotCompositionError.allocationFailed }
        return image
    }

    /// Round at the final pixel size. Only corner coverage changes; the image is never supersampled or blurred.
    private static func rounded(_ source: CGImage, width: Int, height: Int, radius: CGFloat) throws -> CGImage {
        if radius == 0, width == source.width, height == source.height { return source }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { throw ScreenshotCompositionError.allocationFailed }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let r = min(Double(radius), Double(width) / 2, Double(height) / 2), squared = r * r
        let bytes = data.assumingMemoryBound(to: UInt8.self)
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
                func mask(_ px: Int, _ py: Int) {
                    let offset = py * context.bytesPerRow + px * 4
                    for channel in 0..<4 { bytes[offset + channel] = UInt8((Double(bytes[offset + channel]) * alpha).rounded()) }
                }
                mask(x, y)
                if mirrorX != x { mask(mirrorX, y) }
                if mirrorY != y { mask(x, mirrorY); if mirrorX != x { mask(mirrorX, mirrorY) } }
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
    public init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("zBox/backgrounds/official.screenshot", isDirectory: true)) {
        self.directory = directory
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
