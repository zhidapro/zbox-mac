import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class WechatEditorEntryTests: XCTestCase {
    @MainActor func testHomeEntryReusesWindowAndDisabledEntryDoesNotLaunch() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root, hostVersionOverride: "0.11.19")
        let id = "official.wechat-editor", package = host.runtime.package(id)
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("WebTools")
        try FileManager.default.createDirectory(at: package.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sources.appendingPathComponent("wechat-editor"), to: package)
        try FileManager.default.copyItem(at: sources.appendingPathComponent("shared/skin.css"), to: package.appendingPathComponent("skin.css"))
        var manifest = Manifest(id: id, name: "公众号排版", runtime: "web", entry: "index.html", capabilities: ["archive.manage", "clipboard.writeRichText", "network.image"])
        manifest.minimumHostVersion = "0.11.19"
        try JSONEncoder().encode(manifest).write(to: package.appendingPathComponent("manifest.json"))
        host.runtime.manifests[id] = manifest; host.runtime.states[id] = PluginState(installed: true, enabled: true)
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("WebContainer")
        let run = try PluginRun(entry: executable, directory: root, windowStateDirectory: root.appendingPathComponent("window-state"))
        defer { if run.process.isRunning { run.process.terminate() } }
        host.runtime.runs[id] = run
        var windowNumber: String?
        for fromShortcut in [false, true, true] {
            let opened = expectation(description: "open window")
            run.onEvent = { message in if message.action == "opened" { opened.fulfill() } }
            if fromShortcut { host.performShortcut(id) } else { host.launchHomeTool(id) }
            await fulfillment(of: [opened], timeout: 10); run.onEvent = nil
            let inspected = expectation(description: "same window")
            run.send(Message("inspect")) { message in
                XCTAssertEqual(message.values["windows"], "1")
                if let windowNumber { XCTAssertEqual(message.values["windowNumber"], windowNumber) }
                else { windowNumber = message.values["windowNumber"] }
                inspected.fulfill()
            }
            await fulfillment(of: [inspected], timeout: 10)
        }
        host.runtime.states[id]?.enabled = false
        host.runtime.runs[id] = nil
        host.launchHomeTool(id)
        XCTAssertNil(host.runtime.runs[id])
        host.performShortcut(id)
        XCTAssertNil(host.runtime.runs[id])
    }
}
