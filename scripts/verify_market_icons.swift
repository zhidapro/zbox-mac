// Verify decoded Retina and standard-resolution pixels after lossless PNG optimization.
import CoreGraphics
import Foundation
import ImageIO

enum IconError: Error { case unreadable(URL), invalidSize(URL), differentPixels(URL, Int) }

func image(_ file: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let icon = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw IconError.unreadable(file) }
    guard icon.width == 120, icon.height == 120 else { throw IconError.invalidSize(file) }
    return icon
}

func pixels(_ icon: CGImage, size: Int) -> [UInt8] {
    var rgba = [UInt8](repeating: 0, count: size * size * 4)
    rgba.withUnsafeMutableBytes { data in
        let context = CGContext(data: data.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(icon, in: CGRect(x: 0, y: 0, width: size, height: size))
    }
    return rgba
}

func verify(_ originals: URL, _ staged: URL) throws {
    let files = try FileManager.default.contentsOfDirectory(at: originals, includingPropertiesForKeys: nil)
    for original in files where original.lastPathComponent.hasSuffix("-120.png") {
        let candidate = staged.appendingPathComponent(original.lastPathComponent)
        let expected = try image(original)
        let actual = try image(candidate)
        for points in [36, 37, 40, 42, 48, 54, 60] {
            for size in [points, 2 * points] where pixels(expected, size: size) != pixels(actual, size: size) {
                throw IconError.differentPixels(candidate, size)
            }
        }
    }
}

do {
    guard CommandLine.arguments.count == 3 else { exit(2) }
    let originals = URL(fileURLWithPath: CommandLine.arguments[1])
    let staged = URL(fileURLWithPath: CommandLine.arguments[2])
    for skin in ["png", "clear-sky", "rose-white", "lavender", "minimal", "minimal-dark"] {
        try verify(originals.appendingPathComponent(skin), skin == "png" ? staged : staged.appendingPathComponent(skin))
    }
} catch {
    FileHandle.standardError.write(Data("Icon check failed: \(error)\n".utf8))
    exit(1)
}
