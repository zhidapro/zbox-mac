import XCTest
@testable import CalendarCore

final class CalendarEngineTests: XCTestCase {
    func testReferenceOctoberAndOfficialOverrides() throws {
        let engine = try CalendarEngine()
        let frost = engine.day(CalendarEngine.date(2026, 10, 23))
        XCTAssertEqual(frost.lunarDescription, "九月十四")
        XCTAssertTrue(frost.events.contains { $0.name == "霜降" })
        XCTAssertTrue(engine.day(CalendarEngine.date(2026, 10, 18)).events.contains { $0.name == "重阳节" })
        for day in 1...7 { XCTAssertEqual(engine.day(CalendarEngine.date(2026, 10, day)).holiday?.isOffDay, true) }
        XCTAssertEqual(engine.day(CalendarEngine.date(2026, 10, 10)).holiday?.isOffDay, false)
        XCTAssertEqual(engine.day(CalendarEngine.date(2026, 9, 20)).holiday?.isOffDay, false)
        XCTAssertNil(engine.day(CalendarEngine.date(2027, 10, 1)).holiday)
        XCTAssertFalse(engine.holidayYears.contains(2027))
    }
    func testLunarNewYearEveLeapMonthAndOverlappingFestivals() throws {
        let engine = try CalendarEngine()
        XCTAssertTrue(engine.day(CalendarEngine.date(2026, 2, 16)).events.contains { $0.name == "除夕" })
        XCTAssertTrue(engine.day(CalendarEngine.date(2026, 2, 17)).events.contains { $0.name == "春节" })
        let leap = engine.day(CalendarEngine.date(2025, 7, 25))
        XCTAssertTrue(leap.lunarDescription.hasPrefix("闰六月"))
        let combined = engine.day(CalendarEngine.date(2020, 10, 1))
        XCTAssertEqual(Set(combined.events.map(\.name)), Set(["国庆节", "中秋节"]))
        let easter = engine.day(CalendarEngine.date(2026, 4, 5))
        XCTAssertTrue(easter.events.contains { $0.name == "清明" })
        XCTAssertTrue(easter.events.contains { $0.name == "复活节（西方）" })
    }
    func testInternationalRulesAndNoChinaDayOff() throws {
        let engine = try CalendarEngine()
        for (month, day, name) in [(5, 10, "母亲节（美）"), (6, 21, "父亲节（美）"), (11, 26, "感恩节（美）"), (10, 31, "万圣夜"), (12, 25, "圣诞节")] {
            XCTAssertTrue(engine.day(CalendarEngine.date(2026, month, day)).events.contains { $0.name == name })
        }
        XCTAssertNil(engine.day(CalendarEngine.date(2026, 12, 25)).holiday)
        XCTAssertEqual(CalendarEngine.key(CalendarEngine.easter(2024)), "2024-03-31")
        XCTAssertEqual(CalendarEngine.key(CalendarEngine.easter(2025)), "2025-04-20")
        XCTAssertEqual(CalendarEngine.key(CalendarEngine.easter(2027)), "2027-03-28")
    }
    func testCountdownFilteringTodayUnknownAndCrossYear() throws {
        let engine = try CalendarEngine()
        let next = try XCTUnwrap(engine.countdown(from: CalendarEngine.date(2026, 10, 23), holidaysOnly: false))
        XCTAssertEqual(next.days, 8); XCTAssertEqual(next.events.first?.name, "万圣夜")
        XCTAssertNil(engine.countdown(from: CalendarEngine.date(2026, 10, 23), holidaysOnly: true))
        let holiday = try XCTUnwrap(engine.countdown(from: CalendarEngine.date(2026, 9, 30), holidaysOnly: true))
        XCTAssertEqual(engine.countdown(from: CalendarEngine.date(2024, 6, 7), holidaysOnly: true)?.days, 1)
        XCTAssertEqual(engine.countdown(from: CalendarEngine.date(2024, 6, 8), holidaysOnly: true)?.days, 0)
        XCTAssertEqual(holiday.days, 1); XCTAssertEqual(holiday.events.first?.name, "国庆节")
        XCTAssertEqual(engine.countdown(from: CalendarEngine.date(2026, 10, 3), holidaysOnly: true)?.days, 0)
        XCTAssertEqual(engine.countdown(from: CalendarEngine.date(2026, 10, 31), holidaysOnly: false)?.days, 0)
        let yearEnd = try XCTUnwrap(engine.countdown(from: CalendarEngine.date(2026, 12, 31), holidaysOnly: false))
        XCTAssertEqual(yearEnd.days, 1); XCTAssertEqual(yearEnd.events.first?.name, "元旦")
        XCTAssertNil(engine.countdown(from: CalendarEngine.date(2099, 12, 31), holidaysOnly: false))
    }
    func testChinaCivilDateAndMondayGrid() throws {
        let engine = try CalendarEngine()
        // 16:01 UTC is the next civil day in China, even on a Mac using another zone.
        let instant = ISO8601DateFormatter().date(from: "2026-10-30T16:01:00Z")!
        XCTAssertEqual(CalendarEngine.key(instant), "2026-10-31")
        XCTAssertEqual(engine.countdown(from: instant, holidaysOnly: false)?.days, 0)
        let dates = CalendarEngine.monthGrid(CalendarEngine.date(2026, 10, 23))
        XCTAssertEqual(dates.count, 42)
        XCTAssertEqual(CalendarEngine.key(dates.first!), "2026-09-28")
        XCTAssertEqual(CalendarEngine.key(dates.last!), "2026-11-08")
        for year in [1901, 2000, 2024, 2099] {
            for month in 1...12 {
                let grid = CalendarEngine.monthGrid(CalendarEngine.date(year, month, 1))
                XCTAssertEqual(CalendarEngine.calendar.component(.weekday, from: grid[0]), 2)
                for date in grid { XCTAssertFalse(engine.day(date).lunarLabel.isEmpty) }
            }
        }
    }
}
