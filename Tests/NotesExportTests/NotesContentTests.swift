import XCTest
import Foundation
import CSQLite
@testable import NotesExportCore

final class NotesContentTests: XCTestCase {
    func testReadsUnicodeAndChecklistAttributes() throws {
        let compressed = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/xOSEWCQkhBi98hU+DB/wkYtXg5WIU6OdC1WLkZGAUYA5yzirB4AAAA="))
        let note = try NotesContent(compressed: compressed)
        XCTAssertEqual(note.text, "Hi 🐱")
        XCTAssertEqual(note.runs.count, 1)
        XCTAssertEqual(note.runs[0].length, 5)
        XCTAssertEqual(note.runs[0].paragraphStyle, 103)
        XCTAssertEqual(note.runs[0].checked, true)
        XCTAssertThrowsError(try NotesContent(compressed: compressed, maximumBytes: 4)) { XCTAssertEqual($0 as? NotesContentError, .tooLarge) }
        XCTAssertThrowsError(try NotesContent(compressed: compressed.dropLast()))
    }

    func testPublicFixtureWhenProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["ZBOX_NOTES_TEST_FIXTURE"] else { throw XCTSkip("External public fixture not supplied") }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT ZDATA FROM ZICNOTEDATA WHERE ZDATA IS NOT NULL", -1, &stmt, nil) == SQLITE_OK else {
            return XCTFail("Could not query fixture: \(String(cString: sqlite3_errmsg(db)))")
        }
        defer { sqlite3_finalize(stmt) }
        var decoded = 0, rejected = 0
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let bytes = sqlite3_column_blob(stmt, 0) else { continue }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
            do { _ = try NotesContent(compressed: data); decoded += 1 } catch { rejected += 1 }
        }
        XCTAssertGreaterThan(decoded, 0)
        print("Public fixture parsed: \(decoded); unsupported: \(rejected)")
    }
}
