import XCTest
import CoreGraphics
import ImageIO
import ToolboxUI
import ScreenshotSupport
@testable import ScreenshotPlugin

final class CapturePerformanceTests: XCTestCase {
    func testDetailedExportLatency() throws {
        try checkExport(width: 640, height: 480, isLongCapture: false)
    }

    func testHighResolutionExportLatency() throws {
        try checkExport(width: 3024, height: 1964, isLongCapture: false)
    }

    func testLongCaptureExportLatency() throws {
        try checkExport(width: 1440, height: 8000, isLongCapture: true)
    }

    private func checkExport(width: Int, height: Int, isLongCapture: Bool) throws {
        // Deterministic detailed image, representative of a photo/gradient-heavy desktop.
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        var seed: UInt32 = 42
        for y in 0..<height {
            for x in 0..<width {
                seed = seed &* 1664525 &+ 1013904223
                let offset = (y * width + x) * 4
                let detail = Int((seed >> 24) & 31)
                pixels[offset] = UInt8((x / 4 + detail) % 256)
                pixels[offset + 1] = UInt8((y / 4 + detail) % 256)
                pixels[offset + 2] = UInt8(((x + y) / 8 + detail) % 256)
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let baselineStart = ProcessInfo.processInfo.systemUptime
        let baseline = try XCTUnwrap(pngData(image))
        let baselineTime = ProcessInfo.processInfo.systemUptime - baselineStart
        let start = ProcessInfo.processInfo.systemUptime
        let output = try ScreenshotExport.prepare(image, action: "copy", settings: ScreenshotSettings(), isLongCapture: isLongCapture)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("CAPTURE_PERF pixels=\(width)x\(height) systemMS=\(baselineTime * 1000) exportMS=\(elapsed * 1000) systemBytes=\(baseline.count) exportBytes=\(output.png.count)")
        XCTAssertLessThan(elapsed, max(0.5, baselineTime * 3), "Interactive export must not spend seconds recompressing an already valid PNG")
        XCTAssertGreaterThan(baseline.count, 384 * 1024)
        XCTAssertEqual(output.png, baseline, "Keep the system encoder's lossless PNG for large detailed captures")
        let source = try XCTUnwrap(CGImageSourceCreateWithData(output.png as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let originalSource = try XCTUnwrap(CGImageSourceCreateWithData(baseline as CFData, nil))
        let original = try XCTUnwrap(CGImageSourceCreateImageAtIndex(originalSource, 0, nil))
        XCTAssertEqual(decoded.width, width); XCTAssertEqual(decoded.height, height)
        XCTAssertEqual(decoded.dataProvider?.data as Data?, original.dataProvider?.data as Data?)
        XCTAssertEqual(decoded.colorSpace?.copyICCData() as Data?, original.colorSpace?.copyICCData() as Data?)
    }
}
