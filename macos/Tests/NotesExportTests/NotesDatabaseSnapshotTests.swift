import XCTest
import Foundation
import CSQLite
@testable import NotesExportCore

final class NotesDatabaseSnapshotTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func execute(_ db: OpaquePointer?, _ sql: String) {
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    func testSnapshotIncludesCommittedWALAndIsIndependent() throws {
        let source = directory.appendingPathComponent("source.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(source.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        execute(db, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE notes (body TEXT); INSERT INTO notes VALUES ('committed in WAL');")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path + "-wal"))
        let snapshot = try NotesDatabaseSnapshot(sourceURL: source, temporaryRoot: directory)
        execute(db, "INSERT INTO notes VALUES ('after snapshot');")
        var copy: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(snapshot.databaseURL.path, &copy, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(copy) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(copy, "SELECT body FROM notes ORDER BY rowid", -1, &statement, nil) == SQLITE_OK else {
            return XCTFail("Unable to query snapshot: \(String(cString: sqlite3_errmsg(copy)))")
        }
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        XCTAssertEqual(String(cString: sqlite3_column_text(statement, 0)), "committed in WAL")
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
        let permissions = try FileManager.default.attributesOfItem(atPath: snapshot.databaseURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }

    func testCancellationAndMissingSourceRemoveTemporaryDirectory() throws {
        let source = directory.appendingPathComponent("source.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(source.path, &db), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertThrowsError(try NotesDatabaseSnapshot(sourceURL: source, temporaryRoot: directory, shouldCancel: { true })) {
            XCTAssertEqual($0 as? NotesSnapshotError, .interrupted)
        }
        XCTAssertThrowsError(try NotesDatabaseSnapshot(sourceURL: directory.appendingPathComponent("missing"), temporaryRoot: directory))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["source.sqlite"])
    }

    func testSnapshotRemovedWhenReleased() throws {
        let source = directory.appendingPathComponent("source.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(source.path, &db), SQLITE_OK)
        sqlite3_close(db)
        var snapshot: NotesDatabaseSnapshot? = try NotesDatabaseSnapshot(sourceURL: source, temporaryRoot: directory)
        let path = try XCTUnwrap(snapshot?.databaseURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        snapshot = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }
}
