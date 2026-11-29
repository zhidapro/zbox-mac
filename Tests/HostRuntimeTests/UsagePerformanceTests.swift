import AppKit
import QuartzCore
import XCTest
import ToolboxCore
@testable import zBox

@MainActor
final class UsagePerformanceTests: XCTestCase {
    /// Opt-in because this opens a real window and the timing gates require an optimized build.
    func testTenAppsAndOneHundredThousandSessions() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ZBOX_USAGE_BENCHMARK"] == "1")
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let now = Date(), seconds = now.timeIntervalSinceReferenceDate
        let ids = (0..<10).map { "bench.app-\($0)" }
        let sessions = (0..<10_000).map { index -> [String: Double] in
            let opened = seconds - 88 * 86400 + Double(index * 750)
            return ["opened": opened, "end": opened + 30]
        }
        let legacy = Dictionary(uniqueKeysWithValues: ids.map { ($0, ["name": $0, "sessions": sessions] as [String: Any]) })
        try JSONSerialization.data(withJSONObject: legacy).write(to: root.appendingPathComponent("usage-statistics.json"))
        let host = HostApp(); host.preferences.language = "en"; host.testing = Channel(input: .nullDevice, output: .nullDevice)
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root, hostVersionOverride: "0.11.53")
        ids.forEach { host.runtime.states[$0] = PluginState(installed: true, enabled: false) }
        let records = try host.runtime.usage.snapshot(at: now)
        var aggregation: [Double] = [], display: [Double] = []
        func ms() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
        for _ in 0..<25 {
            let start = ms(), report = UsageStatistics.report(records, selected: nil, range: .quarter, now: now)
            aggregation.append(ms() - start)
            XCTAssertEqual(report.buckets.reduce(0) { $0 + $1.count }, 100_000)
            XCTAssertEqual(report.buckets.reduce(0) { $0 + $1.duration }, 3_000_000, accuracy: 0.01)
            XCTAssertEqual(report.details.values.reduce(0) { $0 + $1.count }, 100_000)
        }
        let window = HostWindow(host: host); host.window = window
        window.makeKeyAndOrderFront(nil); window.navigate("statistics")
        defer { host.window = nil; window.orderOut(nil); window.close() }
        func buttons(_ view: NSView) -> [NSButton] {
            view.subviews.compactMap { $0 as? NSButton } + view.subviews.flatMap(buttons)
        }
        let controls = buttons(try XCTUnwrap(window.contentView))
        let week = try XCTUnwrap(controls.first { $0.title == "Last 7 days" })
        let quarter = try XCTUnwrap(controls.first { $0.title == "Last 90 days" })
        let originalPanel = window.statisticsPanel
        for i in 0..<64 {
            let button = i.isMultiple(of: 2) ? week : quarter
            let start = ms()
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
            // Flush AppKit layout, both real Swift Charts and the window's drawing transaction.
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded(); CATransaction.flush()
            let elapsed = ms() - start
            if i >= 4 { display.append(elapsed) }
            XCTAssertEqual(window.usageRange, i.isMultiple(of: 2) ? .week : .quarter)
            XCTAssertTrue(window.isVisible && originalPanel === window.statisticsPanel)
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
        }
        func measureCheckpoints(_ usage: UsageStore, history: Int) throws {
            try usage.opened(ids[0], name: ids[0], at: now)
            var checkpoints: [Double] = []
            let changedRows = usage.changedRows
            for tick in 1...40 {
                let start = ms()
                try usage.checkpoint(at: now.addingTimeInterval(Double(tick * 15)))
                checkpoints.append(ms() - start)
            }
            XCTAssertEqual(usage.changedRows - changedRows, 40)
            try usage.closed(ids[0], at: now.addingTimeInterval(600))
            let stopped = usage.changedRows
            for tick in 41...80 { try usage.checkpoint(at: now.addingTimeInterval(Double(tick * 15))) }
            XCTAssertEqual(usage.changedRows, stopped)
            print("Usage checkpoints: 40 active ticks, \(history) existing sessions, 40 changed rows; main-thread p95 \(checkpoints.sorted()[37]) ms; 40 idle ticks, zero changed rows")
        }
        let smallSessions = stride(from: 0, to: sessions.count, by: 10).map { sessions[$0] }
        let smallHistory = Dictionary(uniqueKeysWithValues: ids.map { ($0, ["name": $0, "sessions": smallSessions] as [String: Any]) })
        let small = root.appendingPathComponent("smaller")
        try FileManager.default.createDirectory(at: small, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: smallHistory).write(to: small.appendingPathComponent("usage-statistics.json"))
        try measureCheckpoints(UsageStore(url: small.appendingPathComponent("usage-statistics.sqlite")), history: 10_000)
        try measureCheckpoints(host.runtime.usage, history: 100_000)
        let median = aggregation.sorted()[aggregation.count / 2]
        let p95 = display.sorted()[Int(ceil(Double(display.count) * 0.95)) - 1]
        print("Usage benchmark: 100000 sessions / 10 apps / 90 days, aggregation median \(median) ms (n=25); visible range switch p95 \(p95) ms (n=60), samples \(display)")
        XCTAssertLessThanOrEqual(median, 50)
        XCTAssertLessThanOrEqual(p95, 100)
    }
}
