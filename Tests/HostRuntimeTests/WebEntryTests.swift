import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class WebEntryTests: XCTestCase {
    @MainActor func testTimestampSettingsAndLocalizedHomeSearch() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(), id = "official.timestamp"
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        var manifest = Manifest(id: id, name: "Unix时间戳", runtime: "web", entry: "index.html", capabilities: ["clipboard.writeText", "settings.read"])
        manifest.preparesClose = false
        host.runtime.manifests[id] = manifest
        host.runtime.states[id] = PluginState(installed: true, enabled: true)
        XCTAssertEqual(HostTools.entry(id), .window)
        XCTAssertNil(host.preferences.shortcuts[id])
        let window = HostWindow(host: host)
        defer { window.close() }
        func views(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(views) }
        func picker(_ key: String) throws -> Popup {
            try XCTUnwrap(views(try XCTUnwrap(window.contentView)).first { $0.identifier?.rawValue == "timestamp." + key } as? Popup)
        }
        for (language, query, title) in [("zh-CN", "timestamp", "Unix时间戳"), ("en", "时间戳", "Unix Timestamp")] {
            host.preferences.language = language
            host.runtime.broadcast(host.context)
            window.navigate("home")
            window.homeQuery = query
            window.updateHomeTools()
            let tiles = views(try XCTUnwrap(window.homeResults)).compactMap { $0 as? LauncherTile }
            XCTAssertEqual(tiles.map(\.id), [id])
            XCTAssertEqual(tiles.first?.accessibilityLabel(), title)
            window.navigate(id)
            XCTAssertEqual(Set(window.categories.keys), language == "en" ? ["Basic settings", "App shortcuts"] : ["基础设置", "应用快捷键"])
            for (key, initial, saved) in [("timeZone", "local", "America/New_York"), ("unit", "s", "ms")] {
                let control = try picker(key)
                XCTAssertEqual(control.choices[control.indexOfSelectedItem].1, language == "en" ? saved : initial)
                if language == "zh-CN" {
                    control.selectItem(at: try XCTUnwrap(control.choices.firstIndex { $0.1 == saved }))
                    control.changed()
                }
            }
        }
        XCTAssertEqual(host.runtime.settingsValues(id), ["timeZone": "America/New_York", "unit": "ms"])
        XCTAssertTrue(host.runtime.runs.isEmpty)
    }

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

        for name in ["json", "diff", "image-workbench", "sql", "timestamp"] {
            let id = "official." + name, package = host.runtime.package(id)
            try FileManager.default.createDirectory(at: package.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: sources.appendingPathComponent(name), to: package)
            for file in try FileManager.default.contentsOfDirectory(at: sources.appendingPathComponent("shared"), includingPropertiesForKeys: nil) {
                try FileManager.default.copyItem(at: file, to: package.appendingPathComponent(file.lastPathComponent))
            }
            let capabilities: [String]
            switch name {
            case "image-workbench": capabilities = ["file.export", "settings.open"]
            case "timestamp": capabilities = ["clipboard.writeText", "settings.read"]
            default: capabilities = ["clipboard.writeText"]
            }
            var manifest = Manifest(id: id, name: name, runtime: "web", entry: "index.html", capabilities: capabilities)
            if name == "image-workbench" || name == "timestamp" { manifest.minimumHostVersion = "0.11.37" }
            if name == "timestamp" { manifest.preparesClose = false }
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
