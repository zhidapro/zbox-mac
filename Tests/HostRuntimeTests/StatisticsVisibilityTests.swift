import AppKit
import XCTest
import ToolboxCore
@testable import zBox

@MainActor
final class StatisticsVisibilityTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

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
            let texts = descendants(body).compactMap { ($0 as? NSTextField)?.stringValue }
            let heading = try XCTUnwrap(texts.firstIndex(of: "Light app usage"))
            XCTAssertEqual(texts[heading + 1], titles[range.rawValue])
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
