import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class CaptureWindowTests: XCTestCase {
    @MainActor func checkWindowVisibility(pluginID: String, routes: [(String, (HostApp) -> Void)]) throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.testing = Channel(input: .nullDevice, output: .nullDevice)
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.7.4")
        host.runtime.states[pluginID] = PluginState(installed: true, enabled: true)
        host.runtime.manifests[pluginID] = Manifest(id: pluginID, name: "Capture", runtime: "native", entry: "app", capabilities: [])
        // Hold the request before ready, so this tests dispatch without screen permissions or overlays.
        let run = try PluginRun(entry: URL(fileURLWithPath: "/bin/cat"), directory: root, windowStateDirectory: root)
        host.runtime.runs[pluginID] = run
        defer {
            run.replies.removeAll(); run.timers.values.forEach { $0.cancel() }
            run.process.terminate(); run.process.waitUntilExit()
        }
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        for page in ["home", "settings"] {
            window.navigate(page)
            for (name, trigger) in routes {
                for visible in [true, false] {
                    if visible { window.orderFrontRegardless() } else { window.orderOut(nil) }
                    XCTAssertEqual(window.isVisible, visible)
                    run.queued.removeAll()
                    trigger(host)
                    XCTAssertEqual(window.isVisible, visible, "\(page), \(name): capture must preserve host visibility")
                    XCTAssertEqual(run.queued.last?.action, pluginID == "official.screenshot" ? "capture" : "open")
                }
            }
        }
    }

    @MainActor func testScreenshotKeepsVisibleHostAvailableForCapture() throws {
        try checkWindowVisibility(pluginID: "official.screenshot", routes: [
            ("direct", { $0.capture() }),
            ("home", { $0.launchHomeTool("official.screenshot") }),
            ("shortcut", { $0.performShortcut("official.screenshot") })
        ])
    }

    @MainActor func testCapturePinKeepsVisibleHostAvailableForCapture() throws {
        try checkWindowVisibility(pluginID: "official.capture-pin", routes: [
            ("direct", { $0.openTool("official.capture-pin") }),
            ("shortcut", { $0.performShortcut("official.capture-pin") })
        ])
    }
}
