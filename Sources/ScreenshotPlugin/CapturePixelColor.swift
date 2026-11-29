import AppKit
import ToolboxCore

/// Read the frozen source in sRGB, without the capture mask, annotations or toolbar.
enum CapturePixelColor {
    static func sample(_ image: CGImage, at point: CGPoint, in size: CGSize) -> ScreenColor? {
        let pixel = ScreenColor.pixel(at: point, points: size, pixels: CGSize(width: image.width, height: image.height))
        guard let crop = image.cropping(to: CGRect(origin: pixel, size: CGSize(width: 1, height: 1))),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return ScreenColor(red: bytes[0], green: bytes[1], blue: bytes[2])
    }
}
