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

    func testExplicitUpdatesAfterRestartWithoutReinstallingOrDowngradingApps() throws {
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
        XCTAssertEqual(restarted.states["official.screenshot"]?.version, "1.0.0")
        XCTAssertEqual(restarted.states["official.pin"]?.version, "1.0.0")
        for id in ["official.screenshot", "official.pin"] {
            try restarted.install(id, enabled: try XCTUnwrap(restarted.states[id]?.enabled))
        }
        XCTAssertTrue(restarted.failures.isEmpty)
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
        XCTAssertEqual(restarted.states["official.switch"]?.version, "1.0.0")
        XCTAssertThrowsError(try restarted.install("official.screenshot", enabled: false))
        XCTAssertThrowsError(try restarted.install("official.pin", enabled: false))
        try restarted.install("official.switch", enabled: false)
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
        for id in ["official.screenshot", "official.pin"] { try retried.install(id, enabled: false) }
        XCTAssertEqual(retried.states["official.pin"]?.version, "1.1.0")
        XCTAssertEqual(retried.states["official.screenshot"]?.version, "1.1.0")
        XCTAssertTrue(retried.states.values.allSatisfy { !$0.enabled })
    }
}
