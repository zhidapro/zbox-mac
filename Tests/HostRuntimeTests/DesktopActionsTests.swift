import AppKit
import ToolboxCore
import XCTest
@testable import zBox

@MainActor
final class DesktopActionsTests: XCTestCase {
    private let layout = "official.layout"
    private let appSwitch = "official.switch"

    func testPanelRequestsMustBelongToTheOpenSessionAndCannotSupplyATarget() {
        let panel = DesktopPanel(target: nil)
        let action = Message("desktop.request", ["panel": panel.token, "action": "left"])
        XCTAssertEqual(panel.selection(action, id: layout, appPaths: [:]), "left")
        XCTAssertNil(DesktopPanel(target: nil).selection(action, id: layout, appPaths: [:]))
        XCTAssertNil(panel.selection(action, id: appSwitch, appPaths: [:]))
        XCTAssertNil(panel.selection(action, id: "official.reply", appPaths: [:]))
        var forged = action
        forged.values["targetPID"] = "123"
        XCTAssertNil(panel.selection(forged, id: layout, appPaths: [:]))
        forged = action
        forged.values["action"] = "AXRaise"
        XCTAssertNil(panel.selection(forged, id: layout, appPaths: [:]))
    }

    func testSwitchSelectionResolvesOnlyAnExistingHostPreference() {
        let panel = DesktopPanel(target: nil)
        let key = appSwitch + ":com.example.app"
        let path = "/Applications/Example.app"
        let paths = [key: path, "unrelated": path]
        let request = Message("desktop.request", ["panel": panel.token, "action": key])
        XCTAssertEqual(panel.selection(request, id: appSwitch, appPaths: paths), path)
        XCTAssertNil(panel.selection(request, id: appSwitch, appPaths: [:]))
        for key in [path, "unrelated", "official.switch:com.example.other"] {
            var other = request
            other.values["action"] = key
            XCTAssertNil(panel.selection(other, id: appSwitch, appPaths: paths))
        }
    }

    func testOnlyLegacyLayoutSkipsStartingItsOwnHoverMonitor() {
        let business = URL(fileURLWithPath: "/business")
        let session = URL(fileURLWithPath: "/session")
        for (id, version, legacy, expected) in [
            (layout, "3.4.18", true, session), (layout, "3.4.19", false, business),
            (layout, "3.10.0", false, business), (appSwitch, "3.4.16", true, business),
            (appSwitch, "3.4.17", false, business), ("official.clipboard", "1.0.0", false, business)
        ] {
            let manifest = Manifest(id: id, name: id, runtime: "native", entry: "app", capabilities: [], version: version)
            XCTAssertEqual(DesktopActions.legacy(manifest), legacy)
            XCTAssertEqual(DesktopActions.configurationRoot(manifest, business: business, session: session), expected)
        }
    }

    func testNoMonitoringBeforeStartupAndNoWindowControlForUnverifiedProcess() throws {
        _ = NSApplication.shared
        let host = HostApp()
        let desktop = host.desktopActions
        desktop.synchronize()
        desktop.requestLayoutAccess()
        XCTAssertFalse(desktop.hoverPermitted)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        host.runtime = runtime
        host.testing = Channel(input: .nullDevice, output: .nullDevice)
        let run = try PluginRun(entry: URL(fileURLWithPath: "/bin/cat"), directory: root, windowStateDirectory: root)
        defer {
            run.timers.values.forEach { $0.cancel() }
            run.process.terminate()
            run.process.waitUntilExit()
        }
        runtime.states[layout] = PluginState(installed: true, enabled: true)
        runtime.runs[layout] = run
        try PluginSettingsFile(root: runtime.businessRoot(layout)).patch(["hoverEnabled": "true"])
        for (version, command, response) in [("3.4.18", "inspect", "metrics"), ("3.4.19", "layout", "desktop.prepared")] {
            runtime.manifests[layout] = Manifest(id: layout, name: layout, runtime: "native", entry: "app",
                                                 capabilities: ["window.arrange"], version: version)
            run.ready = false
            var result: Message?
            XCTAssertTrue(desktop.invoke(run, id: layout, action: "layout", values: ["targetPID": String(getpid()), "action": "left"]) { result = $0 })
            let pending = try XCTUnwrap(run.queued.last)
            XCTAssertEqual(pending.action, command)
            run.queued.removeAll()
            run.ready = true
            desktop.synchronize()
            XCTAssertFalse(desktop.hoverPermitted)
            run.received(Message(response, id: pending.id))
            XCTAssertEqual(result?.action, "cancelled")
        }
    }
}
