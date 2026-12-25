import AppKit
import XCTest
import ToolboxCore
@testable import zBox

@MainActor
final class StatisticsVisibilityTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] {
        // Reordering arranged rows doesn't necessarily change their drawing order.
        let children = (view as? NSStackView)?.arrangedSubviews ?? view.subviews
        return [view] + children.flatMap(descendants)
    }

    func testUsageDetailsFollowSelectedRangeAndClipOverlappingSessions() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice); host.preferences.language = "en"
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.11.0")
        let id = "test.ranged", empty = "test.empty"
        host.runtime.states[id] = PluginState(installed: true, enabled: false)
        host.runtime.states[empty] = PluginState(installed: true, enabled: false)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let now = today.addingTimeInterval(12 * 3600)
        for (days, duration) in [(-730, 60), (-180, 50), (-60, 40), (-14, 30), (-2, 20)] {
            let start = calendar.date(byAdding: .day, value: days, to: now)!
            try host.runtime.usage.opened(id, name: "Ranged app", at: start)
            try host.runtime.usage.closed(id, at: start.addingTimeInterval(Double(duration)))
        }
        try host.runtime.usage.opened(id, name: "Ranged app", at: today.addingTimeInterval(-60))
        try host.runtime.usage.closed(id, at: today.addingTimeInterval(60))
        try host.runtime.usage.opened(id, name: "Ranged app", at: now.addingTimeInterval(-10))
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        let counts = [1, 3, 4, 5, 6, 7]
        let durations: [TimeInterval] = [70, 150, 180, 220, 270, 330]
        let titles = ["Today", "Last 7 days", "Last 30 days", "Last 90 days", "Last year", "All time"]
        for range in UsageRange.allCases {
            window.usageRange = range
            let body = NSStackView(); window.statistics(body, header: NSStackView(), now: now)
            let labels = descendants(body).compactMap { $0 as? NSTextField }
            let texts = labels.map(\.stringValue)
            let heading = try XCTUnwrap(texts.firstIndex(of: "Light app usage"))
            XCTAssertEqual(labels[heading + 1].toolTip, titles[range.rawValue])
            let expected = DateIntervalFormatter()
            expected.locale = Locale(identifier: "en_US")
            expected.dateStyle = .medium
            expected.timeStyle = .none
            let earliest = calendar.date(byAdding: .day, value: -730, to: now)!
            let start = range.start(at: now, earliest: earliest, calendar: calendar)
            XCTAssertEqual(texts[heading + 1], expected.string(from: start, to: now), "\(range)")
            let row = try XCTUnwrap(texts.firstIndex(of: "Ranged app"))
            XCTAssertEqual(texts[row + 1], String(counts[range.rawValue]), "\(range)")
            XCTAssertEqual(texts[row + 2], window.usageDuration(durations[range.rawValue]), "\(range)")
            let opens = try XCTUnwrap(texts.firstIndex(of: "Opens"))
            let duration = try XCTUnwrap(texts.firstIndex(of: "Time open"))
            XCTAssertEqual(texts[row + 1], texts[opens + 1])
            XCTAssertEqual(texts[row + 2], texts[duration + 1])
            let emptyRow = try XCTUnwrap(texts.firstIndex(of: empty))
            XCTAssertEqual(Array(texts[(emptyRow + 1)...(emptyRow + 3)]), ["0", "0s", "Never used"])
        }
    }

    func testSelectedAppChangesMetricsButKeepsAllDetailRowsInLastUsedOrder() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice); host.preferences.language = "zh-CN"
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.11.0")
        let recent = "test.recent", frequent = "test.frequent"
        for id in [recent, frequent] { host.runtime.states[id] = PluginState(installed: true, enabled: true) }
        let calendar = Calendar.current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 3, hour: 12)))
        try host.runtime.usage.performed(frequent, name: "常用", at: now.addingTimeInterval(-7200))
        try host.runtime.usage.opened(frequent, name: "常用", at: now.addingTimeInterval(-3600))
        try host.runtime.usage.closed(frequent, at: now.addingTimeInterval(-3120))
        try host.runtime.usage.performed(recent, name: "最近", at: now.addingTimeInterval(-300))
        let window = HostWindow(host: host)
        defer { window.close() }
        window.usageRange = .week
        window.usagePlugin = frequent
        let body = NSStackView(), header = NSStackView()
        window.statistics(body, header: header, now: now)
        let picker = try XCTUnwrap(descendants(header).compactMap { $0 as? NSPopUpButton }.first)
        XCTAssertEqual(picker.titleOfSelectedItem, "常用")
        XCTAssertEqual(picker.itemTitles, ["全部轻应用", "最近", "常用"])
        let summary = try XCTUnwrap(window.statisticsPanel?.arrangedSubviews.first)
        let fields = descendants(summary).compactMap { $0 as? NSTextField }
        func metric(_ text: String) throws -> NSAttributedString {
            let value = try XCTUnwrap(fields.first { $0.stringValue == text }, text)
            XCTAssertFalse(value.isSelectable, text)
            return value.attributedStringValue
        }
        let count = try metric("2 次")
        _ = try metric("8 分")
        let lastUsed = try metric("1 月 3 日  11:00")
        let numberFont = try XCTUnwrap(count.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        lastUsed.enumerateAttribute(.font, in: NSRange(location: 0, length: lastUsed.length)) { font, _, _ in
            XCTAssertEqual(font as? NSFont, numberFont)
        }
        let texts = descendants(body).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(texts.contains("2025 年 12 月 28 日至 2026 年 1 月 3 日"))
        let first = try XCTUnwrap(texts.firstIndex(of: "最近"))
        let second = try XCTUnwrap(texts.firstIndex(of: "常用"))
        XCTAssertLessThan(first, second)
        XCTAssertEqual(Array(texts[first + 1 ... first + 2]), ["1", "0 秒"])
        XCTAssertEqual(Array(texts[second + 1 ... second + 2]), ["2", "8 分"])
    }

    func testStatisticsExcludeUninstalledAppsAndRestoreTheirHistoryOnReinstall() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice); host.preferences.language = "en"
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.11.0")
        let installed = "test.installed", removed = "test.removed"
        host.runtime.states[installed] = PluginState(installed: true, enabled: false)
        host.runtime.states[removed] = PluginState(installed: false, enabled: false)
        try host.runtime.usage.performed(installed, name: "Installed app")
        for _ in 0..<3 { try host.runtime.usage.performed(removed, name: "Removed app") }
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }

        func render() -> ([String], [String]) {
            let body = NSStackView(), header = NSStackView(); window.statistics(body, header: header)
            let views = descendants(body)
            return (views.compactMap { ($0 as? NSTextField)?.stringValue },
                    descendants(header).compactMap { $0 as? NSPopUpButton }.flatMap { $0.itemArray.compactMap { $0.representedObject as? String } })
        }

        window.usagePlugin = removed
        var (texts, choices) = render()
        XCTAssertNil(window.usagePlugin)
        XCTAssertEqual(choices, [installed])
        XCTAssertTrue(texts.contains("Installed app")); XCTAssertFalse(texts.contains("Removed app"))
        let opens = try XCTUnwrap(texts.firstIndex(of: "Opens"))
        XCTAssertEqual(texts[opens + 1], "1")
        XCTAssertEqual(try host.runtime.usage.snapshot()[removed]?.count, 3)

        host.runtime.states[removed]?.installed = true
        (texts, choices) = render()
        XCTAssertEqual(Set(choices), Set([installed, removed]))
        XCTAssertTrue(texts.contains("Removed app"))
        let restoredOpens = try XCTUnwrap(texts.firstIndex(of: "Opens"))
        XCTAssertEqual(texts[restoredOpens + 1], "4")
    }
}
