import Foundation
import CSQLite

public struct AttachmentMetadata: Equatable {
    public let identifier: String
    public let mediaIdentifier: String
    public let fileName: String
}

public enum AttachmentLookupError: Error, Equatable {
    case unsupportedSchema, notFound, ambiguous, missingMedia, invalidIdentifier, queryFailed
}

public enum NotesAttachments {
    public static func identifier(snapshotURL: URL, attachmentRowID: Int64, noteRowID: Int64) throws -> String {
        let schema = try NotesSchema(databaseURL: snapshotURL)
        guard schema.objectColumns.isSuperset(of: ["Z_PK", "ZIDENTIFIER", "ZNOTE"]) else { throw AttachmentLookupError.unsupportedSchema }
        let secondNote = schema.objectColumns.contains("ZNOTE1") ? " OR ZNOTE1 = ?" : ""
        let query = "SELECT ZIDENTIFIER FROM ZICCLOUDSYNCINGOBJECT WHERE Z_PK = ? AND (ZNOTE = ?\(secondNote))"
        var db: OpaquePointer?
        guard sqlite3_open_v2(snapshotURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else { if let db { sqlite3_close(db) }; throw AttachmentLookupError.queryFailed }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { throw AttachmentLookupError.queryFailed }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, attachmentRowID); sqlite3_bind_int64(stmt, 2, noteRowID)
        if !secondNote.isEmpty { sqlite3_bind_int64(stmt, 3, noteRowID) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let raw = sqlite3_column_text(stmt, 0) else { throw AttachmentLookupError.notFound }
        let id = String(cString: raw)
        guard UUID(uuidString: id) != nil else { throw AttachmentLookupError.invalidIdentifier }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw AttachmentLookupError.ambiguous }
        return id
    }
    /// Resolve known inline tags or mentions, bound to the exact owning note.
    public static func inlineText(snapshotURL: URL, attachmentID: String, noteRowID: Int64) throws -> String {
        guard UUID(uuidString: attachmentID) != nil else { throw AttachmentLookupError.invalidIdentifier }
        let schema = try NotesSchema(databaseURL: snapshotURL)
        guard schema.objectColumns.isSuperset(of: ["Z_PK", "ZIDENTIFIER", "ZNOTE", "ZTYPEUTI1", "ZALTTEXT"]) else { throw AttachmentLookupError.unsupportedSchema }
        let secondNote = schema.objectColumns.contains("ZNOTE1") ? " OR ZNOTE1 = ?" : ""
        let query = "SELECT ZTYPEUTI1, ZALTTEXT FROM ZICCLOUDSYNCINGOBJECT WHERE ZIDENTIFIER = ? AND (ZNOTE = ?\(secondNote))"
        var db: OpaquePointer?
        guard sqlite3_open_v2(snapshotURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }; throw AttachmentLookupError.queryFailed
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { throw AttachmentLookupError.queryFailed }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, attachmentID, -1, transient); sqlite3_bind_int64(stmt, 2, noteRowID)
        if !secondNote.isEmpty { sqlite3_bind_int64(stmt, 3, noteRowID) }
        let step = sqlite3_step(stmt)
        guard step != SQLITE_DONE else { throw AttachmentLookupError.notFound }
        guard step == SQLITE_ROW else { throw AttachmentLookupError.queryFailed }
        guard let type = sqlite3_column_text(stmt, 0), let text = sqlite3_column_text(stmt, 1), sqlite3_column_bytes(stmt, 1) <= 1_048_576 else { throw AttachmentLookupError.missingMedia }
        guard ["com.apple.notes.inlinetextattachment.hashtag", "com.apple.notes.inlinetextattachment.mention"].contains(String(cString: type)) else { throw AttachmentLookupError.missingMedia }
        let result = String(cString: text)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw AttachmentLookupError.ambiguous }
        return result
    }

    /// Resolve one protobuf attachment identifier to its media record, without guessing disk paths.
    public static func metadata(snapshotURL: URL, attachmentID: String, noteRowID: Int64) throws -> AttachmentMetadata {
        guard UUID(uuidString: attachmentID) != nil else { throw AttachmentLookupError.invalidIdentifier }
        let schema = try NotesSchema(databaseURL: snapshotURL)
        guard schema.objectColumns.isSuperset(of: ["Z_PK", "ZIDENTIFIER", "ZMEDIA", "ZFILENAME", "ZNOTE"]) else {
            throw AttachmentLookupError.unsupportedSchema
        }
        let secondNote = schema.objectColumns.contains("ZNOTE1") ? " OR a.ZNOTE1 = ?" : ""
        let query = """
            SELECT m.ZIDENTIFIER, m.ZFILENAME
            FROM ZICCLOUDSYNCINGOBJECT a LEFT JOIN ZICCLOUDSYNCINGOBJECT m ON m.Z_PK = a.ZMEDIA
            WHERE a.ZIDENTIFIER = ? AND (a.ZNOTE = ?\(secondNote))
            """
        var db: OpaquePointer?
        guard sqlite3_open_v2(snapshotURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }; throw AttachmentLookupError.queryFailed
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { throw AttachmentLookupError.queryFailed }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, attachmentID, -1, transient)
        sqlite3_bind_int64(stmt, 2, noteRowID)
        if !secondNote.isEmpty { sqlite3_bind_int64(stmt, 3, noteRowID) }
        let step = sqlite3_step(stmt)
        guard step != SQLITE_DONE else { throw AttachmentLookupError.notFound }
        guard step == SQLITE_ROW else { throw AttachmentLookupError.queryFailed }
        guard let id = sqlite3_column_text(stmt, 0), let filename = sqlite3_column_text(stmt, 1) else { throw AttachmentLookupError.missingMedia }
        let mediaID = String(cString: id), name = String(cString: filename)
        guard UUID(uuidString: mediaID) != nil, !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw AttachmentLookupError.invalidIdentifier
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw AttachmentLookupError.ambiguous }
        return AttachmentMetadata(identifier: attachmentID, mediaIdentifier: mediaID, fileName: name)
    }
}
