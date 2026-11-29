import XCTest
import AppKit
@testable import ScreenshotPlugin

final class OCRRefinementTests: XCTestCase {
    private let rect = CGRect(x: 20, y: 90, width: 100, height: 20)

    private func image(width: Int = 200, height: Int = 160) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.black.cgColor); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        return try XCTUnwrap(context.makeImage())
    }

    func testTileMergePrefersConfidenceInsteadOfLongerIncorrectText() {
        var lines = [OCRLine(text: "Correct", rect: rect, confidence: 0.95)]
        ScreenshotOCR.mergeTile([OCRLine(text: "Correct with hallucinated suffix", rect: rect, confidence: 0.3)], into: &lines)
        XCTAssertEqual(lines.map(\.text), ["Correct"])
        lines = [OCRLine(text: "Long incorrect result", rect: rect, confidence: 0.3)]
        ScreenshotOCR.mergeTile([OCRLine(text: "Correct", rect: rect, confidence: 0.95)], into: &lines)
        XCTAssertEqual(lines.map(\.text), ["Correct"])
    }

    func testTileMergePrefersWholeLineOverConfidentClippedFragment() {
        var lines = [OCRLine(text: "BOUND", rect: CGRect(x: 20, y: 100, width: 70, height: 10), confidence: 1, edgeDistance: 0)]
        ScreenshotOCR.mergeTile([OCRLine(text: "BOUNDARY", rect: rect, confidence: 0.7, edgeDistance: 2)], into: &lines)
        XCTAssertEqual(lines.map(\.text), ["BOUNDARY"])
        ScreenshotOCR.mergeTile([OCRLine(text: "BOUND", rect: rect, confidence: 1, edgeDistance: 0)], into: &lines)
        XCTAssertEqual(lines.map(\.text), ["BOUNDARY"])
    }

    func testRepeatedTextAtDifferentPositionsAndSameTileObservationsSurvive() {
        var lines = [OCRLine(text: "Repeated", rect: rect)]
        ScreenshotOCR.mergeTile([OCRLine(text: "Repeated", rect: rect.offsetBy(dx: 0, dy: 30))], into: &lines)
        XCTAssertEqual(lines.count, 2)
        lines = []
        ScreenshotOCR.mergeTile([OCRLine(text: "One", rect: rect), OCRLine(text: "Two", rect: rect)], into: &lines)
        XCTAssertEqual(lines.count, 2)
    }

    func testTileSeamHandlesSplitAndWholeLineWithoutDroppingOrDuplicatingWords() {
        let fragments = [OCRLine(text: "HELLO", rect: CGRect(x: 20, y: 90, width: 45, height: 20), confidence: 0.95),
                         OCRLine(text: "WORLD", rect: CGRect(x: 75, y: 90, width: 45, height: 20), confidence: 0.95)]
        let whole = OCRLine(text: "HELLO WORLD", rect: rect, confidence: 1)
        var lines = fragments
        ScreenshotOCR.mergeTile([whole], into: &lines)
        XCTAssertEqual(lines.map(\.text), ["HELLO WORLD"])
        lines = [OCRLine(text: "HELLO WORLD", rect: rect, confidence: 0.5)]
        ScreenshotOCR.mergeTile(fragments, into: &lines)
        XCTAssertEqual(lines.map(\.text), ["HELLO WORLD"])
    }

    func testRefinementUsesTopLeftCropAndMapsPixelsBackToOriginalImage() throws {
        let original = OCRLine(text: "uncertain", rect: rect, confidence: 0.3)
        var calls = 0
        let result = try ScreenshotOCR.refine([original], in: image()) { input in
            calls += 1
            XCTAssertEqual(input.width, 232); XCTAssertEqual(input.height, 72)
            let color = try XCTUnwrap(NSBitmapImageRep(cgImage: input).colorAt(x: 116, y: 36)?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(color.redComponent, 0.9, "Must crop the white upper half, not the black lower half")
            return [OCRLine(text: "correct", rect: CGRect(x: 16, y: 16, width: 200, height: 40), confidence: 0.9)]
        }
        XCTAssertEqual(calls, 1); XCTAssertEqual(result[0].text, "correct")
        XCTAssertEqual(result[0].rect, rect); XCTAssertEqual(result[0].confidence, 0.9)
    }

    func testOptionalRetryKeepsOriginalOnErrorEmptyLowGainOrPartialResult() throws {
        let original = OCRLine(text: "full original line", rect: rect, confidence: 0.3)
        let input = try image()
        let candidates: [[OCRLine]] = [[],
            [OCRLine(text: "no improvement", rect: CGRect(x: 16, y: 16, width: 200, height: 40), confidence: 0.35)],
            [OCRLine(text: "word", rect: CGRect(x: 16, y: 16, width: 40, height: 40), confidence: 1)],
            [OCRLine(text: "neighbour", rect: CGRect(x: 16, y: 60, width: 200, height: 10), confidence: 1)]]
        for values in candidates {
            XCTAssertEqual(try ScreenshotOCR.refine([original], in: input) { _ in values }.map(\.text), [original.text])
        }
        XCTAssertEqual(try ScreenshotOCR.refine([original], in: input) { _ in throw NSError(domain: "test", code: 1) }.map(\.text), [original.text])
        XCTAssertThrowsError(try ScreenshotOCR.refine([original], in: input) { _ in throw CancellationError() }) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testRetryBudgetSkipsConfidentAndOversizedRegions() throws {
        let input = try image(height: 3200)
        var calls = 0
        let lines = (0..<30).map { OCRLine(text: "uncertain \($0)", rect: rect.offsetBy(dx: 0, dy: CGFloat($0) * 100), confidence: 0.3) }
        let result = try ScreenshotOCR.refine(lines, in: input) { _ in calls += 1; return [] }
        XCTAssertEqual(calls, 3); XCTAssertEqual(result.map(\.text), lines.map(\.text))
        calls = 0
        _ = try ScreenshotOCR.refine(lines, in: input, remainingRetries: 2) { _ in calls += 1; return [] }
        XCTAssertEqual(calls, 2, "A numeric retry must consume the same per-image retry budget")
        _ = try ScreenshotOCR.refine([OCRLine(text: "certain", rect: rect, confidence: 0.9)], in: input) { _ in
            XCTFail("Confident text needs no retry"); return []
        }
        _ = try ScreenshotOCR.refine([OCRLine(text: "large", rect: CGRect(x: 0, y: 0, width: 2000, height: 600), confidence: 0.3)],
                                    in: image(width: 2000, height: 600)) { _ in
            XCTFail("Enhanced regions must stay within the pixel budget"); return []
        }
    }

    func testMediumConfidenceOrdinaryTextDoesNotRetry() throws {
        let lines = [OCRLine(text: "Normal readable text", rect: rect, confidence: 0.5)]
        XCTAssertEqual(try ScreenshotOCR.refine(lines, in: image()) { _ in
            XCTFail("Medium confidence alone does not justify another request"); return []
        }.map(\.text), lines.map(\.text))
    }

    func testOverlappingRetryCropsShareOneRequestAndRestoreBothLines() throws {
        let lines = [OCRLine(text: "uncertain", rect: rect, confidence: 0.3),
                     OCRLine(text: "nearby", rect: rect.offsetBy(dx: 0, dy: -30), confidence: 0.5)]
        var calls = 0
        let result = try ScreenshotOCR.refine(lines, in: image()) { input in
            calls += 1; XCTAssertEqual(input.width, 232); XCTAssertEqual(input.height, 132)
            return [OCRLine(text: "correct first", rect: CGRect(x: 16, y: 76, width: 200, height: 40), confidence: 0.9),
                    OCRLine(text: "correct second", rect: CGRect(x: 16, y: 16, width: 200, height: 40), confidence: 0.9)]
        }
        XCTAssertEqual(calls, 1); XCTAssertEqual(result.map(\.text), ["correct first", "correct second"])
        XCTAssertEqual(result.map(\.rect), lines.map(\.rect))
    }

    func testSmallTextRecoveryAddsMissingLineWithoutDuplicatingExistingLine() throws {
        let original = OCRLine(text: "Existing line", rect: CGRect(x: 50, y: 50, width: 100, height: 10), confidence: 0.5)
        var calls = 0
        let result = try ScreenshotOCR.refine([original], in: image()) { input in
            calls += 1; XCTAssertEqual(input.width, 360); XCTAssertEqual(input.height, 140)
            return [OCRLine(text: "Existing line", rect: CGRect(x: 80, y: 60, width: 200, height: 20), confidence: 0.9),
                    OCRLine(text: "overlapping fragment", rect: CGRect(x: 240, y: 60, width: 100, height: 20), confidence: 0.8),
                    OCRLine(text: "Previously missed", rect: CGRect(x: 60, y: 110, width: 240, height: 20), confidence: 0.8),
                    OCRLine(text: "unreliable", rect: CGRect(x: 60, y: 0, width: 120, height: 20), confidence: 0.3)]
        }
        XCTAssertEqual(calls, 1); XCTAssertEqual(result.map(\.text), ["Existing line", "Previously missed"])
        XCTAssertEqual(result[1].rect, CGRect(x: 40, y: 75, width: 120, height: 10))
    }

    func testRetryMergingDoesNotJoinSeparateColumns() {
        let lines = [OCRLine(text: "Left", rect: CGRect(x: 10, y: 90, width: 40, height: 20), confidence: 0.3),
                     OCRLine(text: "Right", rect: CGRect(x: 140, y: 90, width: 40, height: 20), confidence: 0.3)]
        let regions = ScreenshotOCR.retryRegions(lines, imageSize: CGSize(width: 200, height: 160))
        XCTAssertEqual(regions.count, 2)
        XCTAssertTrue(regions.allSatisfy { $0.indices.count == 1 })
    }

    func testCancellationStopsBeforeAnotherRetry() async throws {
        let input = try image(), region = rect
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try ScreenshotOCR.refine([OCRLine(text: "uncertain", rect: region, confidence: 0.3)], in: input) { _ in
                XCTFail("Cancelled work must not invoke OCR"); return []
            }
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}
