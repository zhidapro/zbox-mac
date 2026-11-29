import XCTest
@testable import zBox

final class WebContainerUpdateTests: XCTestCase {
    func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Resources/Components"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    func runtime(_ root: URL) throws -> PluginRuntime {
        try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("Resources/Bundled"), hostVersionOverride: "0.8.0")
    }
    func sign(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", "--timestamp=none", app.path]
        process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
    func testSameHostVersionRefreshesChangedContainerAndPreservesUnchangedCache() throws {
        let root = try folder(), source = root.appendingPathComponent("Resources/Components/WebContainer.app")
        let fm = FileManager.default
        try fm.createDirectory(at: source.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: source.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier":"com.zbox.container.fixture", "CFBundleExecutable":"WebContainer", "CFBundlePackageType":"APPL", "CFBundleVersion":"1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: source.appendingPathComponent("Contents/Info.plist"))
        try fm.copyItem(atPath: "/usr/bin/true", toPath: source.appendingPathComponent("Contents/MacOS/WebContainer").path)
        let resource = "Contents/Resources/content.txt"
        try Data("old".utf8).write(to: source.appendingPathComponent(resource)); try sign(source)
        let first = try runtime(root)
        try first.ensureWebContainer()
        let marker = root.appendingPathComponent("components/host-version")
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "0.8.0")
        try Data("new".utf8).write(to: source.appendingPathComponent(resource)); try sign(source)

        let updated = try runtime(root)
        try updated.ensureWebContainer()
        XCTAssertEqual(try String(contentsOf: updated.webContainer.appendingPathComponent(resource), encoding: .utf8), "new")
        XCTAssertTrue(fm.contentsEqual(atPath: source.path, andPath: updated.webContainer.path))
        XCTAssertTrue(updated.runs.isEmpty)
        let inode = try fm.attributesOfItem(atPath: updated.webContainer.path)[.systemFileNumber] as? NSNumber
        let unchanged = try runtime(root)
        try unchanged.ensureWebContainer(); try unchanged.ensureWebContainer()
        XCTAssertEqual(try fm.attributesOfItem(atPath: unchanged.webContainer.path)[.systemFileNumber] as? NSNumber, inode)
        try fm.removeItem(at: unchanged.webContainer)
        try unchanged.ensureWebContainer()
        XCTAssertTrue(fm.contentsEqual(atPath: source.path, andPath: unchanged.webContainer.path))
    }
    func testSameVersionSignatureMismatchKeepsInstalledContainer() throws {
        let root = try folder(), source = root.appendingPathComponent("Resources/Components/WebContainer.app")
        let fm = FileManager.default
        // Signed native fixtures exercise identity rejection without a developer certificate.
        try fm.copyItem(atPath: "/usr/bin/true", toPath: source.path)
        let first = try runtime(root); try first.ensureWebContainer()
        let original = try Data(contentsOf: first.webContainer)
        try fm.removeItem(at: source)
        try fm.copyItem(atPath: "/usr/bin/false", toPath: source.path)
        let updated = try runtime(root)
        XCTAssertThrowsError(try updated.ensureWebContainer())
        XCTAssertEqual(try Data(contentsOf: updated.webContainer), original)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("components/host-version"), encoding: .utf8), "0.8.0")
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("components").path).contains { $0.hasPrefix(".container-") })
    }
}
