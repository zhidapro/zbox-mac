import AppKit
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class CaptureEditingFeedbackTests: XCTestCase {
    private func editor() throws -> CaptureEditor {
        _ = NSApplication.shared
        let context = try XCTUnwrap(CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let editor = CaptureEditor(display: CapturedDisplay(screen: try XCTUnwrap(NSScreen.main), image: try XCTUnwrap(context.makeImage()), windows: []), stylesURL: nil)
        editor.frame.size = CGSize(width: 800, height: 600); editor.selection = CGRect(x: 10, y: 10, width: 780, height: 580)
        editor.chooseTool("text"); return editor
    }
    private func click(_ editor: CaptureEditor, _ point: CGPoint) {
        editor.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    }
    private func type(_ value: String, into text: NSTextView, editor: CaptureEditor) {
        text.string = value; editor.textDidChange(Notification(name: NSText.didChangeNotification, object: text))
    }
    func testTextWidthGrowsShrinksAndRightClickStartsIndependentMark() throws {
        let editor = try editor(); click(editor, CGPoint(x: 80, y: 400))
        let text = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSTextView }.first)
        type("文字 Ab", into: text, editor: editor)
        let short = text.frame
        XCTAssertLessThan(short.width, 150); XCTAssertGreaterThan(short.width, 40)
        type("文字 Ab more characters", into: text, editor: editor); XCTAssertGreaterThan(text.frame.width, short.width)
        type("文字 Ab", into: text, editor: editor); XCTAssertEqual(text.frame.width, short.width, accuracy: 1)
        let next = CGPoint(x: text.frame.maxX + 1, y: text.frame.midY)
        // Hit testing must no longer let the first text editor cover this empty area.
        XCTAssertFalse(text.frame.contains(next))
        click(editor, next)
        let second = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSTextView }.first)
        XCTAssertFalse(text === second); XCTAssertEqual(editor.annotations.map(\.text), ["文字 Ab"])
        XCTAssertEqual(second.frame.minX, next.x)
        type("Second", into: second, editor: editor); editor.commitText()
        XCTAssertEqual(editor.annotations.map(\.text), ["文字 Ab", "Second"])
    }
    func testMultilineAndTrailingSpacesStayInsideSelection() throws {
        let editor = try editor(); click(editor, CGPoint(x: 600, y: 400))
        let text = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSTextView }.first)
        type("Ab", into: text, editor: editor); let width = text.frame.width
        type("Ab  ", into: text, editor: editor); XCTAssertGreaterThan(text.frame.width, width)
        type("第一行\nSecond line\n", into: text, editor: editor)
        XCTAssertGreaterThan(text.frame.height, 60); XCTAssertLessThanOrEqual(text.frame.maxX, editor.selection.maxX)
        type(String(repeating: "Long 文字 ", count: 12), into: text, editor: editor)
        XCTAssertTrue(editor.selection.contains(text.frame)); XCTAssertGreaterThan(text.frame.height, 100)
        type("A", into: text, editor: editor); XCTAssertLessThan(text.frame.width, 30)
    }
    func testSavedFolderSurvivesNewSessionAndOtherPreferenceChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let chosen = root.appendingPathComponent("chosen"), fallback = root.appendingPathComponent("configured")
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("preferences.json")
        let preferences = CaptureEffectsState(preferencesURL: file)
        XCTAssertEqual(try preferences.preferredSaveDirectory(fallback: fallback.path).path, fallback.path)
        try preferences.rememberSavedFile(chosen.appendingPathComponent("screenshot.png"))
        try preferences.setRadius(37); try preferences.setBackground(false)
        let restored = CaptureEffectsState(preferencesURL: file)
        XCTAssertEqual(try restored.preferredSaveDirectory(fallback: fallback.path).path, chosen.path)
        XCTAssertEqual(restored.radiusOverride, 37)
        try FileManager.default.removeItem(at: chosen)
        XCTAssertEqual(try restored.preferredSaveDirectory(fallback: fallback.path).path, fallback.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: chosen.path))
    }
    func testColorFeedbackKeepsFocusRestartsTwoSecondTimerAndCloses() async throws {
        _ = NSApplication.shared
        let parent = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false; parent.makeKeyAndOrderFront(nil)
        let feedback = CaptureCopyFeedback()
        defer { feedback.hide(); parent.close() }
        let key = NSApp.keyWindow
        let firstSelection = CGRect(x: 40, y: 60, width: 360, height: 240)
        feedback.show("#123456", english: false, relativeTo: parent, centeredIn: firstSelection)
        XCTAssertTrue(feedback.isVisible); XCTAssertTrue(NSApp.keyWindow === key)
        let firstPanel = try XCTUnwrap(NSApp.windows.first { $0.identifier?.rawValue == "capture-color-feedback" && $0.isVisible })
        let firstRect = parent.convertToScreen(firstSelection)
        XCTAssertEqual(firstPanel.frame.midX, firstRect.midX, accuracy: 1)
        XCTAssertEqual(firstPanel.frame.midY, firstRect.midY, accuracy: 1)
        try await Task.sleep(for: .milliseconds(1200))
        let secondSelection = CGRect(x: 460, y: 320, width: 260, height: 180)
        feedback.show("rgb(18, 52, 86)", english: true, relativeTo: parent, centeredIn: secondSelection)
        let secondPanel = try XCTUnwrap(NSApp.windows.first { $0.identifier?.rawValue == "capture-color-feedback" && $0.isVisible })
        let secondRect = parent.convertToScreen(secondSelection)
        XCTAssertEqual(secondPanel.frame.midX, secondRect.midX, accuracy: 1)
        XCTAssertEqual(secondPanel.frame.midY, secondRect.midY, accuracy: 1)
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertTrue(feedback.isVisible, "Previous copy's timer must not close the new notice")
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertFalse(feedback.isVisible)
    }
}
