import Foundation
import CSQLite

public struct StoredNote {
    public let rowID: Int64
    public let identifier: String
    public let title: String?
    public let folderID: Int64?
    public let created: Date?
    public let modified: Date?
    public let locked: Bool
    public let compressedContent: Data?
}

public enum NotesStoreError: Error, Equatable {
    case cannotOpen, unsupportedSchema, queryFailed(String), duplicateContent(Int64), contentTooLarge(Int64)
}

/// Reads records only from the already isolated snapshot; it does not access Notes directly.
public struct NotesStore {
    public let notes: [StoredNote]
    public init(snapshotURL: URL, maxBlobBytes: Int = 64 * 1024 * 1024) throws {
        let schema = try NotesSchema(databaseURL: snapshotURL)
        let required: Set<String> = ["Z_PK", "Z_ENT", "ZIDENTIFIER", "ZTITLE1", "ZFOLDER", "ZISPASSWORDPROTECTED", "ZMARKEDFORDELETION"]
        guard schema.objectColumns.isSuperset(of: required), let noteEntity = schema.entities["ICNote"], maxBlobBytes > 0 else {
            throw NotesStoreError.unsupportedSchema
        }
        let creation = schema.objectColumns.contains("ZCREATIONDATE3") ? "n.ZCREATIONDATE3" : "NULL"
        let modification = schema.objectColumns.contains("ZMODIFICATIONDATE1") ? "n.ZMODIFICATIONDATE1" : "NULL"
        var db: OpaquePointer?
        guard sqlite3_open_v2(snapshotURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }; throw NotesStoreError.cannotOpen
        }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT n.Z_PK, n.ZIDENTIFIER, n.ZTITLE1, n.ZFOLDER, \(creation), \(modification),
                   n.ZISPASSWORDPROTECTED, d.ZDATA
            FROM ZICCLOUDSYNCINGOBJECT n LEFT JOIN ZICNOTEDATA d ON d.ZNOTE = n.Z_PK
            WHERE n.Z_ENT = ? AND COALESCE(n.ZMARKEDFORDELETION, 0) = 0 ORDER BY n.Z_PK
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw NotesStoreError.queryFailed(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, noteEntity)
        var result: [StoredNote] = []; var ids = Set<Int64>()
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            let row = sqlite3_column_int64(stmt, 0)
            guard ids.insert(row).inserted else { throw NotesStoreError.duplicateContent(row) }
            guard let identifierBytes = sqlite3_column_text(stmt, 1) else { throw NotesStoreError.queryFailed("Note has no identifier") }
            let identifier = String(cString: identifierBytes)
            func text(_ index: Int32) -> String? { sqlite3_column_text(stmt, index).map { String(cString: $0) } }
            func date(_ index: Int32) -> Date? { sqlite3_column_type(stmt, index) == SQLITE_NULL ? nil : Date(timeIntervalSinceReferenceDate: sqlite3_column_double(stmt, index)) }
            let size = Int(sqlite3_column_bytes(stmt, 7))
            guard size <= maxBlobBytes else { throw NotesStoreError.contentTooLarge(row) }
            let body = sqlite3_column_blob(stmt, 7).map { Data(bytes: $0, count: size) }
            result.append(StoredNote(rowID: row, identifier: identifier, title: text(2),
                                     folderID: sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 3),
                                     created: date(4), modified: date(5), locked: sqlite3_column_int(stmt, 6) != 0,
                                     compressedContent: body))
            step = sqlite3_step(stmt)
        }
        guard step == SQLITE_DONE else { throw NotesStoreError.queryFailed(String(cString: sqlite3_errmsg(db))) }
        notes = result
    }
}
