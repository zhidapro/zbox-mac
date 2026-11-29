import XCTest
import Foundation
import CSQLite
@testable import NotesExportCore

final class NotesBatchExportTests: XCTestCase {
    func testSelectedFolderExcludesUnrelatedOrphanNotes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = root.appendingPathComponent("fixture.sqlite")
        let source = root.appendingPathComponent("source"), destination = root.appendingPathComponent("output")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER, Z_NAME TEXT);
        INSERT INTO Z_PRIMARYKEY VALUES (42,'ICNote'),(51,'ICFolder'),(76,'ICAccount');
        CREATE TABLE ZICCLOUDSYNCINGOBJECT (Z_PK INTEGER, Z_ENT INTEGER, ZIDENTIFIER TEXT, ZNAME TEXT, ZTITLE1 TEXT, ZTITLE2 TEXT, ZOWNER INTEGER, ZPARENT INTEGER, ZFOLDER INTEGER, ZISPASSWORDPROTECTED INTEGER, ZMARKEDFORDELETION INTEGER, ZSMARTFOLDERQUERYJSON TEXT);
        CREATE TABLE ZICNOTEDATA (Z_PK INTEGER, ZNOTE INTEGER, ZDATA BLOB);
        INSERT INTO ZICCLOUDSYNCINGOBJECT (Z_PK,Z_ENT,ZIDENTIFIER,ZNAME,ZTITLE1,ZTITLE2,ZOWNER,ZFOLDER,ZMARKEDFORDELETION) VALUES
          (1,76,'account','Local',NULL,NULL,NULL,NULL,0), (2,51,'folder',NULL,NULL,'Work',1,NULL,0),
          (3,51,'empty',NULL,NULL,'Empty',1,NULL,0), (4,42,'note',NULL,'Example',NULL,NULL,2,0),
          (5,42,'orphan',NULL,'Orphan',NULL,NULL,NULL,0);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        var progress: [(Int, Int)] = []
        let selected = try NotesBatchExport.export(snapshotURL: database, containerURL: source, destination: destination, selectedFolders: [2], progress: { progress.append(($0, $1)) })
        XCTAssertEqual(selected.notes.map(\.noteID), ["note"])
        XCTAssertEqual(progress.count, 1); XCTAssertEqual(progress.first?.0, 1); XCTAssertEqual(progress.first?.1, 1)
        let empty = try NotesBatchExport.export(snapshotURL: database, containerURL: source, destination: destination, selectedFolders: [3])
        XCTAssertTrue(empty.notes.isEmpty)
        let all = try NotesBatchExport.export(snapshotURL: database, containerURL: source, destination: destination)
        XCTAssertEqual(Set(all.notes.map(\.noteID)), ["note", "orphan"])
    }

    func testPublicBatchWhenProvided() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["ZBOX_NOTES_TEST_FIXTURE"], let directory = env["ZBOX_NOTES_TEST_CONTAINER"] else { throw XCTSkip("External public fixture not supplied") }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: target) }
        XCTAssertThrowsError(try NotesBatchExport.export(snapshotURL: URL(fileURLWithPath: path), containerURL: URL(fileURLWithPath: directory), destination: URL(fileURLWithPath: directory))) { error in
            guard case NotesBatchError.destinationInsideSource = error else { return XCTFail("Expected destination guard") }
        }
        let result = try NotesBatchExport.export(snapshotURL: URL(fileURLWithPath: path), containerURL: URL(fileURLWithPath: directory), destination: target)
        let partial = result.notes.filter { $0.status == .partial }
        XCTAssertFalse(partial.isEmpty)
        for item in partial {
            let path = try XCTUnwrap(item.relativePath)
            XCTAssertTrue(FileManager.default.fileExists(atPath: path.reduce(result.outputURL) { $0.appendingPathComponent($1) }.path))
            XCTAssertFalse(item.issues.isEmpty)
        }
        let html = try NotesBatchExport.export(snapshotURL: URL(fileURLWithPath: path), containerURL: URL(fileURLWithPath: directory), destination: target, format: .html, readHTML: { id in
            XCTAssertTrue(id.hasPrefix("x-coredata://"))
            return AutomationNote(html: "<html><body><p>Sample</p><script>alert(1)</script></body></html>", attachments: [], attachmentListIncomplete: false)
        })
        let htmlItem = try XCTUnwrap(html.notes.first(where: { $0.status == .partial }))
        let htmlPath = try XCTUnwrap(htmlItem.relativePath).reduce(html.outputURL) { $0.appendingPathComponent($1) }
        let htmlText = try String(contentsOf: htmlPath, encoding: .utf8)
        XCTAssertTrue(htmlText.contains("Sample")); XCTAssertFalse(htmlText.contains("<script"))
        XCTAssertTrue(htmlItem.issues.contains("Some Notes content may not be available"))
        let sourceURL = URL(fileURLWithPath: path), sourceStore = try NotesStore(snapshotURL: sourceURL)
        let storeUUID = try NotesScriptIdentity.storeUUID(snapshotURL: sourceURL)
        var matched: (Int64, String, Int64)?
        for note in sourceStore.notes {
            guard let blob = note.compressedContent, let content = try? NotesContent(compressed: blob) else { continue }
            for id in content.runs.compactMap(\.attachmentID) {
                guard (try? NotesAttachments.metadata(snapshotURL: sourceURL, attachmentID: id, noteRowID: note.rowID)) != nil else { continue }
                var db: OpaquePointer?, stmt: OpaquePointer?
                guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { continue }
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                sqlite3_prepare_v2(db, "SELECT Z_PK FROM ZICCLOUDSYNCINGOBJECT WHERE ZIDENTIFIER = ?", -1, &stmt, nil)
                sqlite3_bind_text(stmt, 1, id, -1, transient)
                if sqlite3_step(stmt) == SQLITE_ROW { matched = (note.rowID, id, sqlite3_column_int64(stmt, 0)) }
                sqlite3_finalize(stmt); sqlite3_close(db)
                if matched != nil { break }
            }
            if matched != nil { break }
        }
        if let (noteRow, _, attachmentRow) = matched {
            let scriptNote = try NotesScriptIdentity.noteID(storeUUID: storeUUID, rowID: noteRow)
            let scriptAttachment = "x-coredata://\(storeUUID.uuidString)/ICAttachment/p\(attachmentRow)"
            let withAsset = try NotesBatchExport.export(snapshotURL: sourceURL, containerURL: URL(fileURLWithPath: directory), destination: target, format: .html, readHTML: { id in
                if id == scriptNote { return AutomationNote(html: "<a href='cid:asset'>document</a>", attachments: [AutomationAttachment(scriptID: scriptAttachment, contentID: "cid:asset")], attachmentListIncomplete: false) }
                return AutomationNote(html: "<p>sample</p>", attachments: [], attachmentListIncomplete: false)
            })
            let targetItem = try XCTUnwrap(withAsset.notes.first { $0.noteID == sourceStore.notes.first(where: { $0.rowID == noteRow })?.identifier })
            let htmlFile = try XCTUnwrap(targetItem.relativePath).reduce(withAsset.outputURL) { $0.appendingPathComponent($1) }
            let contents = try String(contentsOf: htmlFile, encoding: .utf8)
            XCTAssertTrue(contents.contains("href=\"")); XCTAssertFalse(targetItem.issues.contains("Attachment could not be saved"))
            XCTAssertTrue(FileManager.default.enumerator(at: withAsset.outputURL, includingPropertiesForKeys: nil)?.allObjects.contains { ($0 as? URL)?.pathExtension == "pdf" } ?? false)
        }
        let cancelled = try NotesBatchExport.export(snapshotURL: URL(fileURLWithPath: path), containerURL: URL(fileURLWithPath: directory), destination: target, shouldCancel: { true })
        XCTAssertTrue(cancelled.cancelled)
        XCTAssertTrue(cancelled.notes.isEmpty)
        print("Public fixture output partial: \(partial.count), failed: \(result.notes.filter { $0.status == .failed }.count), skipped: \(result.notes.filter { $0.status == .skipped }.count)")
    }
}
