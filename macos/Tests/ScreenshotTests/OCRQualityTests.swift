import XCTest
import AppKit
import CryptoKit
@testable import ScreenshotPlugin

final class OCRQualityTests: XCTestCase {
    struct Sample {
        let id: String
        let image: CGImage
        let expected: [String]
    }

    @MainActor private static func sample(_ id: String, _ texts: [String], size: CGFloat, dark: Bool = false,
                contrast: CGFloat = 1, tops: [CGFloat]? = nil, height: Int = 220) throws -> Sample {
        let context = try XCTUnwrap(CGContext(data: nil, width: 960, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let background: CGFloat = dark ? 0.10 : 1
        let foreground = dark ? background + 0.85 * contrast : 1 - contrast
        context.setFillColor(NSColor(white: background, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 960, height: height))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (index, text) in texts.enumerated() {
            let top = tops?[index] ?? (24 + CGFloat(index) * (size + 16))
            (text as NSString).draw(at: CGPoint(x: 24, y: CGFloat(height) - top - size * 1.3),
                                   withAttributes: [.font: NSFont.systemFont(ofSize: size),
                                                    .foregroundColor: NSColor(white: foreground, alpha: 1)])
        }
        return Sample(id: id, image: try XCTUnwrap(context.makeImage()), expected: texts)
    }

    @MainActor static func samples() throws -> [Sample] {
        let contents = [
            ("chinese", ["屏幕截图与文字识别", "保存原始内容 测试编号 67890"]),
            ("english", ["Capture text and preserve every detail.", "Order ID: AB-67890 / Total: 123.45"]),
            ("code", ["let result = items.filter { $0.count > 10 }", "https://example.com/path?q=OCR&lang=en"])
        ]
        var result: [Sample] = []
        for (name, texts) in contents {
            for size in [10, 13, 18, 26] {
                for dark in [false, true] {
                    result.append(try sample("\(name)-\(size)-\(dark ? "dark" : "light")", texts, size: CGFloat(size), dark: dark))
                }
            }
            result.append(try sample("\(name)-low-contrast", texts, size: 13, contrast: 0.25))
        }
        for size in [18, 36, 64] {
            for top in [1938, 2028] {
                result.append(try sample("boundary-\(size)-\(top)", ["FIRST 12345", "BOUNDARY 67890", "LAST 24680"],
                                         size: CGFloat(size), tops: [24, CGFloat(top), 4100], height: 4300))
            }
        }
        result.append(try sample("repeated-lines", Array(repeating: "Repeated text 12345", count: 5), size: 24,
                                 tops: [24, 1940, 1980, 2020, 4100], height: 4300))
        result.append(try sample("blank", [], size: 18))
        return result
    }

    @MainActor static func validationSamples() throws -> [Sample] {
        let contents: [(String, [String], [Int])] = [
            ("validation-chinese", ["请核对文件名称与保存位置", "本地识别不会上传截图 编号 57291"], [12, 16]),
            ("validation-english", ["Please check the filename before saving.", "Invoice 2026-047 Amount 72.80"], [11, 15]),
            ("validation-code", ["const total = price * count;", "https://docs.example.org/v2/start"], [11, 21])
        ]
        return try contents.flatMap { name, texts, sizes in
            try sizes.flatMap { size in
                try [false, true].map { dark in
                    try sample("\(name)-\(size)-\(dark ? "dark" : "light")", texts, size: CGFloat(size), dark: dark)
                }
            }
        }
    }

    static func normalized(_ value: String) -> String { String(value.filter { !$0.isWhitespace }) }

    @MainActor func testSmallTextPreflightLeavesDarkLargeAndBlankImagesAtNativeSize() throws {
        let text = ["Capture text and preserve every detail.", "Order ID: AB-67890 / Total: 123.45"]
        XCTAssertTrue(ScreenshotOCR.shouldEnlargeSmallText(try Self.sample("small", text, size: 10).image))
        XCTAssertFalse(ScreenshotOCR.shouldEnlargeSmallText(try Self.sample("dark", text, size: 10, dark: true).image))
        XCTAssertFalse(ScreenshotOCR.shouldEnlargeSmallText(try Self.sample("large", text, size: 26).image))
        XCTAssertFalse(ScreenshotOCR.shouldEnlargeSmallText(try Self.sample("blank", [], size: 10).image))
        XCTAssertFalse(ScreenshotOCR.shouldEnlargeSmallText(try Self.sample("oversized", text, size: 10, height: 2048).image))
    }

    @MainActor func testEnlargedFirstPassPreservesNativeCoordinatesAndBothSmallTextRows() throws {
        let sample = try Self.sample("small", ["Capture text and preserve every detail.", "Order ID: AB-67890 / Total: 123.45"], size: 10)
        let lines = try ScreenshotOCR.recognize(sample.image)
        XCTAssertEqual(lines.count, 2)
        XCTAssertLessThanOrEqual(Self.distance(Self.normalized(lines.map(\.text).joined()), Self.normalized(sample.expected.joined())), 1)
        let first = try XCTUnwrap(lines.first)
        XCTAssertEqual(first.rect.minX, 24, accuracy: 4)
        XCTAssertTrue((180...205).contains(first.rect.midY))
        XCTAssertLessThan(first.rect.height, 20)
        XCTAssertLessThan(first.rect.maxX, 250)
    }

    func testNumericCodeRoutingDoesNotForceChineseOrOrdinaryNumbersIntoEnglish() {
        XCTAssertTrue(ScreenshotOCR.isNumericCode("{\"value\":900719925474099312345}"))
        XCTAssertTrue(ScreenshotOCR.isNumericCode("｛\"value\"：900719925474099312345｝"))
        XCTAssertFalse(ScreenshotOCR.isNumericCode("{\"金额\":900719925474099312345}"))
        XCTAssertFalse(ScreenshotOCR.isNumericCode("{\"금액\":900719925474099312345}"))
        XCTAssertFalse(ScreenshotOCR.isNumericCode("{\"ﾃｽﾄ\":900719925474099312345}"))
        XCTAssertFalse(ScreenshotOCR.isNumericCode("Order ID: AB-67890 / Total: 123.45"))
        XCTAssertFalse(ScreenshotOCR.isNumericCode("https://example.com/123456789"))
        XCTAssertFalse(ScreenshotOCR.isNumericCode("{\"message\":\"hello\",\"count\":12}"))
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let left = Array(a), right = Array(b)
        var previous = Array(0...right.count)
        for (i, character) in left.enumerated() {
            var row = [i + 1] + Array(repeating: 0, count: right.count)
            for (j, other) in right.enumerated() {
                row[j + 1] = min(previous[j + 1] + 1, row[j] + 1, previous[j] + (character == other ? 0 : 1))
            }
            previous = row
        }
        return previous[right.count]
    }

    @MainActor func testSyntheticCorpus() throws {
        _ = NSApplication.shared
        let output = ProcessInfo.processInfo.environment["ZBOX_OCR_REPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let output { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
        var baseline: [[String: Any]] = []
        if let path = ProcessInfo.processInfo.environment["ZBOX_OCR_BASELINE"] {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            baseline = try XCTUnwrap(report["samples"] as? [[String: Any]])
        }
        var records: [[String: Any]] = []
        var totalErrors = 0, totalCharacters = 0, totalTime = 0.0
        let validation = ProcessInfo.processInfo.environment["ZBOX_OCR_VALIDATION"] == "1"
        let samples = try validation ? Self.validationSamples() : Self.samples()
        // Warm up Vision before measuring; image rendering and PNG encoding are outside the timer.
        _ = try ScreenshotOCR.recognize(samples[0].image)
        for sample in samples {
            let start = ProcessInfo.processInfo.systemUptime
            let lines = try ScreenshotOCR.recognize(sample.image)
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let actual = lines.map(\.text).joined(separator: "\n"), expected = sample.expected.joined(separator: "\n")
            let expectedCharacters = Self.normalized(expected)
            let errors = Self.distance(expectedCharacters, Self.normalized(actual))
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: sample.image).representation(using: .png, properties: [:]))
            let hash = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
            if !baseline.isEmpty {
                let previous = try XCTUnwrap(baseline.first { $0["id"] as? String == sample.id })
                XCTAssertEqual(previous["sha256"] as? String, hash, "Compare identical pixels: \(sample.id)")
                XCTAssertEqual(previous["expected"] as? String, expected)
                XCTAssertLessThanOrEqual(errors, try XCTUnwrap(previous["errors"] as? Int), sample.id)
                let previousLines = try XCTUnwrap(previous["actualLines"] as? Int)
                XCTAssertLessThanOrEqual(abs(lines.count - sample.expected.count), abs(previousLines - sample.expected.count), sample.id)
            }
            totalErrors += errors; totalCharacters += expectedCharacters.count; totalTime += elapsed
            records.append(["id": sample.id, "expected": expected, "actual": actual, "errors": errors,
                            "characters": expectedCharacters.count, "seconds": elapsed,
                            "expectedLines": sample.expected.count, "actualLines": lines.count,
                            "sha256": hash])
            if let output { try png.write(to: output.appendingPathComponent(sample.id + ".png")) }
            if sample.id == "blank" { XCTAssertTrue(lines.isEmpty) }
            print("OCR sample \(sample.id): \(errors)/\(expectedCharacters.count) errors, \(lines.count)/\(sample.expected.count) lines, \(String(format: "%.3f", elapsed))s")
        }
        let report: [String: Any] = ["corpus": validation ? "synthetic-validation-v1" : "synthetic-v1", "os": ProcessInfo.processInfo.operatingSystemVersionString,
                                     "samples": records, "errors": totalErrors, "characters": totalCharacters,
                                     "seconds": totalTime, "characterErrorRate": Double(totalErrors) / Double(totalCharacters)]
        if let output {
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent("report.json"))
        }
        print("OCR corpus: \(totalErrors)/\(totalCharacters) errors, \(String(format: "%.3f", totalTime))s")
        if !baseline.isEmpty { XCTAssertEqual(samples.count, baseline.count) }
        XCTAssertLessThan(Double(totalErrors) / Double(totalCharacters), 0.20)
    }

    func testCharacterDistanceCountsSubstitutionsInsertionsAndDeletions() {
        XCTAssertEqual(Self.distance("文字识别", "文字识别"), 0)
        XCTAssertEqual(Self.distance("文字识别", "文宇识"), 2)
        XCTAssertEqual(Self.distance("abc", "aXbc"), 1)
        XCTAssertEqual(Self.distance("", "abc"), 3)
    }
}
