import Foundation
import CSQLite

/// A single owning process, SQLite transactions, and stable IDs keep UI, scheduler and statistics consistent.
public final class HabitStore {
    private var db: OpaquePointer?
    public let root: URL
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    public init(root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open_v2(root.appendingPathComponent("rituals.sqlite").path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { throw error() }
        sqlite3_busy_timeout(db, 3000)
        let version = try strings("PRAGMA user_version").first.flatMap(Int.init) ?? 0
        guard version <= 1 else { throw HabitError.storage("数据来自较新版本，请升级轻应用。 / This database requires a newer app.") }
        try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA foreign_keys=ON;")
        try transaction {
            try exec("CREATE TABLE IF NOT EXISTS habits(id TEXT PRIMARY KEY, data TEXT NOT NULL); CREATE TABLE IF NOT EXISTS groups_table(id TEXT PRIMARY KEY, data TEXT NOT NULL); CREATE TABLE IF NOT EXISTS occurrences(id TEXT PRIMARY KEY, habit_id TEXT NOT NULL, day TEXT NOT NULL, data TEXT NOT NULL); CREATE INDEX IF NOT EXISTS occurrence_day ON occurrences(day,habit_id); CREATE INDEX IF NOT EXISTS occurrence_habit ON occurrences(habit_id,day); CREATE TABLE IF NOT EXISTS events(id TEXT PRIMARY KEY, occurrence_id TEXT NOT NULL, kind TEXT NOT NULL, at REAL NOT NULL); CREATE TABLE IF NOT EXISTS metadata(key TEXT PRIMARY KEY,value TEXT NOT NULL); PRAGMA user_version=1;")
            if version == 0 { for group in HabitGroup.defaults { try put("groups_table", id: group.id, value: group, replace: false) } }
        }
    }
    deinit { sqlite3_close(db) }
    private func error() -> HabitError { .storage("本地数据保存失败 / Local storage: " + String(cString: sqlite3_errmsg(db))) }
    private func exec(_ sql: String) throws { guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() } }
    private func statement(_ sql: String, _ bindings: [String] = []) throws -> OpaquePointer {
        var stmt: OpaquePointer?; guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error() }
        for (index, value) in bindings.enumerated() { sqlite3_bind_text(stmt, Int32(index + 1), value, -1, transient) }
        return stmt
    }
    private func run(_ sql: String, _ bindings: [String] = []) throws {
        let stmt = try statement(sql, bindings); defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw error() }
    }
    private func strings(_ sql: String, _ bindings: [String] = []) throws -> [String] {
        let stmt = try statement(sql, bindings); defer { sqlite3_finalize(stmt) }; var values: [String] = []
        var result = sqlite3_step(stmt)
        while result == SQLITE_ROW { if let p = sqlite3_column_text(stmt, 0) { values.append(String(cString: p)) }; result = sqlite3_step(stmt) }
        guard result == SQLITE_DONE else { throw error() }; return values
    }
    private func put<T: Encodable>(_ table: String, id: String, value: T, replace: Bool = true) throws {
        let data = String(data: try JSONEncoder().encode(value), encoding: .utf8)!
        try run("INSERT OR \(replace ? "REPLACE" : "IGNORE") INTO \(table)(id,data) VALUES(?,?)", [id, data])
    }
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE"); do { let value = try body(); try exec("COMMIT"); return value } catch { try? exec("ROLLBACK"); throw error }
    }
    public func habits() throws -> [Habit] { try strings("SELECT data FROM habits ORDER BY rowid").map { try JSONDecoder().decode(Habit.self, from: Data($0.utf8)) } }
    public func groups() throws -> [HabitGroup] { try strings("SELECT data FROM groups_table ORDER BY rowid").map { try JSONDecoder().decode(HabitGroup.self, from: Data($0.utf8)) } }
    public func save(_ habit: Habit, now: Date = Date()) throws {
        var normalized = habit
        if normalized.reminderMode == "interval" {
            normalized.times = try normalized.intervalTimes()
            if let first = normalized.reminderWindows.first { normalized.windowStart = first.start; normalized.windowEnd = first.end; normalized.windowMinutes = first.minutes }
        }
        try normalized.validate()
        try transaction {
            var next = normalized
            if let old = try habits().first(where: { $0.id == habit.id }) {
                next.revision = old.revision + 1; next.effectiveAt = now
                for occurrence in try occurrences(for: habit.id) where occurrence.status == "pending" && occurrence.firstShownAt == nil && occurrence.scheduledAt >= now {
                    try run("DELETE FROM occurrences WHERE id=?", [occurrence.id])
                }
            }
            next.times.sort(); try put("habits", id: next.id, value: next)
        }
    }
    public func saveGroups(_ groups: [HabitGroup]) throws {
        let next = groups.map { HabitGroup(id:$0.id,name:$0.name.trimmingCharacters(in:.whitespacesAndNewlines)) }
        let ids = Set(next.map(\.id)), names = Set(next.map { $0.name.lowercased() })
        guard ids.contains("life"), ids.count == next.count, names.count == next.count,
              next.allSatisfy({ !$0.id.isEmpty && $0.id.count <= 64 && !$0.name.isEmpty && $0.name.count <= 20 }) else {
            throw HabitError.invalid("请保留生活日常分组，并使用不重复的1–20字分组名称。 / Keep the Everyday group and use unique names of 1–20 characters.")
        }
        try transaction {
            let removed = Set(try self.groups().map(\.id)).subtracting(ids)
            for var habit in try habits() where removed.contains(habit.group) {
                habit.group = "life"
                try run("UPDATE habits SET data=? WHERE id=?",[String(data:try JSONEncoder().encode(habit),encoding:.utf8)!,habit.id])
            }
            try exec("DELETE FROM groups_table")
            for group in next { try put("groups_table",id:group.id,value:group) }
        }
    }
    public func removeGroup(_ id: String) throws {
        guard id != "life" else { throw HabitError.invalid("保留生活日常分组。 / Keep the Everyday group.") }
        try transaction { for var h in try habits() where h.group == id { h.group = "life"; try put("habits", id: h.id, value: h) }; try run("DELETE FROM groups_table WHERE id=?", [id]) }
    }
    public func removeHabit(_ id: String) throws {
        try transaction {
            guard !(try strings("SELECT id FROM habits WHERE id=?", [id])).isEmpty else { throw HabitError.invalid("习惯已不存在。 / Habit not found.") }
            try run("DELETE FROM events WHERE occurrence_id IN (SELECT id FROM occurrences WHERE habit_id=?)", [id])
            try run("DELETE FROM occurrences WHERE habit_id=?", [id])
            try run("DELETE FROM habits WHERE id=?", [id])
        }
    }
    public func firstDay(for habit: String) throws -> String? {
        // Both indexes begin with the requested sort columns.
        if habit.isEmpty { return try strings("SELECT day FROM occurrences ORDER BY day LIMIT 1").first }
        return try strings("SELECT day FROM occurrences WHERE habit_id=? ORDER BY day LIMIT 1", [habit]).first
    }
    public func allOccurrences() throws -> [HabitOccurrence] { try readOccurrences("SELECT data FROM occurrences") }
    public func occurrences(for habitID: String) throws -> [HabitOccurrence] {
        try readOccurrences("SELECT data FROM occurrences WHERE habit_id=? ORDER BY rowid", [habitID])
    }
    private func readOccurrences(_ sql: String, _ bindings: [String] = []) throws -> [HabitOccurrence] { try strings(sql, bindings).map { try JSONDecoder().decode(HabitOccurrence.self, from: Data($0.utf8)) } }
    public func occurrences(from: String, through: String) throws -> [HabitOccurrence] { try readOccurrences("SELECT data FROM occurrences WHERE day>=? AND day<=?", [from, through]).sorted { $0.nextAt < $1.nextAt } }
    private func write(_ occurrence: HabitOccurrence) throws {
        try run("INSERT OR REPLACE INTO occurrences(id,habit_id,day,data) VALUES(?,?,?,?)", [occurrence.id, occurrence.habit.id, occurrence.day, String(data: try JSONEncoder().encode(occurrence), encoding: .utf8)!])
    }
    @discardableResult public func ensure(from: String, through: String, calendar: Calendar = .current, now: Date = Date()) throws -> [HabitOccurrence] {
        let days = HabitCalendar.days(from: from, through: through, calendar: calendar)
        var existing = try occurrences(from: from, through: through)
        var occupied = Set(existing.map { "\($0.habit.id):\($0.day):\($0.time)" })
        try transaction {
            for h in try habits() { for day in days where h.scheduled(on: day, calendar: calendar) { for time in h.times {
                let key = "\(h.id):\(day):\(time)"
                guard !occupied.contains(key), let instant = HabitCalendar.instant(day: day, time: time, calendar: calendar), instant >= h.effectiveAt else { continue }
                let row = HabitOccurrence(habit: h, day: day, time: time, at: instant, zone: calendar.timeZone.identifier)
                try write(row); existing.append(row); occupied.insert(key)
            } } }
            for i in existing.indices {
                var o = existing[i]
                guard o.status == "pending", o.firstShownAt == nil, o.scheduledAt >= now, o.snoozes == 0, o.zone != calendar.timeZone.identifier else { continue }
                if let at = HabitCalendar.instant(day: o.day, time: o.time, calendar: calendar) { o.scheduledAt = at; o.nextAt = at; o.zone = calendar.timeZone.identifier; try write(o); existing[i] = o }
            }
        }
        return existing
    }
    public func occurrence(_ id: String) throws -> HabitOccurrence {
        guard let value = try readOccurrences("SELECT data FROM occurrences WHERE id=?", [id]).first else { throw HabitError.invalid("记录已不存在。 / Record not found.") }; return value
    }
    public func update(_ id: String, action: String, amount: Double? = nil, note: String? = nil, minutes: Int = 0, now: Date = Date(), operation: String = UUID().uuidString, calendar: Calendar = .current) throws {
        try transaction {
            if !(try strings("SELECT id FROM events WHERE id=?", [operation])).isEmpty { return }
            var o = try occurrence(id)
            switch action {
            case "complete":
                let value = amount ?? o.habit.increment
                guard o.day <= HabitCalendar.day(now, calendar: calendar), value.isFinite, value > 0, value <= 100000, (note?.count ?? 0) <= 4000 else { throw HabitError.invalid("完成量无效或日期尚未到来。 / Invalid amount or future date.") }
                o.status = "completed"; o.amount = value; o.completedAt = now; if let note { o.note = note }
            case "ignore": if o.status != "pending" { return }; o.status = "ignored"; o.amount = 0
            case "undo": o.status = "pending"; o.amount = 0; o.completedAt = nil
            case "snooze":
                guard o.status == "pending", o.day <= HabitCalendar.day(now, calendar: calendar), [5, 10, 30, 60].contains(minutes) else { throw HabitError.invalid("此提醒不能延后。 / This reminder cannot be snoozed.") }
                o.nextAt = now.addingTimeInterval(Double(minutes) * 60); o.snoozes += 1
            case "shown": guard o.needsDelivery else { return }; if o.firstShownAt == nil { o.firstShownAt = now }; o.lastShownAt = now
            default: throw HabitError.invalid("未知操作。 / Unknown operation.")
            }
            try write(o); try run("INSERT INTO events(id,occurrence_id,kind,at) VALUES(?,?,?,?)", [operation, id, action, String(now.timeIntervalSince1970)])
        }
    }
    public func metadata(_ key: String) throws -> String? { try strings("SELECT value FROM metadata WHERE key=?", [key]).first }
    public func setMetadata(_ key: String, _ value: String) throws { try run("INSERT OR REPLACE INTO metadata(key,value) VALUES(?,?)", [key, value]) }
    public func suppressed(_ o: HabitOccurrence, all: [HabitOccurrence], calendar: Calendar = .current) -> Bool {
        HabitProgress(all, calendar: calendar).suppressed(o)
    }
    public func backup(to destination: URL, settings: [String: String]) throws {
        guard !destination.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") || destination.standardizedFileURL.path.hasPrefix(root.appendingPathComponent("backups").standardizedFileURL.path + "/") else { throw HabitError.invalid("请选择业务目录外的位置。 / Choose a location outside the app data.") }
        var target: OpaquePointer?; guard sqlite3_open(destination.path, &target) == SQLITE_OK else { sqlite3_close(target); throw error() }; defer { sqlite3_close(target) }
        guard let backup = sqlite3_backup_init(target, "main", db, "main") else { throw error() }
        let result = sqlite3_backup_step(backup, -1); sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE else { throw error() }
        // Preferences travel with the same consistent database snapshot.
        let values = String(data: try JSONEncoder().encode(settings), encoding: .utf8)!
        var stmt: OpaquePointer?; defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(target, "INSERT OR REPLACE INTO metadata(key,value) VALUES('backup-settings',?)", -1, &stmt, nil) == SQLITE_OK else { throw error() }
        sqlite3_bind_text(stmt, 1, values, -1, transient); guard sqlite3_step(stmt) == SQLITE_DONE else { throw error() }
    }
    public func restore(from source: URL) throws -> [String: String]? {
        guard source.standardizedFileURL != root.appendingPathComponent("rituals.sqlite").standardizedFileURL else { throw HabitError.invalid("不能恢复当前正在使用的数据库。 / Choose a backup file.") }
        var input: OpaquePointer?; guard sqlite3_open_v2(source.path, &input, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(input); throw error() }; defer { sqlite3_close(input) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(input, "PRAGMA user_version", -1, &stmt, nil) == SQLITE_OK else { throw error() }
        let version = sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_int(stmt, 0) : -1; sqlite3_finalize(stmt)
        guard version == 1 else { throw HabitError.invalid("备份版本不兼容。 / Incompatible backup version.") }
        guard sqlite3_prepare_v2(input, "PRAGMA integrity_check", -1, &stmt, nil) == SQLITE_OK else { throw error() }
        let valid = sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_text(stmt, 0).map { String(cString: $0) == "ok" } == true; sqlite3_finalize(stmt)
        guard valid, sqlite3_prepare_v2(input, "SELECT value FROM metadata WHERE key='backup-settings'", -1, &stmt, nil) == SQLITE_OK else { throw HabitError.invalid("备份格式无效。 / Invalid backup.") }
        let settingsText = sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_text(stmt, 0).map { String(cString: $0) } : nil; sqlite3_finalize(stmt)
        let settings = try settingsText.map { try JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
        for table in ["habits", "groups_table", "occurrences"] {
            var rows: OpaquePointer?
            guard sqlite3_prepare_v2(input, "SELECT data FROM \(table)", -1, &rows, nil) == SQLITE_OK else { throw HabitError.invalid("备份缺少必要数据。 / Incomplete backup.") }
            defer { sqlite3_finalize(rows) }
            var result = sqlite3_step(rows)
            while result == SQLITE_ROW {
                guard let text = sqlite3_column_text(rows, 0) else { throw HabitError.invalid("备份含无效记录。 / Invalid backup record.") }
                let data = Data(String(cString: text).utf8)
                if table == "habits" { try JSONDecoder().decode(Habit.self, from: data).validate() }
                else if table == "groups_table" { _ = try JSONDecoder().decode(HabitGroup.self, from: data) }
                else { let o = try JSONDecoder().decode(HabitOccurrence.self, from: data); try o.habit.validate(); guard ["pending", "completed", "ignored"].contains(o.status), o.amount.isFinite, o.amount >= 0, HabitCalendar.date(o.day) != nil else { throw HabitError.invalid("备份记录无效。 / Invalid backup record.") } }
                result = sqlite3_step(rows)
            }
            guard result == SQLITE_DONE else { throw error() }
        }
        guard let backup = sqlite3_backup_init(db, "main", input, "main") else { throw error() }; let result = sqlite3_backup_step(backup, -1); sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE else { throw error() }
        return settings
    }
    public func clear() throws { try transaction { try exec("DELETE FROM occurrences; DELETE FROM events; DELETE FROM habits; DELETE FROM groups_table; DELETE FROM metadata;"); for g in HabitGroup.defaults { try put("groups_table", id: g.id, value: g) } } }
}
