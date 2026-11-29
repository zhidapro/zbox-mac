import AppKit
import CSQLite
import XCTest
import ToolboxUI
@testable import UtilityPlugin

@MainActor
final class ClipboardHistoryTests: XCTestCase {
    private func withHistory(_ test: (ClipboardHistory, NSPasteboard) throws -> Void) throws {
        _ = NSApplication.shared
        let pasteboard = NSPasteboard.withUniqueName()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = UtilityApp(); app.id = "official.clipboard"; app.dataRoot = root
        let history = try ClipboardHistory(app: app, root: root, pasteboard: pasteboard); history.stopPolling()
        defer {
            history.stop(); pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
        }
        try withExtendedLifetime(app) { try test(history, pasteboard) }
    }

    func testPollingBetweenClearAndImageWriteRetriesTheSameChangeCount() throws {
        try withHistory { history, pasteboard in
            let context = try XCTUnwrap(CGContext(data: nil, width: 48, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(NSColor.systemBlue.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
            let png = try XCTUnwrap(pngData(try XCTUnwrap(context.makeImage())))

            // Screenshot export clears first. Another process can poll before setData finishes.
            pasteboard.clearContents()
            let pendingChange = pasteboard.changeCount
            history.poll(); history.finishPending()
            XCTAssertTrue(history.records.isEmpty)
            XCTAssertTrue(pasteboard.setData(png, forType: .png))
            XCTAssertEqual(pasteboard.changeCount, pendingChange)
            history.poll(); history.finishPending()

            XCTAssertEqual(history.records.count, 1, "A temporarily empty clipboard must not permanently consume the change")
            let record = try XCTUnwrap(history.records.first)
            XCTAssertEqual(record.kind, "image"); XCTAssertEqual(record.text, "48 × 32")
            XCTAssertTrue(FileManager.default.fileExists(atPath: history.images.appendingPathComponent(try XCTUnwrap(record.image)).path))
            history.poll(); history.finishPending()
            XCTAssertEqual(history.records.count, 1)
        }
    }

    func testExcludedChangesStayIgnoredAfterUnblockingTheSource() throws {
        try withHistory { history, pasteboard in
            let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
            history.settings["excluded"] = source
            pasteboard.clearContents()
            history.poll(); history.finishPending()
            XCTAssertTrue(pasteboard.setString("Excluded content", forType: .string))
            history.settings["excluded"] = ""
            history.poll(); history.finishPending()
            XCTAssertTrue(history.records.isEmpty)

            pasteboard.clearContents(); pasteboard.setString("New allowed content", forType: .string)
            history.poll(); history.finishPending()
            XCTAssertEqual(history.records.map(\.text), ["New allowed content"])
        }
    }

    func testQueuedSnapshotsKeepOrderAndClearInvalidatesOlderWork() throws {
        try withHistory { history, board in
            for value in ["first", "second"] {
                board.clearContents(); board.setString(value, forType: .string); history.poll()
            }
            // The two accepted snapshots have immutable contents. A full queue retries the latest board later.
            board.clearContents(); board.setString("third", forType: .string); history.poll()
            history.finishPending()
            XCTAssertEqual(history.records.map(\.text), ["second", "first"])
            history.poll(); history.finishPending()
            XCTAssertEqual(history.records.map(\.text), ["third", "second", "first"])
            for value in ["queued-one", "queued-two"] {
                board.clearContents(); board.setString(value, forType: .string); history.poll()
            }
            history.clear(); history.finishPending(); history.poll(); history.finishPending()
            XCTAssertTrue(history.records.isEmpty)
            XCTAssertTrue(try ClipboardIndex(root: history.root, limits: ClipboardLimits([:])).records.isEmpty)
        }
    }

    func testStopDoesNotCollectAgainOrRecreateRemovedData() throws {
        try withHistory { history, board in
            board.clearContents(); board.setString("possibly in flight", forType: .string); history.poll()
            history.stop()
            try FileManager.default.removeItem(at: history.root)
            board.clearContents(); board.setString("disabled", forType: .string); history.poll(); history.finishPending()
            XCTAssertFalse(FileManager.default.fileExists(atPath: history.root.path))
        }
    }
    func testFailedCurrentSnapshotCanRetryAndOnlyAdjacentCopiesDeduplicate() throws {
        try withHistory { history, board in
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(history.root.appendingPathComponent("history.sqlite").path, &db), SQLITE_OK)
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_exec(db, "CREATE TRIGGER fail BEFORE INSERT ON history BEGIN SELECT RAISE(ABORT, 'test'); END", nil, nil, nil), SQLITE_OK)
            board.clearContents(); board.setString("A", forType: .string); history.poll(); history.finishPending()
            XCTAssertTrue(history.records.isEmpty)
            XCTAssertEqual(sqlite3_exec(db, "DROP TRIGGER fail", nil, nil, nil), SQLITE_OK)
            history.poll(); history.finishPending(); let first = try XCTUnwrap(history.records.first?.id)
            for value in ["A", "B", "A"] {
                board.clearContents(); board.setString(value, forType: .string); history.poll(); history.finishPending()
            }
            XCTAssertEqual(history.records.map(\.text), ["A", "B", "A"])
            XCTAssertEqual(history.records.last?.id, first)
        }
    }

    func testInvalidImageWithTextFallsBackToCapturedText() throws {
        try withHistory { history, board in
            let item = NSPasteboardItem()
            item.setData(Data("broken image".utf8), forType: .png)
            item.setString("fallback text", forType: .string)
            board.clearContents(); board.writeObjects([item])
            history.poll(); history.finishPending()
            XCTAssertEqual(history.records.map(\.text), ["fallback text"])
        }
    }

}
