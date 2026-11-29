import XCTest
import Foundation
import CSQLite
@testable import NotesExportCore

final class NotesStoreTests: XCTestCase {
    func testPublicStoreWhenProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["ZBOX_NOTES_TEST_FIXTURE"] else { throw XCTSkip("External public fixture not supplied") }
        let store = try NotesStore(snapshotURL: URL(fileURLWithPath: path))
        XCTAssertFalse(store.notes.isEmpty)
        print("Public fixture note rows: \(store.notes.count)")
    }

    func testListsActiveNotesIncludesLockedAndRejectsDuplicateContent() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER, Z_NAME TEXT);
        INSERT INTO Z_PRIMARYKEY VALUES (42,'ICNote'),(51,'ICFolder'),(76,'ICAccount');
        CREATE TABLE ZICCLOUDSYNCINGOBJECT (Z_PK INTEGER, Z_ENT INTEGER, ZIDENTIFIER TEXT, ZTITLE1 TEXT, ZFOLDER INTEGER, ZISPASSWORDPROTECTED INTEGER, ZMARKEDFORDELETION INTEGER, ZCREATIONDATE3 REAL, ZMODIFICATIONDATE1 REAL);
        CREATE TABLE ZICNOTEDATA (Z_PK INTEGER, ZNOTE INTEGER, ZDATA BLOB);
        INSERT INTO ZICCLOUDSYNCINGOBJECT VALUES (1,42,'note-1','A',22,0,0,100,200),(2,42,'note-2','Locked',22,1,0,0,0),(3,42,'deleted','D',22,0,1,0,0);
        INSERT INTO ZICNOTEDATA VALUES (1,1,X'0102');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let notes = try NotesStore(snapshotURL: url).notes
        XCTAssertEqual(notes.count, 2)
        XCTAssertEqual(notes[0].identifier, "note-1")
        XCTAssertEqual(notes[0].compressedContent, Data([1, 2]))
        XCTAssertEqual(notes[0].created, Date(timeIntervalSinceReferenceDate: 100))
        XCTAssertTrue(notes[1].locked)
        XCTAssertNil(notes[1].compressedContent)
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO ZICNOTEDATA VALUES (2,1,X'03')", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertThrowsError(try NotesStore(snapshotURL: url)) { XCTAssertEqual($0 as? NotesStoreError, .duplicateContent(1)) }
    }
}
