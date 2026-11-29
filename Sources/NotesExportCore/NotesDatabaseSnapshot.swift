import Foundation
import CSQLite

public enum NotesSnapshotError: Error, Equatable {
    case sourceUnavailable(String)
    case destinationUnavailable(String)
    case backupFailed(Int32, String)
    case interrupted
}

/// A private, temporary SQLite snapshot. The caller must keep the object alive while reading it.
public final class NotesDatabaseSnapshot {
    public let databaseURL: URL
    private let directoryURL: URL

    public init(sourceURL: URL, temporaryRoot: URL = FileManager.default.temporaryDirectory,
                shouldCancel: () -> Bool = { false }) throws {
        let directory = temporaryRoot.appendingPathComponent("zbox-notes-\(UUID().uuidString)", isDirectory: true)
        let target = directory.appendingPathComponent("NoteStore.sqlite")
        let files = FileManager.default
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
        } catch {
            throw NotesSnapshotError.destinationUnavailable(error.localizedDescription)
        }
        var completed = false
        defer { if !completed { try? files.removeItem(at: directory) } }
        var source: OpaquePointer?
        var destination: OpaquePointer?
        defer { if let destination { sqlite3_close(destination) }; if let source { sqlite3_close(source) } }
        let sourceStatus = sqlite3_open_v2(sourceURL.path, &source, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard sourceStatus == SQLITE_OK, let source else {
            throw NotesSnapshotError.sourceUnavailable(source.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite open failed")
        }
        let targetStatus = sqlite3_open_v2(target.path, &destination, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard targetStatus == SQLITE_OK, let destination else {
            throw NotesSnapshotError.destinationUnavailable(destination.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite open failed")
        }
        guard let backup = sqlite3_backup_init(destination, "main", source, "main") else {
            throw NotesSnapshotError.backupFailed(sqlite3_errcode(destination), String(cString: sqlite3_errmsg(destination)))
        }
        var status: Int32 = SQLITE_OK
        var busyAttempts = 0
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        while true {
            if shouldCancel() {
                sqlite3_backup_finish(backup)
                throw NotesSnapshotError.interrupted
            }
            if ProcessInfo.processInfo.systemUptime >= deadline {
                sqlite3_backup_finish(backup)
                throw NotesSnapshotError.backupFailed(SQLITE_BUSY, "Snapshot timed out")
            }
            status = sqlite3_backup_step(backup, 128)
            if status == SQLITE_DONE { break }
            if status == SQLITE_BUSY || status == SQLITE_LOCKED {
                busyAttempts += 1
                if busyAttempts >= 50 { break }
                Thread.sleep(forTimeInterval: 0.05)
                continue
            }
            if status != SQLITE_OK { break }
            busyAttempts = 0
        }
        let finishStatus = sqlite3_backup_finish(backup)
        guard status == SQLITE_DONE, finishStatus == SQLITE_OK else {
            throw NotesSnapshotError.backupFailed(status == SQLITE_DONE ? finishStatus : status, String(cString: sqlite3_errmsg(destination)))
        }
        // The source may use WAL. Convert the completed private copy to a standalone database.
        let journalStatus = sqlite3_exec(destination, "PRAGMA journal_mode=DELETE", nil, nil, nil)
        guard journalStatus == SQLITE_OK else {
            throw NotesSnapshotError.backupFailed(journalStatus, String(cString: sqlite3_errmsg(destination)))
        }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        self.directoryURL = directory
        self.databaseURL = target
        completed = true
    }

    /// Explicit removal lets the caller report a cleanup failure; deinit remains a fallback.
    public func remove() throws {
        if FileManager.default.fileExists(atPath: directoryURL.path) {
            try FileManager.default.removeItem(at: directoryURL)
        }
    }

    deinit { try? remove() }
}
