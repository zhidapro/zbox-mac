import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class NotesExportEntryTests: XCTestCase {
    @MainActor func testHomeOpensAndReusesNotesWindowAndRespectsDisabledState() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root, hostVersionOverride: "0.11.13")
        let id = "official.notes-export"
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("NotesExportPlugin")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))
        let manifest = Manifest(id: id, name: "导出备忘录", runtime: "native", entry: "tool", capabilities: [])
        host.runtime.manifests[id] = manifest; host.runtime.states[id] = PluginState(installed: true, enabled: true)
        host.hotkeys = Hotkeys()
        host.preferences.shortcuts[id] = Binding(code: 119, flags: NSEvent.ModifierFlags([.command, .control, .option]).rawValue, display: "⌃ ⌥ ⌘ End")
        host.updateHotkeys()
        let shortcut = host.shortcutNumber(id)
        XCTAssertNotNil(host.hotkeys.refs[shortcut]); XCTAssertNotNil(host.hotkeys.actions[shortcut])
        let run = try PluginRun(entry: executable, directory: root, windowStateDirectory: root.appendingPathComponent("window-state"))
        defer { if run.process.isRunning { run.process.terminate() } }
        host.runtime.runs[id] = run
        var windowNumber: String?
        for attempt in 0..<2 {
            let opened = expectation(description: "Home opens the note exporter")
            run.onEvent = { message in
                guard ["opened", "error"].contains(message.action) else { return }
                XCTAssertEqual(message.action, "opened"); opened.fulfill()
            }
            if attempt == 0 { host.launchHomeTool(id) } else { host.hotkeys.actions[shortcut]?() }
            await fulfillment(of: [opened], timeout: 10)
            run.onEvent = nil
            let inspected = expectation(description: "Same window is reused")
            run.send(Message("inspect")) { message in
                XCTAssertEqual(message.values["windows"], "1")
                if let windowNumber { XCTAssertEqual(message.values["windowNumber"], windowNumber) }
                else { windowNumber = message.values["windowNumber"] }
                inspected.fulfill()
            }
            await fulfillment(of: [inspected], timeout: 5)
        }
        let stopped = expectation(description: "Stop")
        run.stop { stopped.fulfill() }
        await fulfillment(of: [stopped], timeout: 5)
        host.runtime.runs[id] = nil; host.runtime.states[id]?.enabled = false
        host.updateHotkeys()
        XCTAssertNil(host.hotkeys.refs[shortcut]); XCTAssertNil(host.hotkeys.actions[shortcut])
        host.launchHomeTool(id)
        XCTAssertNil(host.runtime.runs[id]); XCTAssertEqual(host.runtime.states[id]?.enabled, false)
        host.performShortcut(id)
        XCTAssertNil(host.runtime.runs[id]); XCTAssertEqual(host.runtime.states[id]?.enabled, false)
    }
}
