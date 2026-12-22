import AppKit
import XCTest
import ToolboxUI
@testable import ScreenshotPlugin

final class LongCaptureTests: XCTestCase {
    private lazy var generatedFrames = Result { () throws -> URL in
        let generator = try XCTUnwrap(Bundle.module.url(forResource: "generate_long_capture", withExtension: "py"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("zbox-long-capture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", generator.path, directory.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "Could not generate long capture fixtures")
        return directory
    }

    private func generatedFrame(_ group: String, _ name: String) throws -> CGImage {
        let path = try generatedFrames.get().appendingPathComponent(group).appendingPathComponent(name + ".png")
        let data = try Data(contentsOf: path)
        return try XCTUnwrap(NSBitmapImageRep(data: data)?.cgImage)
    }

    private func page() -> CGImage {
        let width = 800, height = 2000
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        // Short text-like lines separated by large white spaces, as in a chat or document.
        for (line, top) in [174, 193, 367, 589, 611, 794, 983, 1193, 1411, 1637].enumerated() {
            for y in top..<(top + 3) {
                for x in 80..<(130 + (line * 37) % 180) where (x + line * 3) % 11 < 7 {
                    let index = (y * width + x) * 4
                    for c in 0..<3 { bytes[index + c] = UInt8(30 + line * 9) }
                }
            }
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
    func testColumnMovementRequiresTwoChangedRows() throws {
        let width = 128, height = 100
        func frame(_ rows: [Int], gray: UInt8 = 0) throws -> CGImage {
            var bytes = [UInt8](repeating: 255, count: width * height * 4)
            for row in rows {
                for x in 32..<48 {
                    let offset = (row * width + x) * 4
                    for channel in 0..<3 { bytes[offset + channel] = gray }
                }
            }
            let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
            return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                         bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        }
        let baseline = try frame([])
        let stitcher = try XCTUnwrap(ScrollStitcher(baseline))
        XCTAssertEqual(stitcher.append(try frame([17])), .unchanged)
        XCTAssertEqual(stitcher.append(try frame([31, 33], gray: 251)), .unmatched)
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(baseline))
    }
    private func pixels(_ image: CGImage) -> Data {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: context.data!, count: image.width * image.height * 4)
    }
    func testSparseTextScrollRetainsExactPixels() throws {
        let source = page()
        func frame(_ y: Int) -> CGImage { source.cropping(to: CGRect(x: 0, y: y, width: 800, height: 700))! }
        let stitcher = try XCTUnwrap(ScrollStitcher(frame(0)))
        for (old, next) in [(0, 120), (120, 237), (237, 401), (401, 520)] {
            XCTAssertEqual(stitcher.append(frame(next)), .added(next - old))
            XCTAssertEqual(stitcher.append(frame(next)), .unchanged)
        }
        XCTAssertEqual(stitcher.append(frame(401)), .reverse)
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(source.cropping(to: CGRect(x: 0, y: 0, width: 800, height: 1220))!))
    }
    func testStickyNavigationAboveSparseFooterDoesNotInterruptCapture() throws {
        // Synthetic viewports with a fixed header and sparse content. Scroll offset: 146 pixels.
        let before = try generatedFrame("long-capture-footer", "before")
        let after = try generatedFrame("long-capture-footer", "after")
        let stitcher = try XCTUnwrap(ScrollStitcher(before))
        XCTAssertEqual(stitcher.append(after), .added(146))
        XCTAssertEqual(stitcher.append(before), .reverse)
        let output = try XCTUnwrap(stitcher.image())
        XCTAssertEqual(output.height, before.height + 146)
        XCTAssertEqual(pixels(try XCTUnwrap(output.cropping(to: CGRect(x: 0, y: before.height, width: before.width, height: 146)))),
                       pixels(try XCTUnwrap(after.cropping(to: CGRect(x: 0, y: after.height - 146, width: after.width, height: 146)))))
    }
    func testContentThatAppearsAfterScrollingIsCompleteAcrossTheSeam() throws {
        let source = texturedPage()
        func frame(_ y: Int) -> CGImage { source.cropping(to: CGRect(x: 0, y: y, width: 400, height: 500))! }
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 400, height: 500, bitsPerComponent: 8, bytesPerRow: 1600,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.draw(frame(0), in: CGRect(x: 0, y: 0, width: 400, height: 500))
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 400, height: 20))
        let stitcher = try XCTUnwrap(ScrollStitcher(try XCTUnwrap(canvas.makeImage())))
        XCTAssertNotNil(stitcher.preview())
        XCTAssertEqual(stitcher.append(frame(120), settledAfterWheel: true), .added(120))
        let expected = try XCTUnwrap(source.cropping(to: CGRect(x: 0, y: 0, width: 400, height: 620)))
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(expected))
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.preview())), pixels(expected))
    }
    func testRepeatedCardsWithDistinctLabelsResolveScrollDirection() throws {
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 256, height: 1200, bitsPerComponent: 8, bytesPerRow: 1024,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 256, height: 1200))
        canvas.setFillColor(CGColor(gray: 0.2, alpha: 1))
        for row in 0..<15 {
            for x in stride(from: 12, to: 240, by: 10) {
                canvas.fill(CGRect(x: x, y: row * 80 + 12, width: 5, height: 10))
            }
            canvas.fill(CGRect(x: 18 + row * 19 % 170, y: row * 80 + 35, width: 15, height: 12))
        }
        let page = try XCTUnwrap(canvas.makeImage())
        let first = try XCTUnwrap(page.cropping(to: CGRect(x: 0, y: 0, width: 256, height: 600)))
        for offset in [120, 160] {
            let next = try XCTUnwrap(page.cropping(to: CGRect(x: 0, y: offset, width: 256, height: 600)))
            let stitcher = try XCTUnwrap(ScrollStitcher(first))
            XCTAssertEqual(stitcher.append(next), .added(offset))
            XCTAssertEqual(stitcher.append(next), .unchanged)
            XCTAssertEqual(stitcher.append(first), .reverse)
            XCTAssertEqual(stitcher.height, 600 + offset)
        }
    }

    func testPixelBudgetKeepsLastCompleteStrip() throws {
        let source = page()
        func frame(_ y: Int) -> CGImage { source.cropping(to: CGRect(x: 0, y: y, width: 800, height: 700))! }
        XCTAssertNil(ScrollStitcher(frame(0), pixelBudget: 799 * 700))
        let stitcher = try XCTUnwrap(ScrollStitcher(frame(0), pixelBudget: 800 * 820))
        XCTAssertNotNil(stitcher.preview())
        XCTAssertEqual(stitcher.append(frame(120)), .added(120))
        let before = pixels(try XCTUnwrap(stitcher.preview()))
        XCTAssertEqual(stitcher.append(frame(237)), .limitReached)
        XCTAssertEqual(stitcher.height, 820)
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.preview())), before)
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(source.cropping(to: CGRect(x: 0, y: 0, width: 800, height: 820))!))
    }
    private func releaseFrame(_ name: String, width: Int = 400, height: Int = 700) throws -> CGImage {
        let frame = try generatedFrame("long-capture-releases", name)
        return try XCTUnwrap(frame.cropping(to: CGRect(x: 0, y: 0, width: width, height: height)))
    }
    func testSimilarReleaseDownloadListsDoNotAppendAnEarlierSectionAgain() throws {
        let before = try releaseFrame("before"), after = try releaseFrame("after")
        let stitcher = try XCTUnwrap(ScrollStitcher(before))
        XCTAssertEqual(stitcher.append(after), .added(65), "A repeated release section must not turn a 65 px scroll into 520 px")
        XCTAssertEqual(stitcher.height, 765)
        XCTAssertEqual(stitcher.append(after), .unchanged)
        let output = try XCTUnwrap(stitcher.image())
        XCTAssertEqual(pixels(try XCTUnwrap(output.cropping(to: CGRect(x: 0, y: 0, width: 400, height: 700)))), pixels(before))
        XCTAssertEqual(pixels(try XCTUnwrap(output.cropping(to: CGRect(x: 0, y: 700, width: 400, height: 65)))),
                       pixels(try XCTUnwrap(after.cropping(to: CGRect(x: 0, y: 635, width: 400, height: 65)))))
    }
    func testRepeatedReleaseSectionsAtDifferentSelectionSizesUseTheRealOverlap() throws {
        for (prefix, width, height) in [("", 400, 1100), ("second-", 400, 700), ("second-", 1000, 1100)] {
            let before = try releaseFrame(prefix + "before", width: width, height: height)
            let after = try releaseFrame(prefix + "after", width: width, height: height)
            let stitcher = try XCTUnwrap(ScrollStitcher(before))
            XCTAssertEqual(stitcher.append(after), .added(65), "\(prefix) \(width) × \(height)")
            XCTAssertEqual(stitcher.height, height + 65)
            XCTAssertEqual(stitcher.append(before), .reverse)
            XCTAssertEqual(stitcher.height, height + 65)
        }
    }
    func testStationaryRetinaReleasePageRepaintDoesNotRepeatAWholeRelease() throws {
        let source = try releaseFrame("retina-stationary", width: 2443, height: 2300)
        let context = try XCTUnwrap(CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8,
                                             bytesPerRow: source.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        // Subtle text repaint, with no scrolling. The old matcher appended the next
        // similar release at +920 px because it never considered a zero offset.
        for index in stride(from: 0, to: source.width * source.height * 4, by: 4) {
            for channel in 0..<3 where bytes[index + channel] < 230 { bytes[index + channel] += 4 }
        }
        let repaint = try XCTUnwrap(context.makeImage())
        let stitcher = try XCTUnwrap(ScrollStitcher(source))
        for frame in [repaint, source, repaint, source] {
            XCTAssertEqual(stitcher.append(frame), .unchanged)
            XCTAssertEqual(stitcher.height, 2300)
        }
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(source))
    }
    func testFastRetinaReleaseScrollDoesNotMatchTheWrongVersion() throws {
        let before = try releaseFrame("retina-fast-before", width: 1000, height: 1400)
        let after = try releaseFrame("retina-fast-after", width: 1000, height: 1400)
        let stitcher = try XCTUnwrap(ScrollStitcher(before))
        // A large scroll leaves 167 pixels of overlap among repeated sections.
        XCTAssertEqual(stitcher.append(after), .added(1233))
        XCTAssertEqual(stitcher.height, 2633)
        let output = try XCTUnwrap(stitcher.image())
        XCTAssertEqual(pixels(try XCTUnwrap(output.cropping(to: CGRect(x: 0, y: 0, width: 1000, height: 1400)))), pixels(before))
        XCTAssertEqual(pixels(try XCTUnwrap(output.cropping(to: CGRect(x: 0, y: 1400, width: 1000, height: 1233)))),
                       pixels(try XCTUnwrap(after.cropping(to: CGRect(x: 0, y: 167, width: 1000, height: 1233)))))
        if ProcessInfo.processInfo.environment["ZBOX_CAPTURE_BENCHMARK"] == "1" {
            var samples = [Double]()
            for _ in 0..<15 {
                let capture = try XCTUnwrap(ScrollStitcher(before))
                let start = ProcessInfo.processInfo.systemUptime
                let result = capture.append(after)
                samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                XCTAssertEqual(result, .added(1233))
            }
            samples.sort()
            print("CAPTURE_PERF scroll=1000x1400 shift=1233 n=15 medianMS=\(samples[7]) p95MS=\(samples[14])")
        }
    }
    func testFastScrollWithOnlyOneSeventhOverlapPreservesPixels() throws {
        let source = page()
        let first = source.cropping(to: CGRect(x: 0, y: 0, width: 800, height: 700))!
        let next = source.cropping(to: CGRect(x: 0, y: 600, width: 800, height: 700))!
        let stitcher = try XCTUnwrap(ScrollStitcher(first))
        XCTAssertEqual(stitcher.append(next), .added(600))
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(source.cropping(to: CGRect(x: 0, y: 0, width: 800, height: 1300))!))
    }
    private func texturedPage(width: Int = 400, height: Int = 1800) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let value = UInt8((y * 37 + x * 17 + (y / 7) * (x / 9) * 13) % 220)
                for c in 0..<3 { bytes[(y * width + x) * 4 + c] = value }
            }
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
    func testStableSidebarAndLocalizedAnimationDoNotRejectScroll() throws {
        let source = texturedPage()
        func frame(_ offset: Int) -> CGImage {
            let crop = source.cropping(to: CGRect(x: 0, y: offset, width: 400, height: 500))!
            // Materialize through a context first, since cropped providers may retain the original stride.
            let context = CGContext(data: nil, width: 400, height: 500, bitsPerComponent: 8, bytesPerRow: 1600,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(crop, in: CGRect(x: 0, y: 0, width: 400, height: 500))
            var bytes = Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 400 * 500 * 4))
            for y in 0..<500 {
                for x in 0..<120 { for c in 0..<3 { bytes[(y * 400 + x) * 4 + c] = UInt8((y * 11 + x * 7) % 240) } }
            }
            for y in 200..<240 { for x in 220..<260 { for c in 0..<3 { bytes[(y * 400 + x) * 4 + c] = UInt8(offset % 200) } } }
            return CGImage(width: 400, height: 500, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 1600,
                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
        let stitcher = try XCTUnwrap(ScrollStitcher(frame(0)))
        XCTAssertEqual(stitcher.append(frame(120)), .added(120))
        XCTAssertEqual(stitcher.append(frame(240)), .added(120))
        XCTAssertEqual(stitcher.height, 740)
        XCTAssertEqual(stitcher.append(frame(120)), .reverse)
        XCTAssertEqual(stitcher.height, 740)
    }
    func testUnrelatedAndAmbiguousFramesNeverCorruptResult() throws {
        let source = texturedPage()
        let first = source.cropping(to: CGRect(x: 0, y: 0, width: 400, height: 500))!
        let stitcher = try XCTUnwrap(ScrollStitcher(first))
        XCTAssertEqual(stitcher.append(source.cropping(to: CGRect(x: 0, y: 900, width: 400, height: 500))!), .unmatched)
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(first))
        XCTAssertEqual(stitcher.append(source.cropping(to: CGRect(x: 0, y: 100, width: 400, height: 500))!), .added(100))
    }
    func testStationaryRepeatedRowsWithChangingIndicatorDoNotAppend() throws {
        let width = 400, height = 500
        func frame(_ phase: Int) -> CGImage {
            var bytes = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    // A repeated list at its scroll limit; only a small indicator changes.
                    let row = y % 80
                    var value = row >= 20 && row < 32 && x >= 40 && x < 280 && x % 13 < 8 ? 40 : 255
                    if (350..<370).contains(x) && (460..<480).contains(y) { value = phase }
                    for c in 0..<3 { bytes[(y * width + x) * 4 + c] = UInt8(value) }
                }
            }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
        let first = frame(30), stitcher = try XCTUnwrap(ScrollStitcher(first))
        for phase in [150, 70, 200] {
            let result = stitcher.append(frame(phase))
            if case .added(let amount) = result { XCTFail("Stationary content appended \(amount) duplicate rows") }
            XCTAssertEqual(stitcher.height, height)
        }
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(first))
    }
    func testStationaryTextRepaintDoesNotAppendDuplicateRows() throws {
        let source = page().cropping(to: CGRect(x: 0, y: 0, width: 800, height: 700))!
        let first = try XCTUnwrap(ScrollStitcher(source))
        for brightness in [5, 8, 12] {
            var bytes = Array(source.dataProvider!.data! as Data)
            for i in stride(from: 0, to: bytes.count, by: 4) {
                for c in 0..<3 where bytes[i + c] < 240 { bytes[i + c] += UInt8(brightness) }
            }
            let image = try XCTUnwrap(CGImage(width: source.width, height: source.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                             bytesPerRow: source.bytesPerRow, space: source.colorSpace!, bitmapInfo: source.bitmapInfo,
                                             provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let result = first.append(image)
            if case .added(let amount) = result { XCTFail("Stationary repainted text appended \(amount) duplicate rows") }
            XCTAssertEqual(first.height, source.height)
        }
    }
    func testCaptureCanGrowBeyondThirtyThousandPixels() throws {
        let source = texturedPage(width: 64, height: 31000)
        func frame(_ y: Int) -> CGImage { source.cropping(to: CGRect(x: 0, y: y, width: 64, height: 400))! }
        let stitcher = try XCTUnwrap(ScrollStitcher(frame(0)))
        for y in stride(from: 300, through: 30600, by: 300) {
            XCTAssertEqual(stitcher.append(frame(y)), .added(300))
            let preview = try XCTUnwrap(stitcher.preview())
            XCTAssertLessThanOrEqual(preview.height, 8192)
            if y == 300 {
                XCTAssertEqual(pixels(preview), pixels(source.cropping(to: CGRect(x: 0, y: 0, width: 64, height: 700))!))
            }
        }
        XCTAssertEqual(stitcher.height, 31000)
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(source))
        let thumbnail = try XCTUnwrap(stitcher.preview())
        let fromStrips = try XCTUnwrap(stitcher.image(maxWidth: thumbnail.width))
        XCTAssertEqual(pixels(thumbnail), pixels(fromStrips))
    }
    @MainActor func testLongCaptureActionsHaveUniformSizeAndNoHelpButton() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let editor = CaptureEditor(display: CapturedDisplay(screen: screen, image: page(), windows: []))
        editor.frame.size = CGSize(width: 800, height: 2000)
        editor.selection = CGRect(x: 40, y: 200, width: 600, height: 700)
        let capture = LongCapture(editor: editor)
        capture.start(); defer { capture.close() }
        XCTAssertEqual(capture.testingState["previewWidth"], capture.testingState["previewViewportWidth"])
        XCTAssertGreaterThan(Double(capture.testingState["previewWidth"] ?? "0") ?? 0, 188)
        let panel = try XCTUnwrap(NSApp.windows.first { window in
            @MainActor func containsTitle(_ view: NSView) -> Bool {
                (view as? NSTextField)?.stringValue == "长截图" || view.subviews.contains(where: containsTitle)
            }
            return window.isVisible && window.contentView.map(containsTitle) == true
        })
        panel.layoutIfNeeded(); panel.contentView?.layoutSubtreeIfNeeded()
        let content = try XCTUnwrap(panel.contentView)
        @MainActor func buttons(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons) }
        @MainActor func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        XCTAssertTrue(scrolls(content).allSatisfy { !$0.hasVerticalScroller && !$0.hasHorizontalScroller })
        XCTAssertTrue(buttons(content).isEmpty, "Preview must not contain action buttons")
        let toolbar = try XCTUnwrap(NSApp.windows.first { $0.identifier?.rawValue == "capture.long-toolbar" && $0.isVisible })
        toolbar.layoutIfNeeded(); toolbar.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(toolbar.frame.maxY, screen.frame.minY + editor.selection.minY - 10, accuracy: 0.5)
        XCTAssertTrue(screen.frame.contains(toolbar.frame))
        let toolbarContent = try XCTUnwrap(toolbar.contentView)
        let actions = buttons(toolbarContent)
        XCTAssertEqual(actions.map(\.title), ["自动滚轮", "文字识别", "截图翻译", "返回标注", "保存截图", "完成并复制"])
        let glyphs = actions.compactMap { $0 as? ActionButton }.map(\.glyph)
        XCTAssertEqual(glyphs, ["capture-scroll", "ocr", "capture-translate", "back", "download", "copy"])
        XCTAssertTrue(actions.allSatisfy { ($0 as? ActionButton)?.iconOnly == true })
        let size = try XCTUnwrap(actions.first).frame.size
        for button in actions {
            XCTAssertEqual(button.frame.size, size, button.title)
            XCTAssertTrue(toolbarContent.bounds.contains(button.convert(button.bounds, to: toolbarContent)), button.title)
        }
        editor.english = true; capture.updateContext()
        XCTAssertEqual(actions.map(\.title), ["Auto scroll", "Recognize text", "Translate", "Back to annotation", "Save capture", "Copy and finish"])
        capture.setControlsVisible(false); XCTAssertFalse(panel.isVisible); XCTAssertFalse(toolbar.isVisible)
        capture.setControlsVisible(true); XCTAssertTrue(panel.isVisible); XCTAssertTrue(toolbar.isVisible)
        if let path = ProcessInfo.processInfo.environment["ZBOX_SCREENSHOT_REVIEW_DIR"] {
            let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds)); content.cacheDisplay(in: content.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent("long-capture-controls.png"))
        }
    }
}
