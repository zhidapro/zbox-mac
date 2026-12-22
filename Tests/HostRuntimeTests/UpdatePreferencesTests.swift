import AppKit
import AppUpdates
import XCTest
import ToolboxUI
@testable import zBox

final class UpdatePreferencesTests: XCTestCase {
    func testNewAndLegacyPreferencesEnableAutomaticChecks() throws {
        XCTAssertEqual(Preferences().automaticUpdateChecks, true)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Preferences())) as? [String: Any])
        legacy.removeValue(forKey: "automaticUpdateChecks")
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertTrue(restored.automaticUpdateChecks != false)
    }

    @MainActor func testTogglePersistsAndDisabledChecksDoNotStart() throws {
        _ = NSApplication.shared
        let menu = NSApp.mainMenu, appearance = NSApp.appearance
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { NSApp.mainMenu = menu; NSApp.appearance = appearance; try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        host.preferences.menuBar = false
        host.preferences.lastAutomaticUpdateCheck = Date()
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        var changes = 0
        host.updater.changed = { changes += 1 }
        for language in ["zh-CN", "en"] {
            host.preferences.language = language
            window.navigate("general")
            let toggle = try XCTUnwrap(descendants(try XCTUnwrap(window.contentView)).first { $0.identifier?.rawValue == "general.automaticUpdateChecks" } as? Toggle)
            XCTAssertEqual(toggle.state, .on)
            toggle.performClick(nil)
            host.preferences = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: host.preferencesURL))
            XCTAssertEqual(host.preferences.automaticUpdateChecks, false)
            host.updater.check()
            XCTAssertEqual(changes, 0)
            XCTAssertEqual(host.updater.status, "")
            toggle.performClick(nil)
            host.preferences = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: host.preferencesURL))
            XCTAssertEqual(host.preferences.automaticUpdateChecks, true)
        }
    }

    @MainActor func testDailyChecksSurviveFailuresTogglesMidnightWakeAndRestart() async throws {
        _ = NSApplication.shared
        let menu = NSApp.mainMenu, appearance = NSApp.appearance
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { NSApp.mainMenu = menu; NSApp.appearance = appearance; try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        host.preferences.menuBar = false
        let midnight = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())))
        var date = midnight.addingTimeInterval(-1), requests = 0
        let fetch: (String, String) async throws -> AppRelease? = { _, _ in
            requests += 1
            throw UpdateError("Offline fixture")
        }
        host.updater = AppUpdater(host: host, now: { date }, checkRelease: fetch)
        defer { host.updater.stopAutomaticChecks() }
        func finishCheck(_ updater: AppUpdater, action: () -> Void) async {
            let finished = expectation(description: "Update attempt completed")
            var changes = 0
            updater.changed = { changes += 1; if changes == 2 { finished.fulfill() } }
            action()
            await fulfillment(of: [finished], timeout: 5)
            updater.changed = nil
        }
        host.preferences.automaticUpdateChecks = false
        host.updater.synchronizeAutomaticChecks(); host.updater.check()
        XCTAssertNil(host.preferences.lastAutomaticUpdateCheck)
        XCTAssertEqual(requests, 0)
        host.preferences.automaticUpdateChecks = true
        await finishCheck(host.updater) {
            host.updater.synchronizeAutomaticChecks()
            host.updater.check() // An overlapping trigger must not start another request.
        }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(host.preferences.lastAutomaticUpdateCheck, date)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: host.preferencesURL)).lastAutomaticUpdateCheck, date)
        host.updater.check()
        host.preferences.automaticUpdateChecks = false; host.updater.synchronizeAutomaticChecks()
        host.preferences.automaticUpdateChecks = true; host.updater.synchronizeAutomaticChecks()
        XCTAssertEqual(requests, 1)

        date = midnight
        await finishCheck(host.updater) {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        }
        XCTAssertEqual(requests, 2)
        host.updater.check()
        XCTAssertEqual(requests, 2)
        host.updater.stopAutomaticChecks()
        let restarted = HostApp(); restarted.runtime = host.runtime
        restarted.preferences = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: host.preferencesURL))
        restarted.updater = AppUpdater(host: restarted, now: { date }, checkRelease: fetch)
        defer { restarted.updater.stopAutomaticChecks() }
        restarted.updater.synchronizeAutomaticChecks()
        XCTAssertEqual(requests, 2)
        restarted.updater.stopAutomaticChecks()
        date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: date))
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(restarted.preferences.lastAutomaticUpdateCheck, midnight)
        XCTAssertEqual(host.preferences.lastAutomaticUpdateCheck, midnight)
        await finishCheck(restarted.updater) { restarted.updater.synchronizeAutomaticChecks() }
        XCTAssertEqual(requests, 3)
    }
}
