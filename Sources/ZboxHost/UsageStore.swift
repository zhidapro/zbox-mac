import Foundation
import CSQLite
import ToolboxCore

/// The runtime owns this store on its event queue. A new runtime deliberately starts with no active windows.
final class UsageStore {
    let url: URL
    private var db: OpaquePointer?
    private var records: [String: PluginUsage] = [:]
    // Sessions created by this process stay separate from immutable pre-launch rows.
    private var historyEnd: Int64 = 0
    private var historicalLastUsed: [String: Date]?
    private var active: [String: Int] = [:]
    private var activeRows: [String: Int64] = [:]
    private enum Change {
        case append(String, String, Date, Bool)
        case advance(String, Date, Bool)
    }
    private var pending: [Change] = []
    private(set) var revision: UInt64 = 0
    var changedRows: Int64 { sqlite3_total_changes64(db) }

    init(url source: URL) throws {
        url = source.deletingPathExtension().appendingPathExtension("sqlite")
        let legacy = source.deletingPathExtension().appendingPathExtension("json")
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            let error = databaseError(); sqlite3_close(db); db = nil; throw error
        }
        do {
            sqlite3_busy_timeout(db, 3_000)
            try execute("PRAGMA journal_mode=WAL")
            try execute("PRAGMA foreign_keys=ON")
            try migrate(legacy)
            try execute("CREATE INDEX IF NOT EXISTS sessions_plugin_id ON sessions(plugin,id)")
            sqlite3_busy_timeout(db, 0) // Retry contended writes at the next event or checkpoint.
            try statement("SELECT plugin, name FROM apps") { query in
                while try step(query) == SQLITE_ROW { records[string(query, 0)] = PluginUsage(name: string(query, 1)) }
            }
            historyEnd = try statement("SELECT COALESCE(MAX(id),0) FROM sessions") { query in
                _ = try step(query); return sqlite3_column_int64(query, 0)
            }
        } catch {
            sqlite3_close(db); db = nil; throw error
        }
    }
    deinit { sqlite3_close(db) }

    private func needsMigration() throws -> Bool {
        let version = try statement("PRAGMA user_version") { query in
            _ = try step(query); return sqlite3_column_int(query, 0)
        }
        guard version == 0 || version == 1 else {
            throw NSError(domain: "zBox.UsageSQLite", code: Int(version),
                          userInfo: [NSLocalizedDescriptionKey: "不兼容的统计数据库版本。 / Unsupported usage statistics version."])
        }
        return version == 0
    }
    private func migrate(_ legacy: URL) throws {
        guard try needsMigration() else { return }
        try transaction {
            guard try needsMigration() else { return } // Another launch may have completed the migration.
            try execute("CREATE TABLE apps(plugin TEXT PRIMARY KEY, name TEXT NOT NULL)")
            try execute("CREATE TABLE sessions(id INTEGER PRIMARY KEY, plugin TEXT NOT NULL REFERENCES apps(plugin), opened REAL NOT NULL, end REAL NOT NULL)")
            if FileManager.default.fileExists(atPath: legacy.path) {
                let old = try JSONDecoder().decode([String: PluginUsage].self, from: Data(contentsOf: legacy))
                var count: Int64 = 0, duration = 0.0, rounding = 0.0
                try statement(Self.upsertApp) { app in
                    try statement(Self.insertSession) { row in
                        for (id, record) in old {
                            try saveName(record.name, id: id, using: app)
                            for session in record.sessions {
                                try insert(session, id: id, using: row)
                                count += 1
                                // Keep a compensated sum so the comparison remains stable for long histories.
                                let seconds = max(0, session.end.timeIntervalSince(session.opened)) - rounding
                                let next = duration + seconds
                                rounding = (next - duration) - seconds
                                duration = next
                            }
                        }
                    }
                }
                try verifyImportedSessions(count: count, duration: duration)
            }
            // Commit the marker together with every row. The original JSON remains available as a backup.
            try execute("PRAGMA user_version=1")
        }
    }

    func verifyImportedSessions(count: Int64, duration: Double) throws {
        try statement("SELECT COUNT(*), TOTAL(MAX(0, end - opened)) FROM sessions") { query in
            _ = try step(query)
            let storedDuration = sqlite3_column_double(query, 1)
            let tolerance = max(0.000001, duration * 1e-12)
            guard sqlite3_column_int64(query, 0) == count, duration.isFinite, storedDuration.isFinite,
                  abs(storedDuration - duration) <= tolerance else {
                throw NSError(domain: "zBox.UsageMigration", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "统计迁移核对失败。 / Usage history migration verification failed."])
            }
        }
    }

    func opened(_ id: String, name: String, at now: Date = Date()) throws {
        advance(id, to: now, closing: true)
        append(id, name: name, at: now, opensWindow: true)
        try flush()
    }
    func performed(_ id: String, name: String, at now: Date = Date()) throws {
        append(id, name: name, at: now, opensWindow: false)
        try flush()
    }
    func closed(_ id: String, at now: Date = Date()) throws {
        advance(id, to: now, closing: true)
        try flush()
    }
    func checkpoint(at now: Date = Date()) throws {
        for id in active.keys { advance(id, to: now, closing: false) }
        try flush()
    }
    func lastUsedDates() throws -> [String: Date] {
        let current = records.compactMapValues(\.lastUsed)
        guard historyEnd > 0 else { return current }
        if let historicalLastUsed { return historicalLastUsed.merging(current) { _, newer in newer } }

        var dates: [String: Date] = [:]
        try statement("SELECT opened FROM sessions WHERE plugin=? AND id<=? ORDER BY id DESC LIMIT 1") { row in
            for id in records.keys {
                try bind(id, to: row, at: 1); sqlite3_bind_int64(row, 2, historyEnd)
                if try step(row) == SQLITE_ROW {
                    dates[id] = Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 0))
                }
                sqlite3_reset(row)
            }
        }
        historicalLastUsed = dates
        return dates.merging(current) { _, newer in newer }
    }

    func snapshot(at now: Date = Date(), since start: Date? = nil) throws -> [String: PluginUsage] {
        var result = records
        for (id, index) in active {
            if let end = result[id]?.sessions[index].end { result[id]?.sessions[index].end = max(end, now) }
        }
        if let start {
            for id in result.keys { result[id]?.sessions.removeAll { $0.end < start } }
        }
        guard historyEnd > 0 else { return result }
        var history = result.mapValues { PluginUsage(name: $0.name) }
        let rangeFilter = start == nil ? "" : " AND end>=?"
        try statement("SELECT plugin, opened, end FROM sessions WHERE id<=?" + rangeFilter + " ORDER BY id") { row in
            sqlite3_bind_int64(row, 1, historyEnd)
            if let start { sqlite3_bind_double(row, 2, start.timeIntervalSinceReferenceDate) }
            while try step(row) == SQLITE_ROW {
                history[string(row, 0)]?.sessions.append(UsageSession(
                    opened: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 1)),
                    end: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 2))))
            }
        }
        for (id, live) in result where !live.sessions.isEmpty { history[id]?.sessions.append(contentsOf: live.sessions) }
        return history
    }

    private func append(_ id: String, name: String, at now: Date, opensWindow: Bool) {
        if records[id] == nil { records[id] = PluginUsage(name: name) }
        records[id]?.name = name
        records[id]?.sessions.append(UsageSession(opened: now, end: now))
        if opensWindow { active[id] = records[id]!.sessions.count - 1 }
        pending.append(.append(id, name, now, opensWindow))
        revision &+= 1
    }
    private func advance(_ id: String, to now: Date, closing: Bool) {
        guard let index = active[id], let end = records[id]?.sessions[index].end, closing || end < now else { return }
        records[id]?.sessions[index].end = max(end, now)
        if closing { active[id] = nil }
        pending.append(.advance(id, max(end, now), closing))
        revision &+= 1
    }
    private func flush() throws {
        guard !pending.isEmpty else { return }
        var rows = activeRows
        try transaction {
            for change in pending {
                switch change {
                case let .append(id, name, now, opensWindow):
                    try statement(Self.upsertApp) { try saveName(name, id: id, using: $0) }
                    try statement(Self.insertSession) { try insert(UsageSession(opened: now, end: now), id: id, using: $0) }
                    if opensWindow { rows[id] = sqlite3_last_insert_rowid(db) }
                case let .advance(id, end, closing):
                    if let key = rows[id] {
                        try statement("UPDATE sessions SET end=? WHERE id=? AND end<?") { query in
                            sqlite3_bind_double(query, 1, end.timeIntervalSinceReferenceDate)
                            sqlite3_bind_int64(query, 2, key)
                            sqlite3_bind_double(query, 3, end.timeIntervalSinceReferenceDate)
                            _ = try step(query)
                        }
                    }
                    if closing { rows[id] = nil }
                }
            }
        }
        activeRows = rows
        pending.removeAll(keepingCapacity: true)
    }

    private static let upsertApp = "INSERT INTO apps(plugin,name) VALUES (?,?) ON CONFLICT(plugin) DO UPDATE SET name=excluded.name WHERE name<>excluded.name"
    private static let insertSession = "INSERT INTO sessions(plugin,opened,end) VALUES (?,?,?)"
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private func saveName(_ name: String, id: String, using stmt: OpaquePointer) throws {
        try bind(id, to: stmt, at: 1); try bind(name, to: stmt, at: 2)
        _ = try step(stmt); sqlite3_reset(stmt)
    }
    private func insert(_ session: UsageSession, id: String, using stmt: OpaquePointer) throws {
        try bind(id, to: stmt, at: 1)
        sqlite3_bind_double(stmt, 2, session.opened.timeIntervalSinceReferenceDate)
        sqlite3_bind_double(stmt, 3, session.end.timeIntervalSinceReferenceDate)
        _ = try step(stmt); sqlite3_reset(stmt)
    }
    private func bind(_ text: String, to stmt: OpaquePointer, at column: Int32) throws {
        let status = sqlite3_bind_text64(stmt, column, text, UInt64(text.utf8.count), transient, UInt8(SQLITE_UTF8))
        guard status == SQLITE_OK else { throw databaseError() }
    }
    private func string(_ stmt: OpaquePointer, _ column: Int32) -> String {
        let bytes = UnsafeBufferPointer(start: sqlite3_column_text(stmt, column), count: Int(sqlite3_column_bytes(stmt, column)))
        return String(decoding: bytes, as: UTF8.self)
    }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw databaseError() }
    }
    private func transaction(_ operation: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do { try operation(); try execute("COMMIT") }
        catch { try? execute("ROLLBACK"); throw error }
    }
    private func statement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw databaseError() }
        defer { sqlite3_finalize(stmt) }
        return try body(stmt)
    }
    private func step(_ stmt: OpaquePointer) throws -> Int32 {
        let code = sqlite3_step(stmt)
        guard code == SQLITE_ROW || code == SQLITE_DONE else { throw databaseError() }
        return code
    }
    private func databaseError() -> NSError {
        NSError(domain: "zBox.UsageSQLite", code: Int(sqlite3_errcode(db)), userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }
}
