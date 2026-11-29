import XCTest
import AppKit
import ToolboxCore
@testable import zBox

final class BackgroundAppsTests: XCTestCase {
    func fixture() throws -> (PluginRuntime,String,URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), seeds = root.appendingPathComponent("seeds"), id = "official.daily-reminder", folder = seeds.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try JSONEncoder().encode([String: PluginState]()).write(to: root.appendingPathComponent("registry.json"))
        var m = Manifest(id: id, name: "习惯提醒", runtime: "native", entry: "app", capabilities: [], version: "1.0.0")
        m.minimumHostVersion = "0.10.0"; m.background = NativeBackground(action: "reminders.start", enabledSetting: "backgroundReminders")
        m.actions = [PluginAction(id:"open",title:"Open"),PluginAction(id:"reminders.start",title:"Start",requiresUI:false)]
        try JSONEncoder().encode(m).write(to: folder.appendingPathComponent("manifest.json"))
        let log = root.appendingPathComponent("received.txt")
        try "#!/bin/sh\nprintf '%s\\n' '{\"version\":1,\"id\":\"ready\",\"action\":\"ready\",\"values\":{}}'\nwhile IFS= read -r line; do printf '%s\\n' \"$line\" >> '\(log.path)'; done\n".write(to: folder.appendingPathComponent("app"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o755], ofItemAtPath:folder.appendingPathComponent("app").path)
        let runtime = try PluginRuntime(dataRootOverride:root,bundledRoot:seeds,hostVersionOverride:"0.10.0"); try runtime.install(id,enabled:true)
        addTeardownBlock { runtime.runs.values.forEach { $0.process.terminate() } }
        return (runtime,id,log)
    }
    @MainActor func testInstallDoesNotRunAndExplicitPreferenceRestoresOnce() async throws {
        let (runtime,id,log) = try fixture()
        runtime.restoreBackgroundApps(); XCTAssertTrue(runtime.runs.isEmpty)
        _ = NSApplication.shared
        let host = HostApp(); host.runtime = runtime
        let window = HostWindow(host: host)
        defer { window.close(); withExtendedLifetime(host) {} }
        window.saveToolSetting(id, key: "backgroundReminders", value: "true")
        let received = expectation(description: "background action received")
        DispatchQueue.global().async {
            for _ in 0..<100 {
                if let text = try? String(contentsOf: log, encoding: .utf8), text.contains("reminders.start") { received.fulfill(); return }
                Thread.sleep(forTimeInterval: 0.03)
            }
        }
        await fulfillment(of: [received], timeout: 4)
        let pid = runtime.runs[id]?.process.processIdentifier; XCTAssertNotNil(pid)
        runtime.restoreBackgroundApps(); XCTAssertEqual(runtime.runs[id]?.process.processIdentifier,pid)
        let messages = try String(contentsOf:log,encoding:.utf8); XCTAssertTrue(messages.contains("reminders.start")); XCTAssertFalse(messages.contains("\"action\":\"open\""))
        XCTAssertThrowsError(try runtime.patchNativeSettings(id,values:["../outside":"true"]))
    }
    @MainActor func testReinstallDoesNotResumeRetainedBackgroundPreference() throws {
        let (runtime,id,_) = try fixture(); try runtime.patchNativeSettings(id,values:["backgroundReminders":"true"])
        runtime.states[id]?.installed = false
        try runtime.install(id); runtime.restoreBackgroundApps()
        XCTAssertTrue(runtime.runs.isEmpty); XCTAssertEqual(runtime.settingsValues(id)["backgroundReminders"], "false")
    }
    func testCorruptNativeSettingsRemainByteIdentical() throws {
        let (runtime, id, _) = try fixture()
        let root = runtime.businessRoot(id), url = root.appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let corrupt = Data("{truncated".utf8)
        try corrupt.write(to: url)
        XCTAssertThrowsError(try runtime.patchNativeSettings(id, values: ["backgroundReminders": "false"]))
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }

    func testSettingsPatchesPreserveUnknownKeysAndRejectOversizedMerge() throws {
        let (runtime, id, _) = try fixture()
        let business = runtime.businessRoot(id)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        let file = business.appendingPathComponent("settings.json")
        try Data("{\"futureKey\":\"legacy\"}".utf8).write(to: file)
        try runtime.patchNativeSettings(id, values: ["first": "1"])
        try runtime.patchNativeSettings(id, values: ["second": "2"])
        XCTAssertEqual(try PluginSettingsFile(root: business).values, ["futureKey": "legacy", "first": "1", "second": "2"])
        let before = try Data(contentsOf: file)
        XCTAssertThrowsError(try runtime.patchSettings(id, changes: ["large": String(repeating: "x", count: PluginSettingsFile.maximumBytes)]))
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    @MainActor func testFailedUninstallAllowsApprovedBackgroundToResume() throws {
        let (runtime, id, _) = try fixture()
        try runtime.patchNativeSettings(id, values: ["backgroundReminders": "true"])
        runtime.deferredBackgroundStarts.remove(id)
        let registry = runtime.dataRoot.appendingPathComponent("registry.json")
        try FileManager.default.removeItem(at: registry)
        try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: false)
        runtime.changed = { [weak runtime] in runtime?.restoreBackgroundApps() }
        runtime.uninstall(id) { XCTAssertFalse($0) }
        XCTAssertNotNil(runtime.failures[id])
        XCTAssertTrue(runtime.runs[id]?.process.isRunning == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: runtime.package(id).appendingPathComponent("app").path))
    }

    func testFailedReinstallPreservesSettingsAndPayload() throws {
        let (runtime, id, _) = try fixture()
        try runtime.patchNativeSettings(id, values: ["backgroundReminders": "true", "legacyOption": "retained"])
        let settings = runtime.businessRoot(id).appendingPathComponent("settings.json")
        let original = try Data(contentsOf: settings)
        runtime.states[id]?.installed = false
        try runtime.persist()
        let registry = runtime.dataRoot.appendingPathComponent("registry.json")
        try FileManager.default.removeItem(at: registry)
        try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: false)
        XCTAssertThrowsError(try runtime.install(id))
        XCTAssertEqual(try Data(contentsOf: settings), original)
        XCTAssertEqual(runtime.states[id]?.installed, false)
    }

    @MainActor func testDisabledAndUninstalledNeverRestore() throws {
        let (runtime,id,_) = try fixture(); try runtime.patchNativeSettings(id,values:["backgroundReminders":"true"])
        runtime.states[id]?.enabled = false; runtime.restoreBackgroundApps(); XCTAssertTrue(runtime.runs.isEmpty)
        runtime.states[id]?.installed = false; runtime.restoreBackgroundApps(); XCTAssertTrue(runtime.runs.isEmpty)
    }
}
