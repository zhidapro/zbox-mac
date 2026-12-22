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

func pixels(_ icon: CGImage, size: Int? = nil) -> [UInt8] {
    let width = size ?? icon.width
    let height = size ?? icon.height
    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    rgba.withUnsafeMutableBytes { data in
        let context = CGContext(data: data.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(icon, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return rgba
}

// Compare the actual files used for signing, including every standard and Retina ICNS representation.
func verifyPixels(_ original: URL, _ candidate: URL) throws {
    guard let before = CGImageSourceCreateWithURL(original as CFURL, nil) else { throw IconError.unreadable(original) }
    guard let after = CGImageSourceCreateWithURL(candidate as CFURL, nil) else { throw IconError.unreadable(candidate) }
    let count = CGImageSourceGetCount(before)
    guard count > 0, count == CGImageSourceGetCount(after) else { throw IconError.invalidSize(candidate) }
    for index in 0..<count {
        guard let expected = CGImageSourceCreateImageAtIndex(before, index, nil),
              let actual = CGImageSourceCreateImageAtIndex(after, index, nil) else { throw IconError.unreadable(candidate) }
        guard expected.width == actual.width, expected.height == actual.height else { throw IconError.invalidSize(candidate) }
        guard pixels(expected) == pixels(actual) else { throw IconError.differentPixels(candidate, expected.width) }
    }
}

func verify(_ originals: URL, _ staged: URL) throws {
    let files = try FileManager.default.contentsOfDirectory(at: originals, includingPropertiesForKeys: nil)
    for original in files where original.lastPathComponent.hasSuffix("-120.png") {
        let candidate = staged.appendingPathComponent(original.lastPathComponent)
        let expected = try image(original)
        let actual = try image(candidate)
        for points in [27, 30, 32, 36, 37, 40, 42, 44, 48, 54, 60] {
            for size in [points, 2 * points] where pixels(expected, size: size) != pixels(actual, size: size) {
                throw IconError.differentPixels(candidate, size)
            }
        }
    }
}

do {
    let args = CommandLine.arguments
    if args.dropFirst().first == "--pixels" {
        guard args.count >= 4, args.count.isMultiple(of: 2) else { exit(2) }
        for index in stride(from: 2, to: args.count, by: 2) {
            try verifyPixels(URL(fileURLWithPath: args[index]), URL(fileURLWithPath: args[index + 1]))
        }
    } else {
        guard args.count == 3 else { exit(2) }
        try verify(URL(fileURLWithPath: args[1]).appendingPathComponent("png"), URL(fileURLWithPath: args[2]))
    }
} catch {
    FileHandle.standardError.write(Data("Icon check failed: \(error)\n".utf8))
    exit(1)
}
