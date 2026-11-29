import AppKit
import ToolboxCore
import ToolboxUI
import XCTest

@MainActor
final class ReplyListTests: XCTestCase {
    func testLargeSettingsListCanReachLastPhraseAndReflectLibraryChanges() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try ReplyLibrary(root: root) { text, _ in text }
        library.phrases = (0..<1000).map { Phrase(group: "default", title: "Phrase \($0)", text: "Text") }
        try library.save()

        let list = NSStackView()
        library.render(list, results: library.matches(query: "", group: ""))
        let viewport = try XCTUnwrap(list.arrangedSubviews.last as? NSScrollView)
        let table = try XCTUnwrap(viewport.documentView as? NSTableView)
        XCTAssertEqual(table.numberOfRows, 1000)
        let last: NSView? = table.delegate?.tableView?(table, viewFor: table.tableColumns[0], row: 999) ?? nil
        XCTAssertEqual(last?.accessibilityLabel(), "Phrase 999")

        let external = try ReplyLibrary(root: root) { text, _ in text }
        external.phrases[999].title = "Updated phrase"; try external.save()
        try library.reload()
        let filtered = NSStackView()
        library.render(filtered, results: library.matches(query: "Updated", group: "default"))
        XCTAssertEqual(filtered.arrangedSubviews.last?.accessibilityLabel(), "Updated phrase")
    }
}
