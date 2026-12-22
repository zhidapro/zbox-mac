import XCTest
import ToolboxCore
@testable import zBox

final class DataRootTests: XCTestCase {
    private let fm = FileManager.default

    private func supportDirectory(in directory: URL? = nil) throws -> URL {
        let support = (directory ?? fm.temporaryDirectory).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: support) }
        return support
    }

    private func start(in support: URL) throws -> PluginRuntime {
        let root = try PluginRuntime.resolveDataRoot(in: support, override: nil, environment: [:], beta: false)
        return try PluginRuntime(dataRootOverride: root, hostVersionOverride: "2.0.0", startUsageTimer: false)
    }

    func testNewProfileStartsInZBoxAndRemembersSkippingWelcome() throws {
        let support = try supportDirectory()
        let runtime = try start(in: support)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: support.path), ["ZBox"])
        XCTAssertTrue(runtime.needsWelcome)
        try runtime.finishWelcome()
        XCTAssertFalse(try start(in: support).needsWelcome)
    }

    func testUpgradeRenamesStoredDirectoryAndKeepsInstalledAppsAndUsage() throws {
        let support = try supportDirectory()
        let old = support.appendingPathComponent("zBox")
        let id = "official.switch", relative = "plugins/\(id)/current"
        let package = old.appendingPathComponent(relative)
        let business = old.appendingPathComponent("business/\(id)")
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        try fm.createDirectory(at: business, withIntermediateDirectories: true)
        let manifest = Manifest(id: id, name: "Switch", runtime: "native", entry: "app", capabilities: [], version: "1.0.7")
        try JSONEncoder().encode(manifest).write(to: package.appendingPathComponent("manifest.json"))
        try Data("plugin".utf8).write(to: package.appendingPathComponent("app"))
        try Data("retained".utf8).write(to: business.appendingPathComponent("settings.json"))
        let state = PluginState(installed: true, enabled: false, packagePath: relative, version: manifest.version)
        try JSONEncoder().encode([id: state]).write(to: old.appendingPathComponent("registry.json"))
        try UsageStore(url: old.appendingPathComponent("usage-statistics.sqlite")).performed(id, name: "Switch")

        for _ in 0..<2 {
            let runtime = try start(in: support)
            // A path existence check alone does not distinguish the two spellings on default APFS.
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: support.path), ["ZBox"])
            XCTAssertFalse(runtime.needsWelcome)
            XCTAssertEqual(runtime.states[id]?.installed, true)
            XCTAssertEqual(runtime.states[id]?.enabled, false)
            XCTAssertEqual(runtime.manifests[id]?.version, manifest.version)
            XCTAssertEqual(try Data(contentsOf: runtime.businessRoot(id).appendingPathComponent("settings.json")), Data("retained".utf8))
            XCTAssertEqual(try runtime.usage.snapshot()[id]?.count, 1)
        }
    }

    func testPrototypeMigratesOnlyWhenThereIsNoNewerProfile() throws {
        let support = try supportDirectory()
        let prototype = support.appendingPathComponent("ZhidaToolsPrototype")
        try fm.createDirectory(at: prototype, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: prototype.appendingPathComponent("registry.json"))
        XCTAssertFalse(try start(in: support).needsWelcome)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: support.path), ["ZBox"])
        try fm.createDirectory(at: prototype, withIntermediateDirectories: true)
        XCTAssertFalse(try start(in: support).needsWelcome)
        XCTAssertTrue(fm.fileExists(atPath: prototype.path))
    }

    func testDistinctProfilesAreNeverMergedOrOverwritten() throws {
        let volume = ProcessInfo.processInfo.environment["ZBOX_CASE_SENSITIVE_TMP"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let support = try supportDirectory(in: volume)
        let current = support.appendingPathComponent("ZBox"), old = support.appendingPathComponent("zBox")
        try fm.createDirectory(at: current, withIntermediateDirectories: true)
        try XCTSkipIf(fm.fileExists(atPath: old.path), "Requires a case-sensitive volume")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: current.appendingPathComponent("registry.json"))
        let marker = old.appendingPathComponent("legacy")
        try Data("old".utf8).write(to: marker)
        XCTAssertFalse(try start(in: support).needsWelcome)
        XCTAssertEqual(try Data(contentsOf: marker), Data("old".utf8))
        XCTAssertFalse(fm.fileExists(atPath: current.appendingPathComponent("legacy").path))
    }

    func testBetaAndOverridesLeaveExistingProfileUntouched() throws {
        let support = try supportDirectory()
        try fm.createDirectory(at: support.appendingPathComponent("zBox"), withIntermediateDirectories: true)
        let custom = support.appendingPathComponent("custom"), explicit = support.appendingPathComponent("explicit")
        let env = ["TOOLBOX_DATA_ROOT": custom.path]
        XCTAssertEqual(try PluginRuntime.resolveDataRoot(in: support, override: explicit, environment: env, beta: false), explicit)
        XCTAssertEqual(try PluginRuntime.resolveDataRoot(in: support, override: nil, environment: env, beta: true).path, custom.path)
        XCTAssertEqual(try PluginRuntime.resolveDataRoot(in: support, override: nil, environment: [:], beta: true).lastPathComponent, "zBox-Beta")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: support.path), ["zBox"])
    }

    func testLightAppsPreferHostDirectoryAndFallBackToZBox() throws {
        let business = try supportDirectory().appendingPathComponent("business/official.recorder")
        let env = ["TOOLBOX_WINDOW_STATE_DIRECTORY": business.appendingPathComponent("windows").path]
        XCTAssertEqual(ApplicationData.businessDirectory(for: "official.recorder", environment: env).path, business.path)
        let fallback = ApplicationData.businessDirectory(for: "official.recorder", environment: [:])
        XCTAssertTrue(fallback.path.hasSuffix("/Application Support/ZBox/business/official.recorder"))
    }
}
