import AppKit
import XCTest
import CalendarCore
@testable import CalendarPlugin

final class CalendarViewTests: XCTestCase {
    @MainActor func testNavigationMidnightAndCompactLayout() throws {
        _ = NSApplication.shared
        let view = CalendarView(engine: try CalendarEngine(), now: CalendarEngine.date(2026, 10, 23))
        view.shiftMonth(1)
        XCTAssertEqual(CalendarEngine.key(view.month), "2026-11-01")
        view.select(CalendarEngine.date(2026, 12, 31)); view.moveSelection(1)
        XCTAssertEqual(CalendarEngine.key(view.selected), "2027-01-01")
        view.select(CalendarEngine.date(1901, 1, 1)); view.shiftMonth(-1)
        XCTAssertEqual(CalendarEngine.key(view.month), "1901-01-01")
        view.select(CalendarEngine.date(2099, 12, 31)); view.moveSelection(1)
        XCTAssertEqual(CalendarEngine.key(view.selected), "2099-12-31")
        view.select(view.today); view.updateToday(CalendarEngine.date(2026, 10, 24))
        XCTAssertEqual(CalendarEngine.key(view.selected), "2026-10-24")
        view.select(CalendarEngine.date(2026, 10, 1)); view.updateToday(CalendarEngine.date(2026, 10, 25))
        XCTAssertEqual(CalendarEngine.key(view.selected), "2026-10-01")
        for english in [false, true] {
            view.updateLanguage(english); view.frame.size = CGSize(width: 640, height: 780); view.layoutSubtreeIfNeeded()
            let controls = view.subviews.compactMap { $0 as? NSControl }
            for control in controls { XCTAssertTrue(view.bounds.contains(control.frame), "Outside content: \(control)") }
            let days = view.subviews.compactMap { $0 as? CalendarDayButton }
            XCTAssertEqual(days.count, 42)
            XCTAssertTrue(days.allSatisfy { $0.frame.height >= 58 })
            let toolbar = controls.filter { !($0 is NSTextField) && !($0 is CalendarDayButton) }
            for (index, control) in toolbar.enumerated() {
                for other in toolbar.dropFirst(index + 1) { XCTAssertFalse(control.frame.intersects(other.frame)) }
            }
        }
    }
}
