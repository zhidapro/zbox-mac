import AppKit
import XCTest
@testable import ToolboxUI

final class SearchFieldTests: XCTestCase {
    @MainActor func testSearchAcceptsTypingAndComposition() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let field = SearchField(frame: .init(x: 20, y: 40, width: 270, height: 32))
        window.contentView?.addSubview(field)
        XCTAssertTrue(field.isEditable)
        XCTAssertTrue(field.isSelectable)
        window.makeFirstResponder(field)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("JSON", replacementRange: editor.selectedRange())
        XCTAssertEqual(field.stringValue, "JSON")
        editor.setMarkedText("sou", selectedRange: NSRange(location: 3, length: 0), replacementRange: editor.selectedRange())
        editor.insertText("搜索", replacementRange: editor.markedRange())
        XCTAssertEqual(field.stringValue, "JSON搜索")
    }
}
