import XCTest
@testable import HabitReminderCore

final class HabitPerformanceTests: XCTestCase {
    func testHistoryAndSchedule() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ZBOX_NATIVE_PERF"] == "1")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try HabitStore(root: root)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = try XCTUnwrap(HabitCalendar.instant(day: "2026-12-31", time: "18:00", calendar: calendar))
        for index in 1...8 {
            var habit = Habit()
            habit.name = "习惯 \(index)"
            habit.startDay = "2026-01-01"
            try store.save(habit, now: now)
        }
        let count = try store.ensure(from: "2026-01-01", through: "2027-01-01", calendar: calendar, now: now).count
        XCTAssertEqual(count, 8 * 366 * 4)
        var habit = try XCTUnwrap(store.habits().first)
        var edit = [Double](), history = [Double](), schedule = [Double]()
        for _ in 0..<7 {
            var start = ProcessInfo.processInfo.systemUptime
            let rows = try store.occurrences(for: habit.id)
            history.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            XCTAssertEqual(rows.count, 366 * 4)
            habit.paused.toggle()
            start = ProcessInfo.processInfo.systemUptime
            try store.save(habit, now: now)
            edit.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            habit.paused = false
            try store.save(habit, now: now)
            start = ProcessInfo.processInfo.systemUptime
            let next = try HabitSchedule(store: store, preferences: HabitPreferences([:]), now: now, calendar: calendar)
            schedule.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            XCTAssertNotNil(next.next)
        }
        print("NATIVE_PERF habits \(count) records median ms n=7 history=\(history.sorted()[3]) edit=\(edit.sorted()[3]) schedule=\(schedule.sorted()[3])")
    }
}
