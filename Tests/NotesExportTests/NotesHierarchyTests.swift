import XCTest
import Foundation
import CSQLite
@testable import NotesExportCore

final class NotesHierarchyTests: XCTestCase {
    func testHierarchyUsesEntityMetadataAndIdentifiesSmartFolders() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER, Z_NAME TEXT);
        INSERT INTO Z_PRIMARYKEY VALUES (42,'ICNote'),(51,'ICFolder'),(76,'ICAccount');
        CREATE TABLE ZICCLOUDSYNCINGOBJECT (Z_PK INTEGER, Z_ENT INTEGER, ZIDENTIFIER TEXT, ZNAME TEXT, ZTITLE2 TEXT, ZOWNER INTEGER, ZPARENT INTEGER, ZMARKEDFORDELETION INTEGER, ZSMARTFOLDERQUERYJSON TEXT);
        CREATE TABLE ZICNOTEDATA (Z_PK INTEGER, ZNOTE INTEGER, ZDATA BLOB);
        INSERT INTO ZICCLOUDSYNCINGOBJECT VALUES (1,76,'account','Local',NULL,NULL,NULL,0,NULL), (2,51,'folder',NULL,'Work',1,NULL,0,NULL), (3,51,'smart',NULL,'Tagged',1,NULL,0,'{}'), (4,51,'deleted',NULL,'Deleted',1,NULL,1,NULL);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK); sqlite3_close(db)
        let result = try NotesHierarchy(snapshotURL: url)
        XCTAssertEqual(result.accounts.map(\.name), ["Local"])
        XCTAssertEqual(result.folders.map(\.name), ["Work", "Tagged"])
        XCTAssertEqual(result.folders.map(\.smart), [false, true])
        XCTAssertEqual(result.folders[0].ownerID, 1)
    }
    func testPublicHierarchyWhenProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["ZBOX_NOTES_TEST_FIXTURE"] else { throw XCTSkip("External public fixture not supplied") }
        let value = try NotesHierarchy(snapshotURL: URL(fileURLWithPath: path))
        XCTAssertFalse(value.accounts.isEmpty); XCTAssertFalse(value.folders.isEmpty)
        print("Public fixture accounts: \(value.accounts.count); folders: \(value.folders.count)")
    }
}
