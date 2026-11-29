import XCTest
@testable import ToolboxCore

final class NativeBackgroundTests: XCTestCase {
    func manifest() -> Manifest {
        var m = Manifest(id: "example.habit", name: "Habit", runtime: "native", entry: "app", capabilities: [], version: "1.0.0")
        m.minimumHostVersion = "0.10.0"; m.actions = [PluginAction(id: "open", title: "Open"), PluginAction(id: "reminders.start", title: "Start", requiresUI: false)]
        m.background = NativeBackground(action: "reminders.start", enabledSetting: "backgroundReminders"); return m
    }
    func testRequiresDeclaredNonUIAndNonAgentAction() throws {
        var m = manifest(); XCTAssertNoThrow(try m.validateBackgroundConfiguration())
        m.actions?[1].agentCallable = true; XCTAssertThrowsError(try m.validateBackgroundConfiguration())
        m = manifest(); m.actions?[1].requiresUI = true; XCTAssertThrowsError(try m.validateBackgroundConfiguration())
        m = manifest(); m.background?.action = "open"; XCTAssertThrowsError(try m.validateBackgroundConfiguration())
        m = manifest(); m.background?.enabledSetting = "../other"; XCTAssertThrowsError(try m.validateBackgroundConfiguration())
        m = manifest(); m.minimumHostVersion = "0.9.1"; XCTAssertThrowsError(try m.validateBackgroundConfiguration())
    }
    func testOldManifestsAndVersionBoundary() throws {
        let old = Manifest(id: "example.old", name: "Old", runtime: "native", entry: "app", capabilities: [])
        XCTAssertNoThrow(try old.validateBackgroundConfiguration()); XCTAssertNil(try JSONDecoder().decode(Manifest.self, from: JSONEncoder().encode(old)).background)
        XCTAssertNotNil(PluginCompatibility.issue(manifest(), hostVersion: "0.9.1")); XCTAssertNil(PluginCompatibility.issue(manifest(), hostVersion: "0.10.0"))
    }
}
