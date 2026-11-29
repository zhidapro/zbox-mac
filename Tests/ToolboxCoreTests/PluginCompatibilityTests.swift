import XCTest
@testable import ToolboxCore

final class PluginCompatibilityTests: XCTestCase {
    func testVersionBoundsLegacyAndProtocol() throws {
        var manifest = Manifest(id: "example.app", name: "Example", runtime: "native", entry: "app", capabilities: [])
        XCTAssertNil(PluginCompatibility.issue(manifest, hostVersion: "0.3.0"))
        manifest.minimumHostVersion = "0.3.0"; manifest.maximumHostVersion = "1.2.0"; manifest.hostProtocol = 1
        for version in ["0.3.0", "0.12.0", "1.2.0"] { XCTAssertNil(PluginCompatibility.issue(manifest, hostVersion: version)) }
        for version in ["0.2.9", "1.2.1"] { XCTAssertNotNil(PluginCompatibility.issue(manifest, hostVersion: version)) }
        XCTAssertNotNil(PluginCompatibility.issue(manifest, hostVersion: "0.3.0", hostProtocol: 2))
        manifest.minimumHostVersion = "2.0.0"; XCTAssertFalse(PluginCompatibility.validRange(manifest))
        manifest.minimumHostVersion = "banana"; XCTAssertFalse(PluginCompatibility.validRange(manifest))
        let decoded = try JSONDecoder().decode(Manifest.self, from: JSONEncoder().encode(manifest))
        XCTAssertEqual(decoded.maximumHostVersion, manifest.maximumHostVersion)
    }
    func testRecordingDirectoryDefaultsAndPersistsSelection() {
        XCTAssertTrue(RecordingSettings().saveDirectory.path.hasSuffix("/zBox/video"))
        XCTAssertEqual(RecordingSettings(["saveDirectory": "/tmp/My Videos"]).saveDirectory.path, "/tmp/My Videos")
    }
    func testOversizedWindowFitsDestinationDisplay() {
        let result = WindowLayout.move(CGRect(x: -1400, y: 80, width: 1800, height: 1200), from: CGRect(x: -1920, y: 0, width: 1920, height: 1200), to: CGRect(x: 0, y: 25, width: 1280, height: 775))
        XCTAssertEqual(result, CGRect(x: 0, y: 25, width: 1280, height: 775))
    }
}
