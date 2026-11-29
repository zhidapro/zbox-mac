import AppKit
import InputSourceCore
import ToolboxCore
import XCTest
@testable import zBox

@MainActor
final class InputRuleSearchTests: XCTestCase {
    func testVisibleCardsUsePageSnapshotAndReloadOnReopen() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(), id = "official.input-source"
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        host.runtime.states[id] = PluginState(installed: true, enabled: false)
        let store = InputSourceStore(root: host.runtime.businessRoot(id))
        let rules = (0..<100).map { index in
            InputSourceRule(bundleID: "example.rule.\(index)", appName: "Rule \(index)", appPath: "",
                            inputSourceID: "example.unavailable", inputSourceName: "Example source")
        }
        try store.save(rules)
        let window = HostWindow(host: host)
        defer { window.close() }
        window.navigate(id); window.orderFront(nil)
        let content = try XCTUnwrap(window.contentView)
        func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            return view.subviews.lazy.compactMap(table).first
        }
        func containsEdit(_ view: NSView, id: String) -> Bool {
            if view.identifier?.rawValue == "input-source.rules.edit." + id {
                return !view.bounds.intersection(view.visibleRect).isEmpty
            }
            return view.subviews.contains { containsEdit($0, id: id) }
        }
        func waitForRow(_ id: String, in table: NSTableView) -> Bool {
            let deadline = Date().addingTimeInterval(2)
            repeat {
                window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded()
                if containsEdit(table, id: id) { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            } while Date() < deadline
            return false
        }
        window.selectCategory(window.t("应用数据", "App data"))
        let original = try XCTUnwrap(table(in: content))
        XCTAssertEqual(original.numberOfRows, 100)
        XCTAssertTrue(waitForRow(rules[0].bundleID, in: original))
        try store.save([rules[4]])
        let search = NSSearchField()
        search.stringValue = "Rule 99"; window.searchInputRules(search)
        XCTAssertEqual(original.numberOfRows, 1)
        XCTAssertTrue(waitForRow(rules[99].bundleID, in: original))
        search.stringValue = "absent"; window.searchInputRules(search)
        XCTAssertEqual(original.numberOfRows, 0)
        search.stringValue = ""; window.searchInputRules(search)
        XCTAssertEqual(original.numberOfRows, 100)
        XCTAssertTrue(waitForRow(rules[0].bundleID, in: original))
        window.navigate("home"); window.navigate(id)
        window.selectCategory(window.t("应用数据", "App data"))
        let reopened = try XCTUnwrap(window.contentView.flatMap(table))
        XCTAssertEqual(reopened.numberOfRows, 1)
        XCTAssertTrue(waitForRow(rules[4].bundleID, in: reopened))
        XCTAssertTrue(host.runtime.runs.isEmpty)
    }
}
