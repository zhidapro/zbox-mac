import Foundation
import XCTest
import ZIPFoundation
import ToolboxCore
@testable import PluginPackages

extension PluginPackageTests {
    private var drafts: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("SDK/Examples/drafts")
    }
    private var example: Data {
        get throws { try Data(contentsOf: drafts.appendingPathComponent("manifest.json")) }
    }

    private func v3(_ changes: [String: Any] = [:]) throws -> Manifest {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: example) as? [String: Any])
        return try PluginPackage.decodeManifest(JSONSerialization.data(withJSONObject: json.merging(changes) { _, new in new }))
    }

    func testV3NestedUnknownFieldsDuplicateKeysAndLegacyMetadata() throws {
        let original = try String(decoding: example, as: UTF8.self)
        for replacement in [
            #""bridgeVersion": 1, "bridgeVersion": 1"#,
            #""bridgeVersion": 1, "bridge\u0056ersion": 2"#,
            #""bridgeVersion": 1, "allowAll": true"#,
            #""bridgeVersion": 1, "networkResources": null"#
        ] {
            let data = Data(original.replacingOccurrences(of: #""bridgeVersion": 1"#, with: replacement).utf8)
            XCTAssertThrowsError(try PluginPackage.decodeManifest(data), replacement)
        }
        XCTAssertThrowsError(try v3(["integration": ["home": "window", "shortcuts": ["open"]]]))
        XCTAssertThrowsError(try v3(["publisher": ["name": "OK", "verified": true]]))
        let legacy = try v3(["schemaVersion": 2, "integration": "legacy extension", "publisher": 13, "dataVersion": -1])
        XCTAssertNil(legacy.integration)
        XCTAssertNil(legacy.publisher)
        XCTAssertNil(legacy.dataVersion)
        let decoded = try v3()
        XCTAssertEqual(decoded.localizedName("en"), "Local Draft")
        XCTAssertEqual(decoded.localizedWebSettings("en")[0].title, "Show character count")
        XCTAssertEqual(decoded.localizedPurposes("en")["storage.readText"], "Restore the saved draft on launch.")
        XCTAssertEqual(try PluginPackage.decodeManifest(JSONEncoder().encode(decoded)).webSettings.count, 4)
    }

    func testV3ValidatesOfflineContract() throws {
        XCTAssertNoThrow(try v3().validateWebConfiguration())
        let open: [String: Any] = ["id": "open", "title": "Open", "input": [:], "output": [:],
                                   "requiresUI": true, "agentCallable": true]
        let cases: [[String: Any]] = [
            ["runtime": "native"], ["publisher": ["name": "  "]], ["id": "official.fake"], ["id": "dev.web"],
            ["hostProtocol": 2], ["minimumHostVersion": "2.0.4"], ["maximumHostVersion": "1.9.0"],
            ["platforms": ["macos-arm64"]], ["version": "01.1.2"], ["dataVersion": 0],
            ["entry": "script.js"], ["purposes": [:]], ["integration": ["home": "settings"]],
            ["capabilities": ["clipboard.readText"]], ["capabilities": ["network.request"]],
            ["capabilities": ["file.export", "file.export"]], ["actions": [open]],
            ["web": ["bridgeVersion": 2, "storageDirectories": ["drafts"]]],
            ["web": ["bridgeVersion": 1, "storageDirectories": ["window-State"]]],
            ["web": ["bridgeVersion": 1, "storageDirectories": ["SETTINGS.JSON"]]],
            ["web": ["bridgeVersion": 1, "storageDirectories": ["a", "A"]]],
            ["web": ["bridgeVersion": 1, "storageDirectories": ["drafts"], "networkResources": []]]
        ]
        for change in cases { XCTAssertThrowsError(try v3(change).validateWebConfiguration(), String(describing: change)) }
    }

    func testPlatformRangesAndPortableFileNames() throws {
        let both = try v3(["maximumHostVersion": "2.0.5"])
        XCTAssertNil(PluginCompatibility.issue(both, hostVersion: "2.0.5"))
        XCTAssertNotNil(PluginCompatibility.issue(both, hostVersion: "2.0.6"))
        XCTAssertNotNil(PluginCompatibility.issue(both, hostVersion: "1.1.1", platform: "windows-x86_64"))
        XCTAssertNil(PluginCompatibility.issue(both, hostVersion: "1.1.2", platform: "windows-x86_64"))
        XCTAssertNil(PluginCompatibility.issue(both, hostVersion: "3.0.0", platform: "windows-x86_64"))
        let mac = try v3(["platforms": ["macos"], "platformVersions": [:]])
        XCTAssertNoThrow(try mac.validateWebConfiguration())
        XCTAssertNotNil(PluginCompatibility.issue(mac, hostVersion: "2.0.5", platform: "windows-x86_64"))
        for invalid: [String: Any] in [
            ["platforms": ["macos", "macos"]], ["platforms": ["macos"]], ["platforms": []],
            ["platformVersions": ["windows-x86_64": ["minimumHostVersion": "1.1.1"]]],
            ["platformVersions": ["windows-x86_64": ["minimumHostVersion": "1.1.2", "maximumHostVersion": "1.0.0"]]],
            ["platformVersions": ["windows-x86_64": ["minimumHostVersion": "1.1.2", "unknown": 1]]],
            ["id": "aux.editor"], ["web": ["bridgeVersion": 1, "storageDirectories": ["CoM1"]]]
        ] { XCTAssertThrowsError(try v3(invalid).validateWebConfiguration(), "\(invalid)") }
        for path in ["a/NUL.txt", "LPT¹.js", "aux ./demo.txt", "a. /b", "a*/app.js", "A|B.txt", "com9"] {
            XCTAssertFalse(WebResource.windowsPath(path), path)
        }
        XCTAssertTrue(WebResource.windowsPath("静态资源/说明 1.txt"))
    }

    func testV3TypedSettingDefaultsAndBounds() throws {
        let settings = try v3().webSettings
        XCTAssertEqual(settings.map(\.defaultValue), ["true", "", "16", "System"])
        XCTAssertEqual(settings.map(\.storageKey), ["web.count", "web.title", "web.size", "web.font"])
        XCTAssertFalse(settings[0].accepts("1"))
        XCTAssertFalse(settings[1].accepts(String(repeating: "字", count: 342)))
        XCTAssertFalse(settings[2].accepts("29"))
        XCTAssertFalse(settings[2].accepts("016"))
        XCTAssertTrue(settings[2].accepts("12"))
        XCTAssertFalse(settings[3].accepts("unknown"))
        let setting: [String: Any] = ["key": "trim", "type": "boolean", "title": "Trim", "group": "basic", "default": true]
        let patches: [[String: Any]] = [["default": "true"], ["group": "security"], ["type": "password"], ["key": "Trim"],
                                        ["type": "integer", "minimum": 1, "maximum": 4, "default": 5],
                                        ["type": "enum", "options": ["A", "A"], "default": "A"]]
        for patch in patches {
            let item = setting.merging(patch) { _, new in new }
            XCTAssertThrowsError(try v3(["integration": ["settings": [item]]]).validateWebConfiguration())
        }
        XCTAssertThrowsError(try v3(["integration": ["settings": [setting, setting]]]).validateWebConfiguration())
    }

    func testBothSDKExamplesPassHostPreparationAndLoseExecutableBits() throws {
        for name in ["text-cleaner", "drafts"] {
            let source = drafts.deletingLastPathComponent().appendingPathComponent(name)
            let queued = root.appendingPathComponent(name + ".zbox")
            let writer = try Archive(url: queued, accessMode: .create)
            for url in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
                let data = try Data(contentsOf: url)
                try writer.addEntry(with: url.lastPathComponent, type: .file, uncompressedSize: Int64(data.count), permissions: 0o755) {
                    data.subdata(in: Int($0)..<(Int($0) + $1))
                }
            }
            let package = try prepare(queued)
            XCTAssertEqual(package.manifest.schemaVersion, 3)
            XCTAssertEqual(package.archiveBytes, Int64(try Data(contentsOf: queued).count))
            let script = package.root.appendingPathComponent("payload/app.js")
            XCTAssertFalse(FileManager.default.isExecutableFile(atPath: script.path))
            let bad = Data("invalid".utf8)
            try writer.addEntry(with: "Contents/hidden.dylib", type: .file, uncompressedSize: Int64(bad.count)) { _, _ in bad }
            XCTAssertThrowsError(try prepare(queued))
        }
    }

    func testV3ContentValidationAndIcons() throws {
        let allowed = #"<script src="bundle.js" defer></script>"#
        XCTAssertNoThrow(try WebResource.validate(path: "index.html", data: Data(allowed.utf8)))
        let invalid = [
            ("index.html", #"<script src="https://example.com/remote.js"></script>"#),
            ("index.html", "<script>alert(1)</script>"),
            ("theme.css", "body { background: url(//example.org/image.png) }"),
            ("script.js", "#!/bin/sh"), ("bad.png", "PNG"), ("font.woff", "invalid"), ("other.app/test.txt", "bad"),
            ("mystery.exe", "bad"), ("script.js", "binary\0payload")
        ]
        for (name, text) in invalid { XCTAssertThrowsError(try WebResource.validate(path: name, data: Data(text.utf8)), name) }
        let actual = try Data(contentsOf: drafts.appendingPathComponent("icon.png"))
        XCTAssertNoThrow(try WebResource.validate(path: "icon.png", data: actual, icon: true))
        XCTAssertThrowsError(try WebResource.validate(path: "icon.jpg", data: actual))
        XCTAssertThrowsError(try WebResource.validate(path: "icon.png", data: actual.prefix(40), icon: true))
    }
}
