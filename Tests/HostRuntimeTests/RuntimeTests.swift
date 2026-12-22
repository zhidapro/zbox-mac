import XCTest
import ToolboxCore
@testable import zBox

final class RuntimeTests: XCTestCase {
    func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }; return root
    }
    @MainActor func testFinalReplyIsDeliveredBeforeProcessExitFailure() async throws {
        let root = try folder(), entry = root.appendingPathComponent("reply.sh")
        let script = "#!/bin/sh\nprintf '%s\\n' '{\"version\":1,\"id\":\"ready\",\"action\":\"ready\",\"values\":{}}'\nread -r request\nprintf '%s\\n' '{\"version\":1,\"id\":\"action\",\"action\":\"activated\",\"values\":{}}'\n"
        try script.write(to: entry, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: entry.path)
        for _ in 0..<15 {
            let reply = expectation(description: "reply"), exit = expectation(description: "exit")
            let run = try PluginRun(entry: entry, directory: root, windowStateDirectory: root)
            run.onExit = { _ in exit.fulfill() }
            run.send(Message("activate", id: "action")) { message in XCTAssertEqual(message.action, "activated"); reply.fulfill() }
            await fulfillment(of: [reply, exit], timeout: 5)
            XCTAssertTrue(run.replies.isEmpty)
        }
    }
    @MainActor func testIdleStopWaitsForOutstandingRequest() async throws {
        let root = try folder(), entry = root.appendingPathComponent("idle.sh")
        let script = """
        #!/bin/sh
        printf '%s\\n' '{"version":1,"id":"ready","action":"ready","values":{}}'
        read -r request
        sleep 0.4
        printf '%s\\n' '{"version":1,"id":"action","action":"activated","values":{}}'
        read -r stop
        """
        try script.write(to: entry, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: entry.path)
        let run = try PluginRun(entry: entry, directory: root, windowStateDirectory: root, idleTimeout: 0.2)
        addTeardownBlock { if run.process.isRunning { run.process.terminate() } }
        let reply = expectation(description: "action completes")
        let exit = expectation(description: "idle process exits")
        run.onExit = { _ in exit.fulfill() }
        run.send(Message("activate", id: "action")) { message in
            XCTAssertEqual(message.action, "activated")
            XCTAssertFalse(run.stopping)
            reply.fulfill()
        }
        await fulfillment(of: [reply, exit], timeout: 5, enforceOrder: true)
        XCTAssertTrue(run.stopping)
    }
    func testLegacyPathMigrationRetainsInstalledVersionAndData() throws {
        let root = try folder(), seeds = root.appendingPathComponent("seeds"), id = "official.switch"
        let old = root.appendingPathComponent("plugins/\(id)/0.2.0")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        var manifest = Manifest(id: id, name: "Switch", runtime: "native", entry: "app", capabilities: [], version: "1.0.7")
        manifest.hostProtocol = 1
        try JSONEncoder().encode(manifest).write(to: old.appendingPathComponent("manifest.json"))
        try Data("old executable".utf8).write(to: old.appendingPathComponent("app"))
        try JSONEncoder().encode([id: PluginState(installed: true, enabled: false)]).write(to: root.appendingPathComponent("registry.json"))
        let business = root.appendingPathComponent("business/\(id)")
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        try Data("retained".utf8).write(to: business.appendingPathComponent("settings.json"))
        let runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: seeds, hostVersionOverride: "0.3.0")
        XCTAssertEqual(runtime.states[id]?.packagePath, "plugins/\(id)/current")
        XCTAssertEqual(runtime.states[id]?.version, "1.0.7")
        XCTAssertEqual(runtime.states[id]?.enabled, false)
        XCTAssertEqual(try String(contentsOf: runtime.package(id).appendingPathComponent("app"), encoding: .utf8), "old executable")
        XCTAssertEqual(try String(contentsOf: business.appendingPathComponent("settings.json"), encoding: .utf8), "retained")
        let restarted = try PluginRuntime(dataRootOverride: root, bundledRoot: seeds, hostVersionOverride: "0.3.0")
        XCTAssertEqual(restarted.states[id]?.version, "1.0.7")
    }
    func testBrokenLegacyPackageDoesNotBlockOtherApps() throws {
        let root = try folder()
        let broken = "official.pin", working = "official.switch"
        let good = root.appendingPathComponent("plugins/" + working + "/old")
        try FileManager.default.createDirectory(at: good, withIntermediateDirectories: true)
        let valid = Manifest(id: working, name: "Switch", runtime: "native", entry: "app", capabilities: [], version: "1.0.0")
        try JSONEncoder().encode(valid).write(to: good.appendingPathComponent("manifest.json"))
        try Data("OK".utf8).write(to: good.appendingPathComponent("app"))
        let previous = [broken: PluginState(installed: true, enabled: false, packagePath: "plugins/official.pin/missing"),
                        working: PluginState(installed: true, enabled: false, packagePath: "plugins/official.switch/old")]
        try JSONEncoder().encode(previous).write(to: root.appendingPathComponent("registry.json"))
        let runtime = try PluginRuntime(dataRootOverride: root)
        XCTAssertNotNil(runtime.failures[broken])
        XCTAssertNil(runtime.manifests[broken])
        XCTAssertEqual(runtime.states[working]?.packagePath, "plugins/official.switch/current")
        XCTAssertNotNil(runtime.manifests[working])
        XCTAssertFalse(runtime.needsWelcome)
    }

    func testReplacementRejectsChangedCodeIdentityBeforeReplacingFiles() throws {
        let root = try folder(), seeds = root.appendingPathComponent("seeds"), id = "official.switch"
        let source = seeds.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try JSONEncoder().encode([String: PluginState]()).write(to: root.appendingPathComponent("registry.json"))
        func writeVersion(_ version: String, executable: String) throws {
            let manifest = Manifest(id: id, name: "Switch", runtime: "native", entry: "app", capabilities: [], version: version)
            try JSONEncoder().encode(manifest).write(to: source.appendingPathComponent("manifest.json"))
            try? FileManager.default.removeItem(at: source.appendingPathComponent("app"))
            try FileManager.default.copyItem(atPath: executable, toPath: source.appendingPathComponent("app").path)
        }
        try writeVersion("1.0.0", executable: "/usr/bin/true")
        let runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: seeds, hostVersionOverride: "0.3.0")
        try runtime.install(id, enabled: false)
        let original = try Data(contentsOf: runtime.package(id).appendingPathComponent("app"))
        let registry = try Data(contentsOf: root.appendingPathComponent("registry.json"))
        try writeVersion("1.1.0", executable: "/usr/bin/false")
        XCTAssertThrowsError(try runtime.install(id, enabled: false))
        XCTAssertEqual(runtime.states[id]?.version, "1.0.0")
        XCTAssertEqual(runtime.states[id]?.enabled, false)
        XCTAssertEqual(try Data(contentsOf: runtime.package(id).appendingPathComponent("app")), original)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("registry.json"))) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: registry) as? NSDictionary)
        XCTAssertTrue(runtime.runs.isEmpty)
    }

    func testReplacementPreservesDataAndDisabledStateWithoutLaunching() throws {
        let root = try folder(), seeds = root.appendingPathComponent("seeds"), id = "official.switch"
        let source = seeds.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        func writeVersion(_ version: String?) throws {
            let manifest = Manifest(id: id, name: "Switch", runtime: "native", entry: "app", capabilities: [], version: version)
            try JSONEncoder().encode(manifest).write(to: source.appendingPathComponent("manifest.json"))
            try Data((version ?? "legacy").utf8).write(to: source.appendingPathComponent("app"))
        }
        try JSONEncoder().encode([String: PluginState]()).write(to: root.appendingPathComponent("registry.json"))
        try writeVersion(nil)
        let runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: seeds, hostVersionOverride: "0.3.0")
        try runtime.install(id, enabled: false)
        let business = runtime.businessRoot(id)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        try Data("retain".utf8).write(to: business.appendingPathComponent("settings.json"))
        try writeVersion("1.1.0")
        try runtime.install(id, enabled: false)
        XCTAssertEqual(runtime.states[id]?.version, "1.1.0")
        XCTAssertEqual(runtime.states[id]?.enabled, false)
        XCTAssertTrue(runtime.runs.isEmpty)
        XCTAssertEqual(try String(contentsOf: business.appendingPathComponent("settings.json"), encoding: .utf8), "retain")
    }

}
