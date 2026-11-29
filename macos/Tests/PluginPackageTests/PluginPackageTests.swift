import XCTest
import CryptoKit
import ToolboxCore
import ZIPFoundation
@testable import PluginPackages

final class PluginPackageTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func manifest() -> Manifest {
        var result = Manifest(id: "example.echo", name: "回声", runtime: "web", entry: "index.html", capabilities: [], version: "1.0.0")
        result.hostProtocol = 1; result.platforms = ["macos"]
        result.actions = [PluginAction(id: "open", title: "打开"), PluginAction(id: "echo", title: "回声", input: ["text": PluginParameter(description: "输入", required: true)], output: ["text": "原样返回"], agentCallable: true)]
        return result
    }
    func archive(_ manifest: Manifest? = nil, extras: [(String, Entry.EntryType, Data)] = []) throws -> URL {
        let url = root.appendingPathComponent(UUID().uuidString + ".zhplugin")
        let zip = try Archive(url: url, accessMode: .create)
        let files: [(String, Entry.EntryType, Data)] = [
            ("manifest.json", .file, try JSONEncoder().encode(manifest ?? self.manifest())),
            ("index.html", .file, Data("<h1>Test</h1>".utf8))
        ] + extras
        for (name, type, data) in files {
            try zip.addEntry(with: name, type: type, uncompressedSize: Int64(data.count)) { position, count in
                data.subdata(in: Int(position)..<(Int(position) + count))
            }
        }
        return url
    }
    func prepare(_ url: URL, release: PluginRelease? = nil) throws -> PreparedPlugin {
        try PluginPackage.prepare(PluginInstallRequest(file: url, release: release), stagingRoot: root.appendingPathComponent("staging"))
    }
    func testPackageRoundTripAndAutomaticStagingCleanup() throws {
        let file = try archive()
        var plugin: PreparedPlugin? = try prepare(file)
        let temporary = plugin!.root
        XCTAssertEqual(plugin?.manifest.id, "example.echo")
        XCTAssertEqual(try String(contentsOf: temporary.appendingPathComponent("payload/index.html"), encoding: .utf8), "<h1>Test</h1>")
        XCTAssertEqual(plugin?.sha256, SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined())
        plugin = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.path))
    }
    func testOptionalAppearanceIconsAreValidatedAndLegacyIconsRemainFallback() throws {
        var value = manifest()
        value.icon = "icon.png"; value.hoverIcon = "hover.png"
        value.appearanceIcons = ["clear-sky": AppearanceIcons(icon: "sky.png", hoverIcon: "sky-hover.png"), "rose-white": AppearanceIcons(icon: "rose.png", hoverIcon: "rose-hover.png"), "lavender": AppearanceIcons(icon: "lavender.png", hoverIcon: "lavender-hover.png")]
        let icons: [(String, Entry.EntryType, Data)] = ["icon.png", "hover.png", "sky.png", "sky-hover.png", "rose.png", "rose-hover.png", "lavender.png", "lavender-hover.png"].map { ($0, .file, Data([1])) }
        let prepared = try prepare(archive(value, extras: icons))
        XCTAssertEqual(prepared.manifest.iconPath(skin: "clear-sky", dark: false), "sky.png")
        XCTAssertEqual(prepared.manifest.iconPath(skin: "clear-sky", dark: false, hovered: true), "sky-hover.png")
        XCTAssertEqual(prepared.manifest.iconPath(skin: "warm-workbench", dark: false), "sky.png")
        XCTAssertEqual(prepared.manifest.iconPath(skin: "warm-workbench", dark: false, hovered: true), "sky-hover.png")
        XCTAssertEqual(prepared.manifest.iconPath(skin: "rose-white", dark: false), "rose.png")
        XCTAssertEqual(prepared.manifest.iconPath(skin: "rose-white", dark: false, hovered: true), "rose-hover.png")
        XCTAssertEqual(prepared.manifest.iconPath(skin: "lavender", dark: false), "lavender.png")
        XCTAssertEqual(prepared.manifest.iconPath(skin: "lavender", dark: false, hovered: true), "lavender-hover.png")
        var legacy = prepared.manifest; legacy.appearanceIcons?["lavender"] = nil
        XCTAssertEqual(legacy.iconPath(skin: "lavender", dark: false), "icon.png")
        legacy.appearanceIcons?["rose-white"] = nil
        XCTAssertEqual(legacy.iconPath(skin: "rose-white", dark: false), "icon.png")
        for skin in ["classic", "unknown", "clear-sky", "warm-workbench", "rose-white", "lavender"] {
            XCTAssertEqual(prepared.manifest.iconPath(skin: skin, dark: true), "icon.png")
        }
        XCTAssertEqual(prepared.manifest.iconPath(skin: nil, dark: false), "icon.png")
        for invalid in ["../outside.png", "/tmp/icon.png", "missing.png", "index.html"] {
            value.appearanceIcons?["rose-white"]?.icon = invalid
            XCTAssertThrowsError(try prepare(archive(value, extras: icons)), invalid)
        }
    }
    func testRejectsTraversalAbsoluteSymlinksDuplicateAndCaseAliases() throws {
        for path in ["../escaped", "/tmp/escaped", "a/../../escaped", "a\\escaped", "a//file", "a/./file", "index.html", "INDEX.HTML"] {
            XCTAssertThrowsError(try prepare(archive(extras: [(path, .file, Data("bad".utf8))])), path)
        }
        XCTAssertThrowsError(try prepare(archive(extras: [("link", .symlink, Data("/tmp".utf8))])))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("staging").path).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("escaped").path))
    }
    func testRejectsInvalidManifestAndPreservesLegacyDecoding() throws {
        var value = manifest(); value.version = "../../outside"
        XCTAssertThrowsError(try prepare(archive(value)))
        value = manifest(); value.hostProtocol = 99
        XCTAssertThrowsError(try prepare(archive(value)))
        value = manifest(); value.platforms = ["windows-x86_64"]
        XCTAssertThrowsError(try prepare(archive(value)))
        value = manifest(); value.icon = "../outside.png"
        XCTAssertThrowsError(try prepare(archive(value)))
        value = manifest(); value.actions?.append(PluginAction(id: "stop", title: "不允许"))
        XCTAssertThrowsError(try prepare(archive(value)))
        value = Manifest(id: "official.json", name: "冒充", runtime: "web", entry: "index.html", capabilities: [], version: "1.0.0")
        value.platforms = ["macos"]; value.hostProtocol = 1
        XCTAssertThrowsError(try prepare(archive(value)))
        value = Manifest(id: "home", name: "导航冲突", runtime: "web", entry: "index.html", capabilities: [], version: "1.0.0")
        value.platforms = ["macos"]; value.hostProtocol = 1
        XCTAssertThrowsError(try prepare(archive(value)))
        let legacy = Manifest(id: "dev.web", name: "Legacy", runtime: "web", entry: "index.html", capabilities: [])
        XCTAssertNil(try JSONDecoder().decode(Manifest.self, from: JSONEncoder().encode(legacy)).version)
        XCTAssertEqual(legacy.declaredActions.map(\.id), ["open"])
    }
    func testDualIconsAndLegacyCompatibility() throws {
        var value = Manifest(id: "example.icons", name: "Icons", runtime: "web", entry: "index.html", capabilities: [], version: "1.0.0", schemaVersion: 2)
        value.hostProtocol = 1; value.platforms = ["macos"]
        XCTAssertThrowsError(try prepare(archive(value)))
        value.icon = "icon.png"; value.hoverIcon = "hover.png"
        let icons: [(String, Entry.EntryType, Data)] = [("icon.png", .file, Data([1])), ("hover.png", .file, Data([2]))]
        XCTAssertNoThrow(try prepare(archive(value, extras: icons)))
        value.hoverIcon = "../outside.png"
        XCTAssertThrowsError(try prepare(archive(value, extras: icons)))
        XCTAssertNoThrow(try prepare(archive(manifest()))) // schema 1 without icons
    }
    func testCatalogChecksDigestIdentityAndVersion() throws {
        let file = try archive(), plugin = try prepare(file)
        let remote = URL(string: "https://plugins.example.test/echo.zhplugin")!
        let good = PluginRelease(id: "example.echo", version: "1.0.0", downloadURL: remote, sha256: plugin.sha256)
        XCTAssertNoThrow(try prepare(file, release: good))
        for release in [
            PluginRelease(id: "example.echo", version: "1.0.0", downloadURL: remote, sha256: String(repeating: "0", count: 64)),
            PluginRelease(id: "example.other", version: "1.0.0", downloadURL: remote, sha256: plugin.sha256),
            PluginRelease(id: "example.echo", version: "2.0.0", downloadURL: remote, sha256: plugin.sha256)
        ] { XCTAssertThrowsError(try prepare(file, release: release)) }
    }
    func testCorruptAndOversizedArchivesAreRejected() throws {
        let file = try archive()
        var data = try Data(contentsOf: file)
        let range = data.range(of: Data("<h1>Test</h1>".utf8))!
        data[range.lowerBound] ^= 0xff; try data.write(to: file)
        XCTAssertThrowsError(try prepare(file))
        let huge = root.appendingPathComponent("huge.zhplugin")
        FileManager.default.createFile(atPath: huge.path, contents: nil)
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: UInt64(PluginPackage.maxArchiveBytes + 1)); try handle.close()
        XCTAssertThrowsError(try prepare(huge))
    }
    func testRejectsExcessiveDeclaredExpansionBeforeExtracting() throws {
        let file = try archive()
        var data = try Data(contentsOf: file)
        let directory = data.range(of: Data([0x50, 0x4b, 0x01, 0x02]))!.lowerBound
        // Central-directory uncompressed size: 256 MiB + 1, with a tiny real payload.
        data.replaceSubrange((directory + 24)..<(directory + 28), with: [1, 0, 0, 16])
        try data.write(to: file)
        XCTAssertThrowsError(try prepare(file))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("staging").path).isEmpty)
    }
    func testInvocationRequiresDeclaredActionParametersAndAgentOptIn() throws {
        let value = manifest()
        var request = PluginInvocation(pluginID: value.id, action: "echo", arguments: ["text": "hello"])
        XCTAssertNoThrow(try request.validate(manifest: value, forAgent: true))
        request.arguments = [:]; XCTAssertThrowsError(try request.validate(manifest: value, forAgent: true))
        request.arguments = ["text": "x", "extra": "y"]; XCTAssertThrowsError(try request.validate(manifest: value, forAgent: false))
        request = PluginInvocation(pluginID: value.id, action: "open")
        XCTAssertNoThrow(try request.validate(manifest: value, forAgent: false))
        XCTAssertThrowsError(try request.validate(manifest: value, forAgent: true))
        request.action = "stop"; XCTAssertThrowsError(try request.validate(manifest: value, forAgent: false))
        request.action = "open"; request.protocolVersion = 9
        XCTAssertThrowsError(try request.validate(manifest: value, forAgent: false))
    }
}
