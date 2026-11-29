import AppKit
import XCTest
@testable import WebContainer

final class RichClipboardTests: XCTestCase {
    func testWritesBothHTMLAndPlainTextToNamedPasteboard() throws {
        let board = NSPasteboard(name: NSPasteboard.Name("zbox.test.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        try RichClipboard.write(html: "<p><strong>正文</strong></p>", text: "正文", to: board)
        XCTAssertEqual(board.string(forType: .html), "<p><strong>正文</strong></p>")
        XCTAssertEqual(board.string(forType: .string), "正文")
    }
}
