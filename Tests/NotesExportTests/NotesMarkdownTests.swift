import XCTest
import Foundation
@testable import NotesExportCore

final class NotesMarkdownTests: XCTestCase {
    func testPreservesSingleAndBlankLinesInMarkdown() throws {
        let data = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/xNSllIUkn6+Zs2THQ0vFvZwgVi7ekAsrmdzVgNpLSYObgDHWxFuJQAAAA=="))
        let result = try NotesMarkdown.render(NotesContent(compressed: data))
        XCTAssertEqual(result.text, "第一行  \n第二行  \n\n末行")
        XCTAssertEqual(NotesMarkdown.plainText("第一行\n第二行\n\n末行"), "第一行  \n第二行  \n\n末行")
    }

    func testBoldTextWithTrailingSpaceRendersAsBold() throws {
        let data = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/xNSklIQEvBIzcnJV0jKz0lRKM8vyknRYuJg02LhYNVgBLJYAQJNTHAkAAAA"))
        XCTAssertEqual(try NotesMarkdown.render(NotesContent(compressed: data)).text, "Hello **bold** world")
    }

    func testAttachmentReferenceMustStayRelative() throws {
        let compressed = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/xPyFmCQchfidclPLs1NzSuxUni/f4+WGQd3khGXiiMU6GIhYECIq6A0KSczWa8gLx0AHRwvfk0AAAA="))
        let note = try NotesContent(compressed: compressed), id = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        let ok = try NotesMarkdown.render(note, attachments: [id: MarkdownAttachment(relativeComponents: ["附件", "a b.png"], isImage: true)])
        XCTAssertTrue(ok.text.contains("![附件](%E9%99%84%E4%BB%B6/a%20b.png)"))
        XCTAssertTrue(ok.issues.isEmpty)
        let unsafe = try NotesMarkdown.render(note, attachments: [id: MarkdownAttachment(relativeComponents: ["..", "outside"], isImage: false)])
        XCTAssertTrue(unsafe.issues.contains("Attachment requires resolution"))
    }
    func testChecklistAndUnicodeContent() throws {
        let compressed = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/xOSEWCQkhBi98hU+DB/wkYtXg5WIU6OdC1WLkZGAUYA5yzirB4AAAA="))
        let result = try NotesMarkdown.render(NotesContent(compressed: compressed))
        XCTAssertEqual(result.text, "- [x] Hi 🐱")
        XCTAssertTrue(result.issues.isEmpty)
    }
}
