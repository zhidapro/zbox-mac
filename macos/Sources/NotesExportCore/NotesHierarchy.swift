import Foundation
import CSQLite

public struct StoredAccount: Equatable { public let rowID: Int64; public let identifier: String; public let name: String }
public struct StoredFolder: Equatable { public let rowID: Int64; public let identifier: String; public let name: String; public let parentID: Int64?; public let ownerID: Int64?; public let smart: Bool }

public struct NotesHierarchy {
    public let accounts: [StoredAccount]
    public let folders: [StoredFolder]

    public init(snapshotURL: URL) throws {
        let schema = try NotesSchema(databaseURL: snapshotURL)
        let required: Set<String> = ["Z_PK", "Z_ENT", "ZIDENTIFIER", "ZNAME", "ZTITLE2", "ZOWNER", "ZPARENT", "ZMARKEDFORDELETION", "ZSMARTFOLDERQUERYJSON"]
        guard schema.objectColumns.isSuperset(of: required), let accountEntity = schema.entities["ICAccount"], let folderEntity = schema.entities["ICFolder"] else { throw NotesStoreError.unsupportedSchema }
        var db: OpaquePointer?
        guard sqlite3_open_v2(snapshotURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }; throw NotesStoreError.cannotOpen
        }
        defer { sqlite3_close(db) }
        let sql = "SELECT Z_PK, Z_ENT, ZIDENTIFIER, ZNAME, ZTITLE2, ZPARENT, ZOWNER, ZSMARTFOLDERQUERYJSON FROM ZICCLOUDSYNCINGOBJECT WHERE Z_ENT IN (?, ?) AND COALESCE(ZMARKEDFORDELETION, 0) = 0 ORDER BY Z_PK"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw NotesStoreError.queryFailed(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, accountEntity); sqlite3_bind_int64(stmt, 2, folderEntity)
        var accounts: [StoredAccount] = []; var folders: [StoredFolder] = []
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            let row = sqlite3_column_int64(stmt, 0), entity = sqlite3_column_int64(stmt, 1)
            guard let id = sqlite3_column_text(stmt, 2) else { throw NotesStoreError.queryFailed("Account or folder has no identifier") }
            func text(_ column: Int32) -> String? { sqlite3_column_text(stmt, column).map { String(cString: $0) } }
            func number(_ column: Int32) -> Int64? { sqlite3_column_type(stmt, column) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, column) }
            let identifier = String(cString: id)
            if entity == accountEntity {
                guard let name = text(3), !name.isEmpty else { throw NotesStoreError.queryFailed("Account has no name") }
                accounts.append(StoredAccount(rowID: row, identifier: identifier, name: name))
            } else {
                guard let name = text(4), !name.isEmpty else { throw NotesStoreError.queryFailed("Folder has no name") }
                folders.append(StoredFolder(rowID: row, identifier: identifier, name: name, parentID: number(5), ownerID: number(6), smart: sqlite3_column_type(stmt, 7) != SQLITE_NULL))
            }
            step = sqlite3_step(stmt)
        }
        guard step == SQLITE_DONE else { throw NotesStoreError.queryFailed(String(cString: sqlite3_errmsg(db))) }
        self.accounts = accounts; self.folders = folders
    }
}
