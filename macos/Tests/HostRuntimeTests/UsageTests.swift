import XCTest
import CSQLite
import ToolboxCore
@testable import zBox

final class UsageTests: XCTestCase {
    var calendar: Calendar {
        var result = Calendar(identifier: .gregorian); result.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return result
    }
    func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    func store() throws -> UsageStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try UsageStore(url: root.appendingPathComponent("usage-statistics.json"))
    }
    func testSuccessfulActionsCountWithoutInventingWindowDuration() throws {
        let store = try store(), start = date("2026-10-20T10:00:00+08:00")
        try store.performed("switch", name: "Switch", at: start)
        try store.performed("switch", name: "Switch", at: start.addingTimeInterval(1))
        XCTAssertEqual(try store.snapshot(at: start.addingTimeInterval(100))["switch"]?.count, 2)
        XCTAssertEqual(try store.snapshot(at: start.addingTimeInterval(100))["switch"]?.duration, 0)
        try store.opened("layout", name: "Layout", at: start)
        try store.performed("layout", name: "Layout", at: start.addingTimeInterval(2))
        XCTAssertEqual(try store.snapshot(at: start.addingTimeInterval(10))["layout"]?.duration, 10)
    }
    func testRepeatedOpensDoNotOverlapAndClosedTimeDoesNotGrow() throws {
        let store = try store(), start = date("2026-10-20T10:00:00+08:00")
        try store.opened("p", name: "Plugin", at: start)
        try store.opened("p", name: "Plugin", at: start.addingTimeInterval(10))
        XCTAssertEqual(try store.snapshot(at: start.addingTimeInterval(20))["p"]?.duration, 20)
        try store.closed("p", at: start.addingTimeInterval(30))
        let record = try XCTUnwrap(store.snapshot(at: start.addingTimeInterval(100))["p"])
        XCTAssertEqual(record.count, 2); XCTAssertEqual(record.duration, 30)
        XCTAssertEqual(record.lastUsed, start.addingTimeInterval(10))
    }
    func testRestartKeepsCheckpointAndDoesNotCountDowntimeOrLoseName() throws {
        let store = try store(), start = date("2026-10-20T10:00:00+08:00")
        try store.opened("custom.plugin", name: "My plugin", at: start)
        try store.checkpoint(at: start.addingTimeInterval(15))
        let restored = try UsageStore(url: store.url)
        XCTAssertEqual(try restored.snapshot(at: start.addingTimeInterval(3600))["custom.plugin"]?.duration, 15)
        XCTAssertEqual(try restored.snapshot()["custom.plugin"]?.name, "My plugin")
        try restored.opened("custom.plugin", name: "Renamed", at: start.addingTimeInterval(3600))
        try restored.closed("custom.plugin", at: start.addingTimeInterval(3610))
        let record = try restored.snapshot()["custom.plugin"]!
        XCTAssertEqual(record.count, 2); XCTAssertEqual(record.duration, 25); XCTAssertEqual(record.name, "Renamed")
    }
    func testMidnightAndRangeClippingSplitDurationWithoutMovingCount() throws {
        let store = try store(), start = date("2026-10-20T23:50:00+08:00"), end = date("2026-10-21T00:10:00+08:00")
        try store.opened("p", name: "Plugin", at: start); try store.closed("p", at: end)
        let records = Array(try store.snapshot().values)
        let today = UsageStatistics.series(records, range: .today, now: end, calendar: calendar)
        XCTAssertEqual(today.count, 1); XCTAssertEqual(today[0].count, 0); XCTAssertEqual(today[0].duration, 600)
        let week = UsageStatistics.series(records, range: .week, now: end, calendar: calendar)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.map(\.count), [0, 0, 0, 0, 0, 1, 0])
        XCTAssertEqual(week.map(\.duration), [0, 0, 0, 0, 0, 600, 600])
    }
    func testAllRangesZeroFillAndRetainOldHistory() throws {
        let store = try store(), now = date("2026-10-21T12:00:00+08:00"), old = date("2020-01-01T12:00:00+08:00")
        try store.opened("old", name: "Uninstalled", at: old); try store.closed("old", at: old.addingTimeInterval(120))
        for range in UsageRange.allCases {
            let series = UsageStatistics.series(Array(try store.snapshot().values), range: range, now: now, calendar: calendar)
            XCTAssertFalse(series.isEmpty)
            XCTAssertEqual(series.reduce(0) { $0 + $1.count }, range == .all ? 1 : 0)
            XCTAssertEqual(series.reduce(0) { $0 + $1.duration }, range == .all ? 120 : 0)
        }
        XCTAssertEqual(UsageStatistics.series([], range: .month, now: now, calendar: calendar).count, 30)
        XCTAssertEqual(UsageStatistics.series([], range: .quarter, now: now, calendar: calendar).count, 90)
    }
    func testDaylightSavingUsesCalendarDaysAndActualElapsedTime() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let store = try store(), start = date("2026-03-08T00:00:00-08:00"), end = date("2026-03-09T00:00:00-07:00")
        try store.opened("p", name: "P", at: start); try store.closed("p", at: end)
        let series = UsageStatistics.series(Array(try store.snapshot().values), range: .week, now: end, calendar: calendar)
        XCTAssertEqual(series.count, 7); XCTAssertEqual(series[5].duration, 23 * 3600)
    }
    func testRepeatedAutumnHourKeepsBothBucketsAndCountsOnlyTheFirst() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let store = try store()
        try store.opened("p", name: "P", at: date("2026-11-01T01:30:00-07:00"))
        try store.closed("p", at: date("2026-11-01T01:30:00-08:00"))
        let now = date("2026-11-01T02:10:00-08:00")
        let report = UsageStatistics.report(try store.snapshot(at: now), selected: nil, range: .today, now: now, calendar: calendar)
        XCTAssertEqual(report.buckets.map(\.count), [0, 1, 0, 0])
        XCTAssertEqual(report.buckets.map(\.duration), [0, 1800, 1800, 0])
        XCTAssertEqual(report.details["p"]?.duration, 3600)
    }
    func testCorruptLegacyFileRollsBackAndCanRetryWithoutDuplicatingSessions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = dir.appendingPathComponent("usage-statistics.json")
        try Data("corrupt".utf8).write(to: json)
        XCTAssertThrowsError(try UsageStore(url: json))
        XCTAssertEqual(try String(contentsOf: json, encoding: .utf8), "corrupt")
        let original = Data(#"{"p":{"name":"Plugin","sessions":[{"opened":100.5,"end":120.5},{"opened":122,"end":122}]},"empty":{"name":"Empty","sessions":[]}}"#.utf8)
        try original.write(to: json)
        for _ in 0..<2 {
            let restored = try UsageStore(url: json)
            let record = try XCTUnwrap(restored.snapshot()["p"])
            XCTAssertEqual(record.count, 2); XCTAssertEqual(record.duration, 20)
            XCTAssertEqual(record.sessions[0].opened.timeIntervalSinceReferenceDate, 100.5)
            XCTAssertEqual(try restored.snapshot()["empty"]?.name, "Empty")
            try restored.verifyImportedSessions(count: 2, duration: 20 + Double.ulpOfOne * 128)
            XCTAssertThrowsError(try restored.verifyImportedSessions(count: 1, duration: 20))
            XCTAssertThrowsError(try restored.verifyImportedSessions(count: 2, duration: 19))
        }
        XCTAssertEqual(try Data(contentsOf: json), original)
    }

    func testCheckpointsOnlyWriteAdvancingActiveRowsAndNothingWhenIdle() throws {
        let store = try store(), start = Date()
        try store.performed("idle", name: "Idle", at: start)
        try store.opened("active", name: "Active", at: start)
        let before = store.changedRows
        for i in 1...40 { try store.checkpoint(at: start.addingTimeInterval(Double(i * 15))) }
        XCTAssertEqual(store.changedRows - before, 40)
        try store.closed("active", at: start.addingTimeInterval(600))
        let stopped = store.changedRows, revision = store.revision
        for i in 41...80 { try store.checkpoint(at: start.addingTimeInterval(Double(i * 15))) }
        XCTAssertEqual(store.changedRows, stopped); XCTAssertEqual(store.revision, revision)
        let reloaded = try UsageStore(url: store.url)
        XCTAssertEqual(try reloaded.snapshot()["active"]?.duration, 600)
        XCTAssertEqual(try reloaded.snapshot()["idle"]?.duration, 0)
    }

    func testRangeAfterRestartIncludesOverlappingAndLiveSessionsAndKeepsAllTimeRecency() throws {
        let first = try store(), start = Date(timeIntervalSinceReferenceDate: 60_000)
        try first.performed("older", name: "Older", at: start.addingTimeInterval(-200))
        try first.opened("overlap", name: "Overlap", at: start.addingTimeInterval(-30))
        try first.closed("overlap", at: start.addingTimeInterval(10))
        let current = try UsageStore(url: first.url)
        try current.opened("live", name: "Live", at: start.addingTimeInterval(5))
        let recent = try current.snapshot(at: start.addingTimeInterval(15), since: start)
        XCTAssertEqual(recent["older"]?.count, 0)
        XCTAssertEqual(recent["overlap"]?.count, 1)
        XCTAssertEqual(recent["live"]?.duration, 10)
        XCTAssertEqual(try current.lastUsedDates()["older"], start.addingTimeInterval(-200))
        try current.performed("older", name: "Renamed", at: start)
        XCTAssertEqual(try current.lastUsedDates()["older"], start)
        XCTAssertEqual(try current.snapshot()["older"]?.count, 2)
    }

    func testBusyWriterRetriesEventsInOrderExactlyOnce() throws {
        let store = try store(), start = Date()
        var lock: OpaquePointer?
        XCTAssertEqual(sqlite3_open(store.url.path, &lock), SQLITE_OK)
        defer { sqlite3_close(lock) }
        XCTAssertEqual(sqlite3_exec(lock, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try store.opened("p", name: "Plugin", at: start))
        XCTAssertThrowsError(try store.performed("p", name: "Renamed", at: start.addingTimeInterval(1)))
        XCTAssertThrowsError(try store.closed("p", at: start.addingTimeInterval(3)))
        XCTAssertEqual(sqlite3_exec(lock, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        try store.checkpoint(at: start.addingTimeInterval(100))
        try store.checkpoint(at: start.addingTimeInterval(200))
        let saved = try XCTUnwrap(UsageStore(url: store.url).snapshot()["p"])
        XCTAssertEqual(saved.count, 2); XCTAssertEqual(saved.duration, 3); XCTAssertEqual(saved.name, "Renamed")
    }

    func testCorruptDatabaseIsNotSilentlyReplaced() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("usage-statistics.sqlite"), bytes = Data("not a database".utf8)
        try bytes.write(to: url)
        XCTAssertThrowsError(try UsageStore(url: url))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testSelectedAllTimeChartDoesNotClipOtherDetailRows() throws {
        let store = try store(), now = Date()
        try store.opened("old", name: "Old", at: now.addingTimeInterval(-365 * 86400))
        try store.closed("old", at: now.addingTimeInterval(-365 * 86400 + 30))
        try store.performed("new", name: "New", at: now)
        let report = UsageStatistics.report(try store.snapshot(), selected: "new", range: .all, now: now)
        XCTAssertEqual(report.buckets.reduce(0) { $0 + $1.count }, 1)
        XCTAssertEqual(report.details["old"]?.count, 1); XCTAssertEqual(report.details["old"]?.duration, 30)
    }
}
