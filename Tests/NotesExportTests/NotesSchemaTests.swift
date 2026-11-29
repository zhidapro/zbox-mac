import XCTest
import Foundation
import CSQLite
@testable import NotesExportCore

final class NotesSchemaTests: XCTestCase {
    func testUsesEntityNamesInsteadOfFixedNumbersAndRejectsMissingFields() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER, Z_NAME TEXT);
            INSERT INTO Z_PRIMARYKEY VALUES (42,'ICNote'),(51,'ICFolder'),(76,'ICAccount');
            CREATE TABLE ZICCLOUDSYNCINGOBJECT (Z_PK INTEGER, Z_ENT INTEGER, ZIDENTIFIER TEXT);
            CREATE TABLE ZICNOTEDATA (Z_PK INTEGER, ZNOTE INTEGER, ZDATA BLOB);
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let schema = try NotesSchema(databaseURL: url)
        XCTAssertEqual(schema.entities["ICNote"], 42)
        XCTAssertEqual(schema.entities["ICFolder"], 51)
        XCTAssertTrue(schema.noteDataColumns.contains("ZDATA"))
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "DROP TABLE ZICNOTEDATA", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertThrowsError(try NotesSchema(databaseURL: url))
    }
}
