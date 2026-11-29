import XCTest
import Foundation
import CSQLite
@testable import NotesExportCore

final class NotesAttachmentsTests: XCTestCase {
    func testPublicAttachmentsWhenProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["ZBOX_NOTES_TEST_FIXTURE"] else { throw XCTSkip("External public fixture not supplied") }
        let url = URL(fileURLWithPath: path)
        let store = try NotesStore(snapshotURL: url)
        var seen = 0, resolved = 0, inline = 0, files = 0
        let container = ProcessInfo.processInfo.environment["ZBOX_NOTES_TEST_CONTAINER"].map { URL(fileURLWithPath: $0) }
        for note in store.notes {
            guard let blob = note.compressedContent, let content = try? NotesContent(compressed: blob) else { continue }
            for id in Set(content.runs.compactMap(\.attachmentID)) {
                seen += 1
                do {
                    let metadata = try NotesAttachments.metadata(snapshotURL: url, attachmentID: id, noteRowID: note.rowID); resolved += 1
                    if let container, let file = try? NotesMedia.open(container: container, metadata: metadata), (try? file.read(maximumBytes: 4_000_000)) != nil { files += 1 }
                }
                catch { if (try? NotesAttachments.inlineText(snapshotURL: url, attachmentID: id, noteRowID: note.rowID)) != nil { inline += 1 } }
            }
        }
        print("Public fixture attachment IDs: \(seen); media metadata resolved: \(resolved); inline text resolved: \(inline); files opened: \(files)")
    }

    func testResolvesOnlyTheRequestedNoteAndRejectsUnsafeFilename() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER, Z_NAME TEXT);
        INSERT INTO Z_PRIMARYKEY VALUES (42,'ICNote'),(51,'ICFolder'),(76,'ICAccount');
        CREATE TABLE ZICCLOUDSYNCINGOBJECT (Z_PK INTEGER, Z_ENT INTEGER, ZIDENTIFIER TEXT, ZMEDIA INTEGER, ZFILENAME TEXT, ZNOTE INTEGER, ZNOTE1 INTEGER, ZTYPEUTI1 TEXT, ZALTTEXT TEXT);
        CREATE TABLE ZICNOTEDATA (Z_PK INTEGER, ZNOTE INTEGER, ZDATA BLOB);
        INSERT INTO ZICCLOUDSYNCINGOBJECT VALUES (2,1,'AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA',3,NULL,42,NULL,NULL,NULL), (3,1,'BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB',NULL,'image.png',NULL,NULL,NULL,NULL), (4,1,'CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC',NULL,NULL,42,NULL,'com.apple.notes.inlinetextattachment.hashtag','#test');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let result = try NotesAttachments.metadata(snapshotURL: url, attachmentID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA", noteRowID: 42)
        XCTAssertEqual(result.mediaIdentifier, "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")
        XCTAssertEqual(result.fileName, "image.png")
        XCTAssertEqual(try NotesAttachments.inlineText(snapshotURL: url, attachmentID: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC", noteRowID: 42), "#test")
        XCTAssertThrowsError(try NotesAttachments.metadata(snapshotURL: url, attachmentID: result.identifier, noteRowID: 100)) { XCTAssertEqual($0 as? AttachmentLookupError, .notFound) }
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "UPDATE ZICCLOUDSYNCINGOBJECT SET ZFILENAME='../bad' WHERE Z_PK=3", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertThrowsError(try NotesAttachments.metadata(snapshotURL: url, attachmentID: result.identifier, noteRowID: 42)) { XCTAssertEqual($0 as? AttachmentLookupError, .invalidIdentifier) }
    }
}
