import XCTest
import ToolboxCore
@testable import zBox

final class RuntimeNamingTests: XCTestCase {
    func testLegacyPinNameUsesCurrentNameWithoutUpdatingInstalledPackage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let seeds = root.appendingPathComponent("seeds")
        let source = seeds.appendingPathComponent("official.pin")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try JSONEncoder().encode([String: PluginState]()).write(to: root.appendingPathComponent("registry.json"))
        let manifest = Manifest(id: "official.pin", name: "屏幕贴图", runtime: "native", entry: "app", capabilities: [], version: "1.1.0")
        let encoded = try JSONEncoder().encode(manifest)
        try encoded.write(to: source.appendingPathComponent("manifest.json"))
        try Data("legacy executable".utf8).write(to: source.appendingPathComponent("app"))
        let runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: seeds, hostVersionOverride: "0.3.5")
        try runtime.install("official.pin", enabled: false)
        let restarted = try PluginRuntime(dataRootOverride: root, bundledRoot: seeds, hostVersionOverride: "0.3.5")
        XCTAssertEqual(restarted.names["official.pin"], "贴图展示")
        XCTAssertEqual(restarted.states["official.pin"]?.version, "1.1.0")
        XCTAssertEqual(restarted.states["official.pin"]?.enabled, false)
        XCTAssertEqual(try Data(contentsOf: restarted.package("official.pin").appendingPathComponent("manifest.json")), encoded)
        XCTAssertTrue(restarted.runs.isEmpty)
        restarted.manifests["example.pin"] = Manifest(id: "example.pin", name: "屏幕贴图", runtime: "native", entry: "app", capabilities: [])
        XCTAssertEqual(restarted.names["example.pin"], "屏幕贴图")
        restarted.manifests["official.pin"] = Manifest(id: "official.pin", name: "Future Pin", runtime: "native", entry: "app", capabilities: [])
        XCTAssertEqual(restarted.names["official.pin"], "Future Pin")
    }
}
