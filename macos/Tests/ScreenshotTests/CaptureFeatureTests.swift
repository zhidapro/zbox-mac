import AppKit
import XCTest
@testable import ScreenshotPlugin

final class CaptureFeatureTests: XCTestCase {
    @MainActor func testOCRWindowRestoresAfterClosing() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let previous = ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"]
        setenv("TOOLBOX_WINDOW_STATE_DIRECTORY", directory.path, 1)
        defer {
            if let previous { setenv("TOOLBOX_WINDOW_STATE_DIRECTORY", previous, 1) }
            else { unsetenv("TOOLBOX_WINDOW_STATE_DIRECTORY") }
            try? FileManager.default.removeItem(at: directory)
        }
        let screen = try XCTUnwrap(NSScreen.main)
        let context = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = try XCTUnwrap(context.makeImage())
        let first = CaptureOCR(image: image); first.show(on: screen)
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "OCR 文字识别" && $0.isVisible })
        var desired = window.frame.offsetBy(dx: 20, dy: 20)
        desired.size.width += 30; desired.size.height += 20
        window.setFrame(desired, display: true); first.close()
        let second = CaptureOCR(image: image); second.show(on: screen)
        defer { second.close() }
        let reopened = try XCTUnwrap(NSApp.windows.first { $0.title == "OCR 文字识别" && $0.isVisible })
        XCTAssertEqual(reopened.frame, desired)
    }

    @MainActor func testHighlightOverlapsStayBrightAndExportMatchesUndo() throws {
        _ = NSApplication.shared
        let context = CGContext(data: nil, width: 200, height: 160, bitsPerComponent: 8, bytesPerRow: 800,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: 200, height: 160))
        let source = context.makeImage()!
        let editor = CaptureEditor(display: CapturedDisplay(screen: try XCTUnwrap(NSScreen.main), image: source, windows: []))
        editor.frame.size = CGSize(width: 200, height: 160); editor.selection = editor.bounds
        var style = AnnotationStyle.defaults(for: "highlight")
        editor.append(Annotation(tool: "highlight", start: CGPoint(x: 20, y: 20), end: CGPoint(x: 110, y: 110), style: style))
        style.highlightShape = "ellipse"
        editor.append(Annotation(tool: "highlight", start: CGPoint(x: 70, y: 50), end: CGPoint(x: 170, y: 150), style: style))
        func pixel(_ x: Int, _ y: Int) throws -> UInt8 {
            context.draw(try XCTUnwrap(editor.rendered()), in: CGRect(x: 0, y: 0, width: 200, height: 160))
            return context.data!.assumingMemoryBound(to: UInt8.self)[((159 - y) * 200 + x) * 4]
        }
        XCTAssertEqual(try pixel(50, 60), 255)
        XCTAssertEqual(try pixel(100, 90), 255, "Overlapping holes must not darken each other")
        XCTAssertEqual(try pixel(120, 100), 255)
        XCTAssertLessThan(try pixel(5, 5), 140)
        XCTAssertLessThan(try pixel(168, 148), 140, "The ellipse corner must remain dim")
        editor.undoAnnotation(); XCTAssertLessThan(try pixel(120, 100), 140)
        editor.redoAnnotation(); XCTAssertEqual(try pixel(120, 100), 255)
        editor.undoAnnotation(); editor.undoAnnotation(); XCTAssertEqual(try pixel(5, 5), 255)
    }
    @MainActor func testHighlightOnlyExposesEffectiveSettingsAndShiftWorks() throws {
        _ = NSApplication.shared
        let properties = ToolProperties(); properties.configure(tool: "highlight", style: .defaults(for: "highlight"))
        func controls(_ view: NSView) -> [NSControl] { ((view as? NSControl).map { [$0] } ?? []) + view.subviews.flatMap(controls) }
        let keys = Set(controls(properties).compactMap { $0.identifier?.rawValue })
        XCTAssertEqual(keys, ["opacity", "highlightShape"])
        let popup = try XCTUnwrap(controls(properties).first { $0.identifier?.rawValue == "highlightShape" } as? NSPopUpButton)
        var changed: AnnotationStyle?
        properties.onChange = { changed = $0 }
        popup.selectItem(at: 1); popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(changed?.highlightShape, "ellipse")
        let slider = try XCTUnwrap(controls(properties).first { $0.identifier?.rawValue == "opacity" } as? NSSlider)
        slider.doubleValue = 75; slider.sendAction(slider.action, to: slider.target)
        XCTAssertEqual(changed?.opacity, 0.75)
    }
    @MainActor func testOCRRecognizesChineseEnglishAndLongTileBoundariesWithoutDuplicates() throws {
        _ = NSApplication.shared
        let context = CGContext(data: nil, width: 800, height: 4200, bitsPerComponent: 8, bytesPerRow: 3200,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: 800, height: 4200))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (top, text) in [(40, "智达屏幕截图 中文识别"), (140, "SCREENSHOT OCR 12345"), (2025, "BOUNDARY ALPHA 67890"), (3940, "BOUNDARY BETA 24680"), (4100, "LAST LINE 13579")] {
            (text as NSString).draw(at: CGPoint(x: 30, y: 4200 - top - 44), withAttributes: [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black])
        }
        NSGraphicsContext.restoreGraphicsState()
        let lines = try ScreenshotOCR.recognize(context.makeImage()!)
        let text = lines.map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.contains("智达屏幕截图"), text)
        for token in ["12345", "67890", "24680", "13579"] { XCTAssertEqual(lines.filter { $0.text.contains(token) }.count, 1, text) }
        XCTAssertEqual(lines.count, 5, text)
        XCTAssertTrue(lines.first?.text.contains("智达") == true)
        XCTAssertTrue(lines.last?.text.contains("13579") == true)
    }
    @MainActor func testLargeOCRPreviewKeepsEveryActionInsideTheWindow() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let context = CGContext(data: nil, width: 1960, height: 4000, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let ocr = CaptureOCR(image: try XCTUnwrap(context.makeImage()))
        ocr.show(on: screen); defer { ocr.close() }
        let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "OCR 文字识别" })
        panel.layoutIfNeeded(); panel.contentView?.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(panel.frame.height, screen.visibleFrame.height)
        func buttons(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons) }
        let content = try XCTUnwrap(panel.contentView)
        let titles = ["全选", "合并换行", "重新识别", "关闭", "复制文字"]
        let actions = buttons(content).filter { titles.contains($0.title) }.sorted {
            $0.convert($0.bounds, to: content).minX < $1.convert($1.bounds, to: content).minX
        }
        XCTAssertEqual(actions.map(\.title), titles)
        for button in actions { XCTAssertTrue(content.bounds.contains(button.convert(button.bounds, to: content)), button.title) }
        let lastAction = try XCTUnwrap(actions.last)
        XCTAssertEqual(lastAction.convert(lastAction.bounds, to: content).maxX, content.bounds.maxX - 18, accuracy: 0.5)
    }
    @MainActor func testResultCloseCompletesCaptureWithoutRestoringOverlay() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        for action in ["ocr", "translate"] {
            let editor = CaptureEditor(display: CapturedDisplay(screen: screen, image: image, windows: []), stylesURL: nil)
            editor.selection = editor.bounds
            var visibility: [Bool] = [], completed: [String] = []
            editor.setSessionVisible = { visibility.append($0) }; editor.onResultClosed = { completed.append($0) }
            if action == "ocr" { editor.recognizeText() } else { editor.translateSelection() }
            XCTAssertEqual(visibility, [false])
            var exported = false; editor.onOutput = { _, _ in exported = true }
            editor.finish("copy"); XCTAssertFalse(exported)
            editor.ocr?.close(); editor.translation?.close()
            XCTAssertEqual(visibility, [false]); XCTAssertEqual(completed, [action])
            XCTAssertNil(editor.ocr); XCTAssertNil(editor.translation)
            editor.closeAuxiliaryPanels(); XCTAssertEqual(completed, [action])
        }
    }
    @MainActor func testOCRCommandWClosesFromWindowAndTextBeforeRecognitionCompletes() throws {
        _ = NSApplication.shared
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        for textFocus in [false, true] {
            let ocr = CaptureOCR(image: try XCTUnwrap(context.makeImage()))
            var closed = 0; ocr.onClose = { closed += 1 }; ocr.show(on: try XCTUnwrap(NSScreen.main))
            let panel = try XCTUnwrap(ocr.panel)
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
            if textFocus {
                let text = try XCTUnwrap(descendants(panel.contentView!).compactMap { $0 as? OCRTextView }.first)
                panel.makeFirstResponder(text); XCTAssertTrue(text.performKeyEquivalent(with: event))
            } else { XCTAssertTrue(panel.performKeyEquivalent(with: event)) }
            XCTAssertFalse(panel.isVisible); XCTAssertNil(ocr.panel); XCTAssertEqual(closed, 1)
            ocr.close(); XCTAssertEqual(closed, 1)
        }
    }
    func testOCRMergeAndSpatialDeduplication() {
        XCTAssertEqual(ScreenshotOCR.merged("Hello\nworld\n\n123"), "Hello world 123")
        XCTAssertEqual(ScreenshotOCR.merged("中文\n识别"), "中文识别")
        let a = OCRLine(text: "Repeated", rect: CGRect(x: 10, y: 50, width: 80, height: 20))
        XCTAssertTrue(ScreenshotOCR.isDuplicate(a, OCRLine(text: "Repeatcd", rect: a.rect.offsetBy(dx: 1, dy: 2))))
        XCTAssertFalse(ScreenshotOCR.isDuplicate(a, OCRLine(text: a.text, rect: a.rect.offsetBy(dx: 0, dy: 30))))
    }
}
