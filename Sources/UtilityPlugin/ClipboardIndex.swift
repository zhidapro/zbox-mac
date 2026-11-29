import Foundation
import CSQLite
import ToolboxCore

struct ClipboardLimits: Equatable {
    let days: Int, count: Int, bytes: Int
    init(_ settings: [String: String]) {
        days = max(1, Int(settings["days"] ?? "") ?? 30)
        count = max(1, Int(settings["count"] ?? "") ?? 1000)
        bytes = min(Int.max / 1_048_576, max(1, Int(settings["imageMB"] ?? "") ?? 512)) * 1_048_576
    }
}

/// Owned by the history's serial queue after initial configuration.
final class ClipboardIndex {
    let images: URL
    private var db: OpaquePointer?
    private let manager = FileManager.default
    private var sizes: [String: Int] = [:]
    private var imageBytes = 0
    private var earliest = Date.distantFuture
    private(set) var limits: ClipboardLimits
    private(set) var revision = 0
    private(set) var directoryScans = 0
    private(set) var writes = 0
    private(set) var records: [ClipboardRecord] = []
    private var pendingUnlinks = Set<String>()
    var didDiscardImage: ((String) -> Void)?

    init(root: URL, limits: ClipboardLimits) throws {
        self.limits = limits
        images = root.appendingPathComponent("images", isDirectory: true)
        try manager.createDirectory(at: images, withIntermediateDirectories: true)
        let path = root.appendingPathComponent("history.sqlite").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else { throw error() }
        try exec("PRAGMA secure_delete=ON")
        let legacy = root.appendingPathComponent("history.json")
        var version = 0
        try query("PRAGMA user_version") { version = Int(sqlite3_column_int($0, 0)) }
        guard version == 0 || version == 1 else { throw CocoaError(.fileReadUnknown) }
        if version == 0 {
            try exec("PRAGMA auto_vacuum=FULL")
            // The version marker, records and schema commit together. A failed import can be retried.
            let old = manager.fileExists(atPath: legacy.path) ? try JSONDecoder().decode([ClipboardRecord].self, from: Data(contentsOf: legacy)) : []
            try transaction {
                try exec("CREATE TABLE history(position INTEGER PRIMARY KEY, id TEXT UNIQUE NOT NULL, payload TEXT NOT NULL, bytes INTEGER NOT NULL)")
                for record in old.reversed() {
                    let size = record.image.map(imageSize) ?? 0
                    if record.image == nil || size > 0 { try write(record, bytes: size, promote: true) }
                }
                try exec("PRAGMA user_version=1")
            }
        }
        try query("SELECT payload,bytes FROM history ORDER BY position DESC") { statement in
            guard let text = sqlite3_column_text(statement, 0) else { throw CocoaError(.fileReadCorruptFile) }
            let record = try JSONDecoder().decode(ClipboardRecord.self, from: Data(bytes: text, count: Int(sqlite3_column_bytes(statement, 0))))
            records.append(record)
            if record.image != nil { sizes[record.id] = Int(sqlite3_column_int64(statement, 1)) }
        }
        imageBytes = sizes.values.reduce(0, +)
        earliest = records.map(\.date).min() ?? .distantFuture
        // Recover orphaned images after an interrupted write and reconcile external removals on startup.
        directoryScans += 1
        let contents = try manager.contentsOfDirectory(at: images, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        var diskSizes: [String: Int] = [:]
        for url in contents {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            diskSizes[url.lastPathComponent] = values.fileSize
        }
        var missing = Set<String>()
        for record in records {
            guard let name = record.image else { continue }
            guard let size = diskSizes[name], size > 0 else { missing.insert(record.id); continue }
            let previous = self.sizes[record.id] ?? 0
            if previous != size {
                try write(record, bytes: size, promote: false)
                self.sizes[record.id] = size; imageBytes += size - previous
            }
        }
        pendingUnlinks = Set(diskSizes.keys).subtracting(records.compactMap(\.image))
        try apply(.prune, removing: missing)
        // Remove the old index only after verifying that the committed store can be read and reconciled.
        if manager.fileExists(atPath: legacy.path) { try manager.removeItem(at: legacy) }
    }

    deinit { sqlite3_close(db) }

    private func error() -> Error {
        NSError(domain: "ClipboardIndex", code: Int(sqlite3_errcode(db)), userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }
    private func exec(_ sql: String) throws { guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() } }
    private func transaction(_ work: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do { try work(); try exec("COMMIT"); writes += 1 }
        catch { try? exec("ROLLBACK"); throw error }
    }
    private func query(_ sql: String, _ values: [String] = [], row: (OpaquePointer) throws -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error() }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else { throw error() }
        }
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW { try row(statement); result = sqlite3_step(statement) }
        guard result == SQLITE_DONE else { throw error() }
    }
    private func imageSize(_ name: String) -> Int {
        guard Self.safeImageName(name), let properties = try? images.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              properties.isRegularFile == true, properties.isSymbolicLink != true else { return 0 }
        return properties.fileSize ?? 0
    }
    static func safeImageName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name == (name as NSString).lastPathComponent && !name.contains("\0")
    }
    private func write(_ record: ClipboardRecord, bytes: Int, promote: Bool) throws {
        let payload = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        if promote {
            try query("INSERT OR REPLACE INTO history(id,payload,bytes) VALUES(?,?,?)", [record.id, payload, String(bytes)])
        } else {
            try query("UPDATE history SET payload=?,bytes=? WHERE id=?", [payload, String(bytes), record.id])
        }
    }

    enum Edit {
        case capture(ClipboardRecord, Data?), promote(String), relink(String, [String], String)
        case delete(String), clear, prune
    }

    func configure(_ limits: ClipboardLimits) throws {
        let previous = self.limits
        self.limits = limits
        do { try apply(.prune) } catch { self.limits = previous; throw error }
    }

    func apply(_ edit: Edit, removing initial: Set<String> = []) throws {
        var next = records, total = imageBytes
        var removed: [ClipboardRecord] = []
        var changed: ClipboardRecord?, promote = false, newData: Data?
        let cutoff = Date().addingTimeInterval(-Double(limits.days) * 86_400)
        switch edit {
        case let .capture(record, data):
            if var first = next.first, first.kind == record.kind, first.digest == record.digest {
                first.date = record.date; first.source = record.source
                changed = first; next[0] = first
            } else {
                changed = record; promote = true; newData = data
                next.insert(record, at: 0); total += data?.count ?? 0
            }
        case let .promote(id):
            guard let index = next.firstIndex(where: { $0.id == id }) else { return }
            var record = next.remove(at: index); record.date = Date()
            changed = record; promote = true; next.insert(record, at: 0)
        case let .relink(id, files, digest):
            guard let index = next.firstIndex(where: { $0.id == id }) else { return }
            next[index].files = files; next[index].digest = digest; changed = next[index]
        case let .delete(id):
            if let index = next.firstIndex(where: { $0.id == id }) { removed.append(next.remove(at: index)); total -= sizes[id] ?? 0 }
        case .clear: removed = next; next.removeAll(); total = 0
        case .prune: break
        }
        func size(of record: ClipboardRecord) -> Int {
            if let newData, record.id == changed?.id { return newData.count }
            return sizes[record.id] ?? 0
        }
        var nextEarliest = min(earliest, changed?.date ?? .distantFuture)
        if nextEarliest < cutoff || !initial.isEmpty {
            next.removeAll { record in
                guard record.date < cutoff || initial.contains(record.id) else { return false }
                removed.append(record); total -= size(of: record); return true
            }
            nextEarliest = next.map(\.date).min() ?? .distantFuture
        }
        if total > limits.bytes {
            // Keep the newest prefix of images. Older text and file references can still survive.
            var evicted = Set<String>()
            for record in next.reversed() where record.image != nil {
                guard total > limits.bytes else { break }
                removed.append(record); evicted.insert(record.id); total -= size(of: record)
            }
            next.removeAll { evicted.contains($0.id) }
        }
        if next.count > limits.count {
            let suffix = next.suffix(from: limits.count)
            removed.append(contentsOf: suffix); total -= suffix.reduce(0) { $0 + size(of: $1) }
            next.removeLast(next.count - limits.count)
        }
        guard changed != nil || !removed.isEmpty else { retryUnlinks(); return }
        let removedIDs = Set(removed.map(\.id))
        if let record = changed, removedIDs.contains(record.id) { changed = nil }
        var created: URL?
        if let image = changed?.image, let newData {
            let url = images.appendingPathComponent(image); try newData.write(to: url, options: .atomic); created = url
        }
        do {
            try transaction {
                if let changed { try write(changed, bytes: size(of: changed), promote: promote) }
                if case .clear = edit { try exec("DELETE FROM history") }
                else { for id in removedIDs { try query("DELETE FROM history WHERE id=?", [id]) } }
            }
        } catch {
            if let created { try? manager.removeItem(at: created) }
            throw error
        }
        imageBytes = total; earliest = nextEarliest
        records = next; revision += 1
        if let id = changed?.id, let newData { sizes[id] = newData.count }
        let names = removed.compactMap(\.image)
        if !names.isEmpty {
            for record in removed { sizes.removeValue(forKey: record.id) }
            let discarded = Set(names).subtracting(next.compactMap(\.image))
            pendingUnlinks.formUnion(discarded); discarded.forEach { didDiscardImage?($0) }
        }
        retryUnlinks()
    }

    private func retryUnlinks() {
        for name in pendingUnlinks where Self.safeImageName(name) {
            let url = images.appendingPathComponent(name)
            do { try manager.removeItem(at: url); pendingUnlinks.remove(name) }
            catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError { pendingUnlinks.remove(name) }
            catch { continue } // The next maintenance pass or startup retries committed removals.
        }
    }
}
