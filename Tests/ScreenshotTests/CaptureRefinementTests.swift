import AppKit
import ToolboxCore
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class CaptureRefinementTests: XCTestCase {
    private func image() -> CGImage {
        let bytes: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 18, 52, 86, 255]
        return CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
    private func editor() throws -> CaptureEditor {
        _ = NSApplication.shared
        let editor = CaptureEditor(display: CapturedDisplay(screen: try XCTUnwrap(NSScreen.main), image: image(), windows: []), stylesURL: nil)
        editor.frame.size = CGSize(width: 800, height: 600); editor.selection = CGRect(x: 100, y: 100, width: 600, height: 400)
        return editor
    }
    private func key(_ character: String, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                        characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: character == "r" ? 15 : 4)!
    }
    func testSourceSamplingUsesSRGBAndFlippedRetinaCoordinates() throws {
        let source = image()
        XCTAssertEqual(CapturePixelColor.sample(source, at: CGPoint(x: 0.2, y: 0.8), in: CGSize(width: 1, height: 1))?.hex, "#FF0000")
        XCTAssertEqual(CapturePixelColor.sample(source, at: CGPoint(x: 0.8, y: 0.2), in: CGSize(width: 1, height: 1))?.rgb, "rgb(18, 52, 86)")
        XCTAssertEqual(CapturePixelColor.sample(source, at: CGPoint(x: 0, y: 0), in: CGSize(width: 2, height: 2))?.hex, "#0000FF")
        XCTAssertEqual(CapturePixelColor.sample(source, at: CGPoint(x: 2, y: 2), in: CGSize(width: 2, height: 2))?.hex, "#00FF00")
    }
    func testColorShortcutsCopyWithoutEndingCaptureAndDoNotInterceptText() throws {
        let editor = try editor(); var finished = false; editor.onOutput = { _, _ in finished = true }
        let prior = NSPasteboard.general.string(forType: .string)
        defer { NSPasteboard.general.clearContents(); if let prior { NSPasteboard.general.setString(prior, forType: .string) } }
        editor.updateSample(at: CGPoint(x: 600, y: 150)); editor.keyDown(with: key("r"))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "rgb(18, 52, 86)")
        editor.keyDown(with: key("h")); XCTAssertEqual(NSPasteboard.general.string(forType: .string), "#123456")
        XCTAssertFalse(finished); XCTAssertFalse(editor.selection.isEmpty)
        editor.chooseTool("text")
        editor.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 120, y: 400), modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        let text = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSTextView }.first)
        XCTAssertFalse(text.drawsBackground); XCTAssertTrue(text.isRichText)
        editor.keyDown(with: key("r")); XCTAssertEqual(NSPasteboard.general.string(forType: .string), "#123456")
        text.insertText("rh", replacementRange: NSRange(location: 0, length: 0)); XCTAssertEqual(text.string, "rh")
    }
    func testRoundPreviewTracksOutputPixelsAndZeroRestoresSquare() throws {
        let editor = try editor()
        // This synthetic 2 px image is displayed at 800 pt, so 1 px becomes 400 pt.
        try editor.effects.setRadius(1); editor.refreshEffects()
        let rect = CGRect(x: 100, y: 100, width: 600, height: 400)
        let path = editor.selectionPreviewPath(rect)
        XCTAssertFalse(path.contains(CGPoint(x: 101, y: 101))); XCTAssertTrue(path.contains(CGPoint(x: 400, y: 300)))
        try editor.effects.setRadius(0)
        XCTAssertTrue(editor.selectionPreviewPath(rect).contains(CGPoint(x: 101, y: 101)))
    }
    func testTextEffectColorsPersistIndependentlyAndOldStylesStillDecode() throws {
        var style = AnnotationStyle.defaults(for: "text")
        let old = try JSONEncoder().encode(style)
        let legacy = try JSONDecoder().decode(AnnotationStyle.self, from: old)
        XCTAssertEqual(legacy.textBackgroundColor.redComponent, 1); XCTAssertEqual(legacy.textStrokeColor.greenComponent, 1)
        style.textBackgroundColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        style.textStrokeColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        let saved = try JSONDecoder().decode(AnnotationStyle.self, from: JSONEncoder().encode(style))
        style.textStyle = "底色"; XCTAssertEqual(style.textAttributes[.backgroundColor] as? NSColor, saved.textBackgroundColor)
        style.textStyle = "描边"; XCTAssertEqual(style.textAttributes[.strokeColor] as? NSColor, saved.textStrokeColor)
        XCTAssertNil(style.textAttributes[.backgroundColor])
    }
}
