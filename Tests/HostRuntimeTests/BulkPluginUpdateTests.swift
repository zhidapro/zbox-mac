import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class BulkPluginUpdateTests: XCTestCase {
    func fixture() throws -> PluginRuntime {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        return try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.4.0")
    }
    func seed(_ runtime: PluginRuntime, _ id: String, version: String, minimum: String? = nil) throws {
        let folder = runtime.defaults.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var manifest = Manifest(id: id, name: id, runtime: "native", entry: "app", capabilities: [], version: version)
        manifest.minimumHostVersion = minimum
        manifest.hostProtocol = 1; manifest.platforms = ["macos-arm64", "macos-x86_64"]
        manifest.preparesClose = true
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent("manifest.json"))
        if !FileManager.default.fileExists(atPath: folder.appendingPathComponent("app").path) {
            try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: folder.appendingPathComponent("app").path)
        }
    }

    @MainActor func testBatchUpdatesOnlyNewerInstalledAppsAndContinuesAfterFailure() async throws {
        let runtime = try fixture()
        let failed = "official.screenshot", updated = "official.pin", same = "official.switch", newer = "official.layout"
        for id in [failed, updated, same, newer] {
            try seed(runtime, id, version: id == newer ? "2.0.0" : "1.0.0")
            try runtime.install(id, enabled: id == failed)
        }
        let business = runtime.businessRoot(updated)
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: business.appendingPathComponent("sentinel"))
        try seed(runtime, failed, version: "1.1.0", minimum: "9.0.0")
        try seed(runtime, updated, version: "1.1.0")
        try seed(runtime, newer, version: "1.0.0")
        try seed(runtime, "official.clipboard", version: "3.0.0")
        XCTAssertEqual(runtime.bundledUpdateIDs, [failed, updated])
        let finished = expectation(description: "All updates attempted")
        XCTAssertTrue(runtime.updateAllBundled { results in
            XCTAssertEqual(results.count, 2)
            if case .failure = results[failed] {} else { XCTFail("Incompatible update should fail") }
            if case .success = results[updated] {} else { XCTFail("Later update should succeed") }
            finished.fulfill()
        })
        XCTAssertEqual(runtime.bundledUpdateProgress?.total, 2)
        XCTAssertFalse(runtime.updateAllBundled { _ in XCTFail("Duplicate batch must not start") })
        runtime.updateBundled(updated) { result in
            if case .success = result { XCTFail("Single update must not race the batch") }
        }
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertNil(runtime.bundledUpdateProgress)
        XCTAssertEqual(runtime.states[failed]?.version, "1.0.0")
        XCTAssertEqual(runtime.states[failed]?.enabled, true)
        XCTAssertEqual(runtime.states[updated]?.version, "1.1.0")
        XCTAssertEqual(runtime.states[updated]?.enabled, false)
        XCTAssertEqual(runtime.states[newer]?.version, "2.0.0")
        XCTAssertNil(runtime.states["official.clipboard"])
        XCTAssertEqual(runtime.bundledUpdateIDs, [failed])
        XCTAssertTrue(runtime.runs.isEmpty)
        XCTAssertEqual(try String(contentsOf: business.appendingPathComponent("sentinel"), encoding: .utf8), "keep")
    }

    @MainActor func testBatchReplacesRunningBuiltInWithoutWaitingForClosePermission() async throws {
        let runtime = try fixture(), running = "official.screenshot", idle = "official.pin"
        for id in [running, idle] {
            try seed(runtime, id, version: "1.0.0")
            // A process that never answers prepareClose would block an interactive update.
            let entry = runtime.defaults.appendingPathComponent(id + "/app")
            try FileManager.default.removeItem(at: entry)
            try FileManager.default.copyItem(atPath: "/bin/cat", toPath: entry.path)
            try runtime.install(id, enabled: true)
            try seed(runtime, id, version: "1.1.0")
        }
        let previous = try runtime.start(running)
        let finished = expectation(description: "Running and idle apps updated")
        runtime.updateAllBundled { results in
            for id in [running, idle] {
                if case .success = results[id] {} else { XCTFail("Expected update for " + id) }
            }
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 8)
        XCTAssertFalse(previous.process.isRunning)
        let successor = try XCTUnwrap(runtime.runs[running])
        XCTAssertNotEqual(successor.process.processIdentifier, previous.process.processIdentifier)
        XCTAssertTrue(successor.process.isRunning)
        XCTAssertNil(runtime.runs[idle])
        XCTAssertTrue(runtime.bundledUpdateIDs.isEmpty)
        let stopped = expectation(description: "Replacement stopped")
        successor.stop(forUpdate: true) { stopped.fulfill() }
        await fulfillment(of: [stopped], timeout: 5)
    }

    @MainActor func testEmptyBatchCompletesWithoutInstallingAnything() async throws {
        let runtime = try fixture(), finished = expectation(description: "Nothing to update")
        runtime.updateAllBundled { results in XCTAssertTrue(results.isEmpty); finished.fulfill() }
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertNil(runtime.bundledUpdateProgress)
        XCTAssertTrue(runtime.states.isEmpty)
    }

    func testStartupAutomaticallyUpdatesBuiltInsWithoutReinstallingOrDowngradingApps() throws {
        let runtime = try fixture()
        for id in ["official.screenshot", "official.pin", "official.layout"] {
            try seed(runtime, id, version: id == "official.layout" ? "2.0.0" : "1.0.0")
            try runtime.install(id, enabled: id == "official.screenshot")
            try seed(runtime, id, version: "1.1.0")
            let business = runtime.businessRoot(id)
            try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
            try Data(id.utf8).write(to: business.appendingPathComponent("sentinel"))
        }
        try seed(runtime, "official.clipboard", version: "1.1.0")
        runtime.states["official.clipboard"] = PluginState(installed: false, enabled: false)
        let imported = "example.imported"
        try seed(runtime, imported, version: "1.0.0")
        let path = "plugins/\(imported)/current"
        try FileManager.default.createDirectory(at: runtime.dataRoot.appendingPathComponent("plugins/\(imported)"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: runtime.defaults.appendingPathComponent(imported), to: runtime.dataRoot.appendingPathComponent(path))
        runtime.states[imported] = PluginState(installed: true, enabled: false, packagePath: path, version: "1.0.0")
        try runtime.persist()
        try seed(runtime, imported, version: "9.0.0")
        let restarted = try PluginRuntime(dataRootOverride: runtime.dataRoot, bundledRoot: runtime.defaults, hostVersionOverride: "0.4.0")
        XCTAssertTrue(restarted.automaticUpdateFailures.isEmpty)
        XCTAssertTrue(restarted.failures.isEmpty)
        XCTAssertTrue(restarted.bundledUpdateIDs.isEmpty)
        XCTAssertTrue(restarted.runs.isEmpty)
        XCTAssertEqual(restarted.states["official.screenshot"]?.version, "1.1.0")
        XCTAssertEqual(restarted.states["official.screenshot"]?.enabled, true)
        XCTAssertEqual(restarted.states["official.pin"]?.version, "1.1.0")
        XCTAssertEqual(restarted.states["official.pin"]?.enabled, false)
        XCTAssertEqual(restarted.states["official.layout"]?.version, "2.0.0")
        XCTAssertEqual(restarted.states["official.clipboard"]?.installed, false)
        XCTAssertEqual(restarted.states[imported]?.version, "1.0.0")
        for id in ["official.screenshot", "official.pin", "official.layout"] {
            XCTAssertEqual(try String(contentsOf: restarted.businessRoot(id).appendingPathComponent("sentinel"), encoding: .utf8), id)
            let files = try FileManager.default.contentsOfDirectory(atPath: restarted.dataRoot.appendingPathComponent("plugins/\(id)").path)
            XCTAssertEqual(files, ["current"])
        }
    }

    func testStartupKeepsOldPackagesAfterCompatibilityOrSignatureFailureAndRetriesLater() throws {
        let runtime = try fixture()
        for id in ["official.screenshot", "official.pin", "official.switch"] {
            try seed(runtime, id, version: "1.0.0")
            try runtime.install(id, enabled: false)
            try seed(runtime, id, version: "1.1.0", minimum: id == "official.screenshot" ? "9.0.0" : nil)
        }
        let pin = runtime.defaults.appendingPathComponent("official.pin/app")
        try FileManager.default.removeItem(at: pin)
        try FileManager.default.copyItem(atPath: "/usr/bin/false", toPath: pin.path)
        let original = try Data(contentsOf: runtime.package("official.pin").appendingPathComponent("app"))
        let restarted = try PluginRuntime(dataRootOverride: runtime.dataRoot, bundledRoot: runtime.defaults, hostVersionOverride: "0.4.0")
        XCTAssertEqual(Set(restarted.automaticUpdateFailures.keys), ["official.screenshot", "official.pin"])
        XCTAssertEqual(restarted.states["official.screenshot"]?.version, "1.0.0")
        XCTAssertEqual(restarted.states["official.pin"]?.version, "1.0.0")
        XCTAssertEqual(restarted.states["official.switch"]?.version, "1.1.0")
        XCTAssertEqual(try Data(contentsOf: restarted.package("official.pin").appendingPathComponent("app")), original)
        XCTAssertTrue(restarted.failures.isEmpty, "A failed update must not disable a usable old version")
        XCTAssertTrue(restarted.runs.isEmpty)
        try seed(runtime, "official.screenshot", version: "1.1.0")
        try FileManager.default.removeItem(at: pin)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: pin.path)
        let retried = try PluginRuntime(dataRootOverride: runtime.dataRoot, bundledRoot: runtime.defaults, hostVersionOverride: "0.4.0")
        XCTAssertTrue(retried.automaticUpdateFailures.isEmpty)
        XCTAssertTrue(retried.bundledUpdateIDs.isEmpty)
        XCTAssertEqual(retried.states["official.pin"]?.version, "1.1.0")
        XCTAssertEqual(retried.states["official.screenshot"]?.version, "1.1.0")
        XCTAssertTrue(retried.states.values.allSatisfy { !$0.enabled })
    }
}
