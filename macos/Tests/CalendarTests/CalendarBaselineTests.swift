import XCTest
import CalendarCore

final class CalendarBaselineTests: XCTestCase {
    func testExportWebBaseline() throws {
        guard let path = ProcessInfo.processInfo.environment["CALENDAR_BASELINE_OUTPUT"] else {
            throw XCTSkip("Set CALENDAR_BASELINE_OUTPUT to export the native migration baseline")
        }
        FileManager.default.createFile(atPath: path, contents: nil)
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        defer { try? file.close() }
        let engine = try CalendarEngine()
        var date = CalendarEngine.date(1901, 1, 1)
        while CalendarEngine.supported(date) {
            let day = engine.day(date)
            let row: [String: Any] = ["key": day.key, "lunarLabel": day.lunarLabel,
                "lunarDescription": day.lunarDescription, "lunarNumeric": day.lunarNumeric,
                "zodiac": day.zodiac, "events": day.events.map { ["name": $0.name, "english": $0.english] }]
            var data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
            data.append(10); try file.write(contentsOf: data)
            date = CalendarEngine.addingDays(1, to: date)
        }
    }
}
