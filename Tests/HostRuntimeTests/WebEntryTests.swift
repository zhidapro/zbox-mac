import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class WebEntryTests: XCTestCase {
    @MainActor func testWebEditorsOpenFromHomeAndShortcutAndReuseWindow() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.testing = Channel()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root, hostVersionOverride: "0.11.37")
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("WebContainer")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("WebTools")

        for name in ["json", "diff", "image-workbench", "sql"] {
            let id = "official." + name, package = host.runtime.package(id)
            try FileManager.default.createDirectory(at: package.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: sources.appendingPathComponent(name), to: package)
            for file in try FileManager.default.contentsOfDirectory(at: sources.appendingPathComponent("shared"), includingPropertiesForKeys: nil) {
                try FileManager.default.copyItem(at: file, to: package.appendingPathComponent(file.lastPathComponent))
            }
            var manifest = Manifest(id: id, name: name, runtime: "web", entry: "index.html", capabilities: name == "image-workbench" ? ["file.export", "settings.open"] : ["clipboard.writeText"])
            if name == "image-workbench" { manifest.minimumHostVersion = "0.11.37" }
            try JSONEncoder().encode(manifest).write(to: package.appendingPathComponent("manifest.json"))
            host.runtime.manifests[id] = manifest
            host.runtime.states[id] = PluginState(installed: true, enabled: true)
            let run = try PluginRun(entry: executable, directory: root, windowStateDirectory: root.appendingPathComponent(name))
            defer { if run.process.isRunning { run.process.terminate() } }
            host.runtime.runs[id] = run
            var windowNumber: String?

            for entry in ["home", "shortcut", "open"] {
                let opened = expectation(description: "\(id) opens via \(entry)")
                run.onEvent = { message in
                    guard ["opened", "error"].contains(message.action) else { return }
                    XCTAssertEqual(message.action, "opened", "\(id): \(message.values)")
                    opened.fulfill()
                }
                if entry == "home" { host.launchHomeTool(id) }
                else if entry == "shortcut" { host.performShortcut(id) }
                else { host.openTool(id) }
                await fulfillment(of: [opened], timeout: 10)
                run.onEvent = nil
                let inspected = expectation(description: "Single reused editor window")
                run.send(Message("inspect")) { message in
                    XCTAssertEqual(message.values["windows"], "1", id)
                    if let windowNumber { XCTAssertEqual(message.values["windowNumber"], windowNumber) }
                    else { windowNumber = message.values["windowNumber"] }
                    inspected.fulfill()
                }
                await fulfillment(of: [inspected], timeout: 5)
                XCTAssertTrue(host.runtime.runs[id] === run)
                XCTAssertEqual(host.lastStatus, "")
            }

            let stopped = expectation(description: "Stop editor")
            run.stop { stopped.fulfill() }
            await fulfillment(of: [stopped], timeout: 5)
            host.runtime.runs[id] = nil
            host.runtime.states[id]?.enabled = false
            host.launchHomeTool(id)
            host.performShortcut(id)
            XCTAssertNil(host.runtime.runs[id])
            XCTAssertEqual(host.runtime.states[id]?.enabled, false)
            host.lastStatus = ""
        }
    }
}
