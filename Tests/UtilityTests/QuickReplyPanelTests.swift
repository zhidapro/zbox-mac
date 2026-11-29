import AppKit
import ToolboxCore
import ToolboxUI
import XCTest
@testable import UtilityPlugin

final class QuickReplyPanelTests: XCTestCase {
    @MainActor func testNumberKeyPassesThroughDuringInputMethodComposition() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = UtilityApp()
        app.id = "official.reply"
        let library = try ReplyLibrary(root: root) { _, english in english }
        library.phrases = [Phrase(group: "default", title: "Ninja", text: "Hello")]
        app.replies = library
        app.createWindow()
        defer { app.window?.delegate = nil; app.window?.close() }
        app.render()
        let window = try XCTUnwrap(app.window)
        let panel = try XCTUnwrap(app.replyPanel)
        window.makeKeyAndOrderFront(nil)
        panel.focusSearch()
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: editor.selectedRange())
        XCTAssertTrue(editor.hasMarkedText())
        let number = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, characters: "1",
                                                    charactersIgnoringModifiers: "1", isARepeat: false, keyCode: 18))
        XCTAssertFalse(panel.handleKey(number))
        editor.unmarkText()
        XCTAssertTrue(panel.handleKey(number))
        panel.cancelPendingPaste()
    }
}
