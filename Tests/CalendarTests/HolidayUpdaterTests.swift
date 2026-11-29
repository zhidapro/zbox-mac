import XCTest
@testable import CalendarCore

final class HolidayUpdaterTests: XCTestCase {
    private func schedule(_ year: Int, extra: [[String: Any]] = []) throws -> Data {
        let dates = [("元旦", "01-01"), ("春节", "02-17"), ("清明节", "04-05"), ("劳动节", "05-01"),
                     ("端午节", "06-19"), ("中秋节", "09-25"), ("国庆节", "10-01")]
        let days: [[String: Any]] = dates.map { ["name": $0.0, "date": "\(year)-\($0.1)", "isOffDay": true] }
        return try JSONSerialization.data(withJSONObject: ["year": year, "papers": ["https://www.gov.cn/test-notice"], "days": days + extra])
    }
    private func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    @MainActor func testRefreshReplacesCachedDaysPersistsAndThrottlesAcrossRestarts() async throws {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let engine = try CalendarEngine(), now = CalendarEngine.date(2026, 10, 23)
        XCTAssertNotNil(engine.day(CalendarEngine.date(2026, 10, 10)).holiday) // Prime the day cache.
        var requests: [Int] = [], changes = 0
        let updater = HolidayUpdater(directory: folder, engine: engine, fetch: { year in
            requests.append(year); return (try self.schedule(year), 200)
        }, changed: { changes += 1 })
        await updater.refreshIfNeeded(now: now)
        XCTAssertEqual(requests, [2026, 2027]); XCTAssertEqual(changes, 2)
        XCTAssertNil(engine.day(CalendarEngine.date(2026, 10, 10)).holiday)
        XCTAssertTrue(engine.holidayYears.contains(2027))
        XCTAssertEqual(engine.countdown(from: now, holidaysOnly: true)?.date, CalendarEngine.date(2027, 1, 1))
        await updater.refreshIfNeeded(now: now.addingTimeInterval(86399))
        XCTAssertEqual(requests.count, 2)
        let reopened = try CalendarEngine()
        let restarted = HolidayUpdater(directory: folder, engine: reopened, fetch: { _ in XCTFail("Not due yet"); throw URLError(.notConnectedToInternet) }, changed: {})
        XCTAssertTrue(reopened.holidayYears.contains(2027))
        await restarted.refreshIfNeeded(now: now.addingTimeInterval(60))
        await updater.refreshIfNeeded(now: now.addingTimeInterval(86400))
        XCTAssertEqual(requests, [2026, 2027, 2026, 2027])
    }

    @MainActor func testBadResponsesAndOfflineKeepLastGoodSnapshotAndRetry() async throws {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let now = CalendarEngine.date(2026, 10, 23), engine = try CalendarEngine()
        var requests: [Int] = []
        let updater = HolidayUpdater(directory: folder, engine: engine, fetch: { year in
            requests.append(year)
            if year == 2027 { return (Data(), 404) }
            throw URLError(.notConnectedToInternet)
        }, changed: { XCTFail("Failed fetch must not update the view") })
        await updater.refreshIfNeeded(now: now)
        await updater.refreshIfNeeded(now: now.addingTimeInterval(3599))
        XCTAssertEqual(requests, [2026, 2027])
        await updater.refreshIfNeeded(now: now.addingTimeInterval(3600))
        XCTAssertEqual(requests, [2026, 2027, 2026])
        XCTAssertNotNil(engine.day(CalendarEngine.date(2026, 10, 10)).holiday)
        XCTAssertFalse(engine.holidayYears.contains(2027))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("2027.json").path))
        for (data, status) in [(Data("{}".utf8), 200), (try schedule(2025), 200), (try schedule(2027), 503)] {
            let another = directory(); defer { try? FileManager.default.removeItem(at: another) }
            let invalid = HolidayUpdater(directory: another, engine: engine, fetch: { _ in (data, status) }, changed: { XCTFail("Invalid data applied") })
            await invalid.refreshIfNeeded(now: now)
            XCTAssertFalse(engine.holidayYears.contains(2027))
            XCTAssertNotNil(engine.day(CalendarEngine.date(2026, 10, 10)).holiday)
        }
    }

    func testValidationRejectsPlaceholdersDuplicatesInvalidDatesAndUnrelatedSources() throws {
        let good = try schedule(2026)
        var value = try XCTUnwrap(JSONSerialization.jsonObject(with: good) as? [String: Any])
        let days = try XCTUnwrap(value["days"] as? [[String: Any]])
        for badDays in [[], [days[0]], days + [days[0]], days + [["name": "春节", "date": "2026-02-30", "isOffDay": true]]] {
            value["days"] = badDays
            XCTAssertThrowsError(try HolidaySchedule.decode(JSONSerialization.data(withJSONObject: value), year: 2026))
        }
        value["days"] = days; value["papers"] = ["https://example.com/fake"]
        XCTAssertThrowsError(try HolidaySchedule.decode(JSONSerialization.data(withJSONObject: value), year: 2026))
        XCTAssertThrowsError(try HolidaySchedule.decode(Data(repeating: 32, count: 128 * 1024 + 1), year: 2026))
    }

    @MainActor func testCancelledDownloadCannotCommitAndCorruptCacheFallsBack() async throws {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: folder.appendingPathComponent("2026.json"))
        let engine = try CalendarEngine(), data = try schedule(2027)
        let started = expectation(description: "fetch started")
        let updater = HolidayUpdater(directory: folder, engine: engine, fetch: { _ in
            started.fulfill()
            try await Task.sleep(nanoseconds: 10_000_000_000)
            return (data, 200)
        }, changed: { XCTFail("Cancelled update applied") })
        XCTAssertNotNil(engine.day(CalendarEngine.date(2026, 10, 10)).holiday)
        let task = Task { await updater.refreshIfNeeded(now: CalendarEngine.date(2026, 10, 23)) }
        await fulfillment(of: [started], timeout: 2)
        task.cancel(); await task.value
        XCTAssertFalse(engine.holidayYears.contains(2027))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("2026.json")), Data("broken".utf8))
    }
}
