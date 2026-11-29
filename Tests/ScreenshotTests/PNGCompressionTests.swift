import XCTest
import CoreGraphics
import ImageIO
import ToolboxUI
import ScreenshotSupport
@testable import ScreenshotPlugin

final class PNGCompressionTests: XCTestCase {
    private func fixture(width: Int, height: Int, space: CGColorSpace) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(colorSpace: space, components: [0.1, 0.3, 0.8, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for y in stride(from: 0, to: height, by: 19) {
            context.setFillColor(CGColor(colorSpace: space, components: [0.9, 0.2, 0.1, 0.5])!)
            context.fill(CGRect(x: 3, y: y, width: width - 6, height: 1))
            context.clear(CGRect(x: 0, y: y, width: 1, height: 1))
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func decode(_ data: Data) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    func testNormalAndLongCapturePreserveEveryDecodedByteAndColorProfile() throws {
        for height in [240, 8000] {
            for colorSpace in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
                let original = try XCTUnwrap(pngData(fixture(width: 320, height: height, space: CGColorSpace(name: colorSpace)!)))
                let compact = ScreenshotPNG.optimize(original)
                // The interactive time budget may keep the original PNG on a busy machine.
                XCTAssertLessThanOrEqual(compact.count, original.count)
                let before = try decode(original), after = try decode(compact)
                XCTAssertEqual(after.width, before.width); XCTAssertEqual(after.height, before.height)
                XCTAssertEqual(after.bitsPerComponent, before.bitsPerComponent)
                XCTAssertEqual(after.alphaInfo, before.alphaInfo)
                XCTAssertEqual(after.colorSpace?.copyICCData() as Data?, before.colorSpace?.copyICCData() as Data?)
                XCTAssertEqual(after.dataProvider?.data as Data?, before.dataProvider?.data as Data?)
                XCTAssertEqual(ScreenshotPNG.optimize(compact), compact)
            }
        }
    }

    func testSavingAndCopyingOptimizeBothNormalAndLongCapturesWithTransparentCorners() throws {
        let image = try fixture(width: 320, height: 500, space: CGColorSpace(name: CGColorSpace.sRGB)!)
        for isLong in [false, true] {
            let settings = ScreenshotSettings(["cornerRadius": "24"])
            let saved = try ScreenshotExport.prepare(image, action: "save", settings: settings, isLongCapture: isLong)
            let copied = try ScreenshotExport.prepare(image, action: "copy", settings: settings, isLongCapture: isLong)
            XCTAssertEqual(saved.png, copied.png)
            let baseline = try XCTUnwrap(pngData(saved.image))
            XCTAssertLessThanOrEqual(saved.png.count, baseline.count)
            let decoded = try decode(saved.png), original = try decode(baseline)
            XCTAssertEqual(decoded.dataProvider?.data as Data?, original.dataProvider?.data as Data?)
        }
    }

    func testInvalidOrTruncatedDataFallsBackWithoutChangingIt() throws {
        let valid = try XCTUnwrap(pngData(fixture(width: 20, height: 40, space: CGColorSpace(name: CGColorSpace.sRGB)!)))
        for count in [0, 1, 8, 12, valid.count / 2, valid.count - 1] {
            let truncated = Data(valid.prefix(count))
            XCTAssertEqual(ScreenshotPNG.optimize(truncated), truncated)
        }
        let invalid = Data("not a PNG".utf8)
        XCTAssertEqual(ScreenshotPNG.optimize(invalid), invalid)
    }
}
