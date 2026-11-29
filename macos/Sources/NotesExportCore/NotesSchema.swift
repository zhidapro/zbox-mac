import Foundation
import CSQLite

public enum NotesSchemaError: Error, Equatable {
    case cannotOpen
    case unsupported(String)
}

/// Inspect the schema before querying Apple's private, version-dependent store.
public struct NotesSchema {
    public let entities: [String: Int64]
    public let objectColumns: Set<String>
    public let noteDataColumns: Set<String>

    public init(databaseURL: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            throw NotesSchemaError.cannotOpen
        }
        defer { sqlite3_close(db) }
        func columns(_ table: String) throws -> Set<String> {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &stmt, nil) == SQLITE_OK else {
                throw NotesSchemaError.unsupported("Cannot inspect \(table)")
            }
            defer { sqlite3_finalize(stmt) }
            var names = Set<String>()
            var result = sqlite3_step(stmt)
            while result == SQLITE_ROW {
                if let name = sqlite3_column_text(stmt, 1) { names.insert(String(cString: name)) }
                result = sqlite3_step(stmt)
            }
            guard result == SQLITE_DONE, !names.isEmpty else { throw NotesSchemaError.unsupported("Missing \(table)") }
            return names
        }
        let primaryColumns = try columns("Z_PRIMARYKEY")
        guard primaryColumns.isSuperset(of: ["Z_ENT", "Z_NAME"]) else { throw NotesSchemaError.unsupported("Missing entity metadata") }
        let objects = try columns("ZICCLOUDSYNCINGOBJECT")
        let noteData = try columns("ZICNOTEDATA")
        guard objects.isSuperset(of: ["Z_PK", "Z_ENT", "ZIDENTIFIER"]), noteData.isSuperset(of: ["Z_PK", "ZNOTE", "ZDATA"]) else {
            throw NotesSchemaError.unsupported("Missing required note fields")
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT Z_NAME, Z_ENT FROM Z_PRIMARYKEY", -1, &stmt, nil) == SQLITE_OK else { throw NotesSchemaError.unsupported("Cannot read entity metadata") }
        defer { sqlite3_finalize(stmt) }
        var found: [String: Int64] = [:]
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            if let name = sqlite3_column_text(stmt, 0) { found[String(cString: name)] = sqlite3_column_int64(stmt, 1) }
            status = sqlite3_step(stmt)
        }
        guard status == SQLITE_DONE, ["ICNote", "ICFolder", "ICAccount"].allSatisfy({ found[$0] != nil }) else {
            throw NotesSchemaError.unsupported("Missing note, folder or account entities")
        }
        entities = found; objectColumns = objects; noteDataColumns = noteData
    }
}
