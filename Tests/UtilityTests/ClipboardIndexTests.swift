import AppKit
import CSQLite
import XCTest
import ToolboxCore
@testable import UtilityPlugin

final class ClipboardIndexTests: XCTestCase {
    private let manager = FileManager.default
    private func withRoot(_ body: (URL) throws -> Void) throws {
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        try body(root)
    }

    func testLegacyMigrationIsOrderedAndRetryable() throws {
        try withRoot { root in
            let legacy = root.appendingPathComponent("history.json")
            let malformed = Data("incomplete".utf8)
            try malformed.write(to: legacy)
            XCTAssertThrowsError(try ClipboardIndex(root: root, limits: ClipboardLimits([:])))
            XCTAssertEqual(try Data(contentsOf: legacy), malformed)
            let images = root.appendingPathComponent("images")
            let original = root.appendingPathComponent("original.txt")
            try Data([7]).write(to: original)
            try Data([1, 2]).write(to: images.appendingPathComponent("retained.png"))
            let entries = [
                ClipboardRecord(kind: "files", files: [original.path], digest: "file", source: "test"),
                ClipboardRecord(kind: "image", image: "retained.png", digest: "image", source: "test")
            ]
            var expired = ClipboardRecord(kind: "text", digest: "expired", source: "test")
            expired.date = Date.distantPast
            try JSONEncoder().encode(entries + [expired,
                ClipboardRecord(kind: "image", image: "../original.txt", digest: "escape", source: "test"),
                ClipboardRecord(kind: "image", image: "missing.png", digest: "missing", source: "test")
            ]).write(to: legacy)
            let orphan = images.appendingPathComponent("orphan.png")
            try Data([3]).write(to: orphan)
            var index: ClipboardIndex? = try ClipboardIndex(root: root, limits: ClipboardLimits([:]))
            XCTAssertFalse(manager.fileExists(atPath: orphan.path))
            XCTAssertEqual(index?.records, entries)
            XCTAssertFalse(manager.fileExists(atPath: legacy.path))
            try index?.apply(.delete(entries[0].id)); index = nil
            // Simulate an old JSON left behind after the database's migration marker was committed.
            try JSONEncoder().encode(entries).write(to: legacy)
            index = try ClipboardIndex(root: root, limits: ClipboardLimits([:]))
            XCTAssertEqual(index?.records, [entries[1]])
            XCTAssertEqual(try Data(contentsOf: original), Data([7]))
        }
    }

    func testByteAndCountLimitsKeepNewestImagePrefixAndAllFileReferencesSafe() throws {
        try withRoot { root in
            let index = try ClipboardIndex(root: root, limits: ClipboardLimits(["imageMB": "1"]))
            let original = root.appendingPathComponent("reference")
            try Data([1]).write(to: original)
            let file = ClipboardRecord(kind: "files", files: [original.path], digest: "file", source: "test")
            try index.apply(.capture(file, nil))
            for (name, size) in [("small", 300), ("middle", 600), ("newest", 600)] {
                let record = ClipboardRecord(kind: "image", image: name, digest: name, source: "test")
                try index.apply(.capture(record, Data(repeating: 0, count: size * 1024)))
            }
            XCTAssertEqual(index.records.map(\.digest), ["newest", "file"])
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: index.images.path), ["newest"])
            let count = index.writes
            try index.configure(ClipboardLimits(["imageMB": "1"]))
            XCTAssertEqual(index.writes, count)
            XCTAssertEqual(index.directoryScans, 1)
            try index.apply(.promote(file.id)); try index.configure(ClipboardLimits(["count": "1"]))
            XCTAssertEqual(index.records.map(\.id), [file.id])
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: index.images.path), [])
            try index.apply(.clear)
            XCTAssertEqual(try Data(contentsOf: original), Data([1]))
        }
    }

    func testFailedTransactionPreservesRecordsAndCleansUncommittedImage() throws {
        try withRoot { root in
            let index = try ClipboardIndex(root: root, limits: ClipboardLimits([:]))
            let previous = ClipboardRecord(kind: "text", text: "retained", digest: "text", source: "test")
            try index.apply(.capture(previous, nil))
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(root.appendingPathComponent("history.sqlite").path, &db), SQLITE_OK)
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_exec(db, "CREATE TRIGGER fail BEFORE INSERT ON history BEGIN SELECT RAISE(ABORT, 'test'); END", nil, nil, nil), SQLITE_OK)
            let record = ClipboardRecord(kind: "image", image: "new.png", digest: "new", source: "test")
            XCTAssertThrowsError(try index.apply(.capture(record, Data([1, 2]))))
            XCTAssertEqual(index.records, [previous]); XCTAssertTrue(try manager.contentsOfDirectory(atPath: index.images.path).isEmpty)
            XCTAssertEqual(sqlite3_exec(db, "DROP TRIGGER fail", nil, nil, nil), SQLITE_OK)
            try index.apply(.capture(record, Data([1, 2])))
            XCTAssertEqual(index.records.map(\.id), [record.id, previous.id])
            XCTAssertEqual(try ClipboardIndex(root: root, limits: ClipboardLimits([:])).records, index.records)
        }
    }
}
