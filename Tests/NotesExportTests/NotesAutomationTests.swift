import XCTest
import Foundation
import CSQLite
@testable import NotesExportCore

final class NotesAutomationTests: XCTestCase {
    func testArgumentsArePassedAsDataNotScriptSource() throws {
        let script = try NotesAutomation(source: "on readnote(x)\nreturn x\nend readnote")
        let value = "quotes \" and newline\n tell application \"Notes\" to quit"
        XCTAssertEqual(try script.call(value), value)
        XCTAssertNoThrow(try NotesAutomation())
        let structured = try NotesAutomation(source: "on readnote(x)\nreturn {x, {{\"attachment\", \"cid:sample\"}}, false}\nend readnote")
        let note = try structured.note(noteScriptID: "x-coredata://sample")
        XCTAssertEqual(note.html, "x-coredata://sample")
        XCTAssertEqual(note.attachments.first?.scriptID, "attachment")
        XCTAssertEqual(note.attachments.first?.contentID, "cid:sample")
        XCTAssertFalse(note.attachmentListIncomplete)
    }
    func testConstructsBoundStoreIdentity() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE Z_METADATA (Z_UUID TEXT); INSERT INTO Z_METADATA VALUES ('09FBEB4A-5B24-424E-814B-4AE8E757FB83');", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let uuid = try NotesScriptIdentity.storeUUID(snapshotURL: url)
        XCTAssertEqual(try NotesScriptIdentity.noteID(storeUUID: uuid, rowID: 4), "x-coredata://09FBEB4A-5B24-424E-814B-4AE8E757FB83/ICNote/p4")
        XCTAssertThrowsError(try NotesScriptIdentity.noteID(storeUUID: uuid, rowID: -1))
        XCTAssertEqual(try NotesScriptIdentity.attachmentRowID(scriptID: "x-coredata://09FBEB4A-5B24-424E-814B-4AE8E757FB83/ICAttachment/p12", storeUUID: uuid), 12)
        XCTAssertThrowsError(try NotesScriptIdentity.attachmentRowID(scriptID: "x-coredata://wrong/ICAttachment/p12", storeUUID: uuid))
    }
}
