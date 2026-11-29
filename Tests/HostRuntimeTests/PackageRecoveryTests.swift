import Foundation
import XCTest
import ToolboxCore
@testable import zBox

final class PackageRecoveryTests: XCTestCase {
    private let id = "test.recovery"
    private var path: String { "plugins/\(id)/current" }
    private let original = Data("{ \"enabled\": \"true\", \"future\": \"kept\" }".utf8)

    func testRestartAtRegistryCommitBoundary() throws {
        let env = ProcessInfo.processInfo.environment
        if let folder = env["ZBOX_RECOVERY_FIXTURE"] {
            let root = URL(fileURLWithPath: folder), tx = PackageTransaction(root: root, id: id)
            let install = env["ZBOX_RECOVERY_INSTALL"] == "1"
            try tx.begin(lastCommit: nil)
            if install { try Data("new".utf8).write(to: tx.staged) }
            let settings = try PluginSettingsFile(root: root.appendingPathComponent("business/\(id)"))
            try tx.apply(install ? .install : .uninstall, path: path, settings: settings, changes: ["enabled": "false"]) { token in
                if env["ZBOX_RECOVERY_COMMITTED"] == "1" {
                    let state = PluginState(installed: install, enabled: false, packagePath: path, transaction: token)
                    try JSONEncoder().encode([id: state]).write(to: root.appendingPathComponent("registry.json"), options: .atomic)
                }
                _exit(42)
            }
            XCTFail("Expected child to exit during transaction")
            return
        }
        for install in [true, false] {
            for committed in [true, false] {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: root) }
                let payload = root.appendingPathComponent(path), business = root.appendingPathComponent("business/\(id)")
                try FileManager.default.createDirectory(at: payload.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
                try Data("old".utf8).write(to: payload)
                try original.write(to: business.appendingPathComponent("settings.json"))
                let state = PluginState(installed: true, enabled: false, packagePath: path)
                try JSONEncoder().encode([id: state]).write(to: root.appendingPathComponent("registry.json"))
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
                process.arguments = ["xctest", "-XCTest", "HostRuntimeTests.PackageRecoveryTests/testRestartAtRegistryCommitBoundary", Bundle(for: Self.self).bundlePath]
                process.environment = env.merging(["ZBOX_RECOVERY_FIXTURE": root.path, "ZBOX_RECOVERY_INSTALL": install ? "1" : "0", "ZBOX_RECOVERY_COMMITTED": committed ? "1" : "0"]) { _, new in new }
                process.standardOutput = FileHandle.nullDevice
                try process.run(); process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 42)
                let runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"))
                XCTAssertEqual(runtime.states[id]?.installed, install || !committed)
                if committed && !install { XCTAssertFalse(FileManager.default.fileExists(atPath: payload.path)) }
                else { XCTAssertEqual(try Data(contentsOf: payload), Data((committed ? "new" : "old").utf8)) }
                let settings = try PluginSettingsFile(root: business)
                if committed { XCTAssertEqual(settings.values, ["enabled": "false", "future": "kept"]) }
                else { XCTAssertEqual(settings.original, original) }
                XCTAssertFalse(FileManager.default.fileExists(atPath: PackageTransaction(root: root, id: id).directory.path))
            }
        }
    }
}
