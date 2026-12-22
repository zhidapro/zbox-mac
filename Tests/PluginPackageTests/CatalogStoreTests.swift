import CryptoKit
import ToolboxCore
import XCTest
@testable import PluginPackages

private struct SignedCatalog {
    private let signingKey = Curve25519.Signing.PrivateKey()
    private let resources: URL
    private let root: URL
    private let now = Int(Date().timeIntervalSince1970)

    init(root: URL) throws {
        self.root = root
        resources = root.appendingPathComponent("Resources/Market")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try signingKey.publicKey.rawRepresentation.write(to: resources.appendingPathComponent("public.key"))
    }

    func store() throws -> CatalogStore {
        try CatalogStore(resources: resources.deletingLastPathComponent(), dataRoot: root,
                         hostVersion: "1.1.2", allowedIDs: ["official.diff", "official.pin"])
    }

    func record(_ m: Manifest, archive: URL? = nil) throws -> [String: Any] {
        let version = try XCTUnwrap(m.version)
        let url = CatalogStore.catalogURL.deletingLastPathComponent().appendingPathComponent("packages/\(m.id)/\(version).zbox")
        let data = try archive.map { try Data(contentsOf: $0) } ?? Data("fixture".utf8)
        return [
            "manifest": try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)),
            "downloadURL": url.absoluteString, "bytes": data.count,
            "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            "recommended": true, "preselected": false, "order": 2, "notes": "更新说明",
            "screenshots": ["https://zbox-1311786908.cos.ap-guangzhou.myqcloud.com/apps/assets/screenshots/official.diff/1.0.0.jpeg"]
        ]
    }

    func signed(_ serial: Int, _ entries: [[String: Any]], start: Int = -600, end: Int = 600,
                embed: Bool = false, invalidSignature: Bool = false) throws -> Data {
        let content = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1, "serial": serial, "publishedAt": now + start, "expiresAt": now + end, "releases": entries
        ], options: [.sortedKeys])
        let signature = try signingKey.signature(for: invalidSignature ? Data() : content)
        let envelope = try JSONSerialization.data(withJSONObject: [
            "payload": content.base64EncodedString(), "signature": signature.base64EncodedString()
        ])
        if embed { try envelope.write(to: resources.appendingPathComponent("catalog.json")) }
        return envelope
    }
}

extension PluginPackageTests {
    private func official(_ version: String = "1.0.0", minimum: String? = nil) -> Manifest {
        var m = Manifest(id: "official.diff", name: "文本比对", runtime: "web", entry: "index.html",
                         capabilities: [], version: version)
        m.platforms = ["macos"]
        m.hostProtocol = 1
        m.minimumHostVersion = minimum
        return m
    }

    func testCatalogUsesHighestCompatibleVersionRegardlessOfWireOrder() throws {
        let fixture = try SignedCatalog(root: root)
        let store = try fixture.store()
        var otherPlatform = official("1.11.1")
        otherPlatform.platforms = ["windows-x86_64"]
        var otherProtocol = official("1.10.1")
        otherProtocol.hostProtocol = 2
        let versions = [official("1.2.0"), official("1.10.0"), otherPlatform, otherProtocol,
                        official("1.11.2", minimum: "1.2.0"), official("1.9.0")]
        let entries = try versions.map { try fixture.record($0) }
        for (index, list) in [entries, Array(entries.reversed())].enumerated() {
            let snapshot = try store.accept(fixture.signed(index + 1, list))
            let chosen = try XCTUnwrap(snapshot.releases["official.diff"])
            XCTAssertEqual(chosen.version, "1.10.0")
            XCTAssertNil(chosen.compatibilityIssue)
            XCTAssertTrue(chosen.recommended)
            XCTAssertEqual(chosen.screenshots.count, 1)
        }
        let unavailable = try store.accept(fixture.signed(3, Array(entries[2...4])))
        let item = try XCTUnwrap(unavailable.releases["official.diff"])
        XCTAssertEqual(item.version, "1.11.2")
        XCTAssertNotNil(item.compatibilityIssue)
        XCTAssertThrowsError(try item.checkEligibility())
    }

    func testCatalogWithdrawalSurvivesRestartAndRejectsInvalidRevisions() throws {
        let fixture = try SignedCatalog(root: root), store = try fixture.store()
        let record = try fixture.record(official())
        let embedded = try fixture.signed(10, [record], embed: true)
        XCTAssertEqual(try store.load().releases.count, 1)
        let withdrawal = try fixture.signed(11, [])
        XCTAssertTrue(try store.accept(withdrawal).releases.isEmpty)
        let restarted = try fixture.store()
        XCTAssertEqual(try restarted.accept(withdrawal).serial, 11)
        let invalid = try [
            embedded, fixture.signed(11, [record]), fixture.signed(12, [record], invalidSignature: true),
            fixture.signed(13, [record], end: -1), fixture.signed(14, [record], start: 120),
            fixture.signed(15, [record, record]), Data(repeating: 0, count: CatalogStore.maxCatalogBytes + 1)
        ]
        for envelope in invalid { XCTAssertThrowsError(try restarted.accept(envelope)) }
        let offline = try fixture.store().load()
        XCTAssertTrue(offline.releases.isEmpty)
        XCTAssertEqual(offline.serial, 11)
    }

    func testExpiredBaselineRemainsBrowsableButDoesNotAuthorizeInstall() throws {
        let fixture = try SignedCatalog(root: root)
        let record = try fixture.record(official())
        _ = try fixture.signed(5, [record], end: -1, embed: true)
        let store = try fixture.store()
        let expired = try store.load()
        XCTAssertFalse(expired.isCurrent)
        XCTAssertThrowsError(try XCTUnwrap(expired.releases["official.diff"]).checkEligibility())
        XCTAssertThrowsError(try store.accept(fixture.signed(4, [record])))
        XCTAssertTrue(try store.accept(fixture.signed(6, [record])).isCurrent)
    }

    func testCopiedCatalogUsesNewBucketWithoutChangingSignedRevision() throws {
        let fixture = try SignedCatalog(root: root), store = try fixture.store()
        let current = "https://zbox-1311786908.cos.ap-guangzhou.myqcloud.com/apps"
        let former = "https://zbox-app-1311786908.cos.ap-guangzhou.myqcloud.com/apps"
        let package = "/macos/packages/official.diff/1.0.0.zbox"
        let screenshot = "/assets/screenshots/official.diff/1.0.0.jpeg"
        XCTAssertEqual(CatalogStore.catalogURL.absoluteString, current + "/macos/catalog.json")
        var old = try fixture.record(official())
        old["downloadURL"] = former + package
        old["screenshots"] = [former + screenshot]
        let serial = 1797919908
        let signed = try fixture.signed(serial, [old])
        let release = try XCTUnwrap(store.accept(signed).releases["official.diff"])
        XCTAssertEqual(release.downloadURL.absoluteString, current + package)
        XCTAssertEqual(release.screenshots.map(\.absoluteString), [current + screenshot])
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("market/catalog.json")), signed)
        let restarted = try fixture.store()
        XCTAssertThrowsError(try restarted.accept(fixture.signed(serial, [fixture.record(official())])))
        XCTAssertThrowsError(try restarted.accept(fixture.signed(serial + 1, [old])))
        XCTAssertNoThrow(try restarted.accept(fixture.signed(serial + 1, [fixture.record(official())])))
    }

    func testSignedEntryMustUseCanonicalCOSPathsAndReasonableSizes() throws {
        let fixture = try SignedCatalog(root: root), store = try fixture.store()
        let good = try fixture.record(official())
        let patches: [[String: Any]] = [
            ["downloadURL": "https://zbox-1311786908.cos.ap-guangzhou.myqcloud.com/apps/beta/macos/packages/official.diff/1.0.0.zbox"],
            ["screenshots": ["https://zbox-1311786908.cos.ap-guangzhou.myqcloud.com/apps/beta/assets/screenshots/official.diff/1.0.0.jpeg"]],
            ["downloadURL": "https://example.org/apps/macos/packages/official.diff/1.0.0.zbox"],
            ["downloadURL": (try XCTUnwrap(good["downloadURL"] as? String)) + "?download=true"],
            ["screenshots": ["https://zbox-1311786908.cos.ap-guangzhou.myqcloud.com/apps/assets/screenshots/../private.png"]],
            ["screenshots": ["file:///tmp/image.png"]], ["bytes": 0], ["bytes": PluginPackage.maxArchiveBytes + 1],
            ["sha256": String(repeating: "z", count: 64)]
        ]
        for patch in patches {
            let candidate = try fixture.signed(1, [good.merging(patch) { _, replacement in replacement }])
            XCTAssertThrowsError(try store.accept(candidate))
        }
        XCTAssertThrowsError(try store.load())
    }

    func testOfficialPackageRequiresSignedMetadataAndCannotBeImportedLocally() throws {
        let fixture = try SignedCatalog(root: root), store = try fixture.store()
        let m = official(), file = try archive(m), good = try fixture.record(m, archive: file)
        let snapshot = try store.accept(fixture.signed(1, [good]))
        let release = try XCTUnwrap(snapshot.releases[m.id])
        let staging = root.appendingPathComponent("staging")
        let prepared = try PluginPackage.prepareOfficial(file: file, release: release, stagingRoot: staging)
        XCTAssertEqual(prepared.manifest.id, m.id)
        let claimed = PluginRelease(id: release.id, version: release.version, downloadURL: release.downloadURL, sha256: release.sha256)
        XCTAssertThrowsError(try prepare(file, release: claimed))
        var changed = m
        changed.summary = "目录和安装包不同"
        let patches: [[String: Any]] = [
            ["manifest": try JSONSerialization.jsonObject(with: JSONEncoder().encode(changed))],
            ["bytes": release.bytes + 1], ["sha256": String(repeating: "0", count: 64)]
        ]
        for (i, patch) in patches.enumerated() {
            let signed = try fixture.signed(i + 2, [good.merging(patch) { _, replacement in replacement }])
            let other = try XCTUnwrap(store.accept(signed).releases[m.id])
            XCTAssertThrowsError(try PluginPackage.prepareOfficial(file: file, release: other, stagingRoot: staging))
        }
        let legacy = root.appendingPathComponent("旧版测试.zhplugin")
        try FileManager.default.moveItem(at: file, to: legacy)
        XCTAssertThrowsError(try prepare(legacy))
    }

    func testOfficialActionAndFieldSpellingsDoNotRelaxThirdPartyRules() throws {
        let actions = [PluginAction(id: "open", title: "打开"),
                       PluginAction(id: "reminders.pauseToday", title: "暂停", output: ["sourceID": "来源"])]
        let fixture = try SignedCatalog(root: root)
        var signedApp = official()
        signedApp.actions = actions
        let file = try archive(signedApp)
        let signed = try fixture.signed(1, [fixture.record(signedApp, archive: file)])
        let release = try XCTUnwrap(fixture.store().accept(signed).releases[signedApp.id])
        XCTAssertNoThrow(try PluginPackage.prepareOfficial(file: file, release: release,
                                                           stagingRoot: root.appendingPathComponent("staging")))
        var local = manifest()
        local.actions = actions
        XCTAssertThrowsError(try prepare(archive(local)))
    }

    func testThirdPartyPackagesSupportChineseAndLegacyFileNames() throws {
        let file = try archive()
        for name in ["示例.zbox", "旧版.zhplugin", "示例.zip"] {
            let destination = root.appendingPathComponent(name)
            try FileManager.default.copyItem(at: file, to: destination)
            if name.hasSuffix(".zip") { XCTAssertThrowsError(try prepare(destination)) }
            else { XCTAssertEqual(try prepare(destination).manifest.id, manifest().id) }
        }
    }

    func testUnsignedNativePayloadRejectedEvenWhenListedInSignedCatalog() throws {
        let fixture = try SignedCatalog(root: root), store = try fixture.store()
        let entry = "PinPlugin.app/Contents/MacOS/zbox-pin"
        var m = Manifest(id: "official.pin", name: "贴图展示", runtime: "native", entry: entry, capabilities: [], version: "1.0.0")
        m.platforms = [PluginPackage.platform]
        m.hostProtocol = 1
        let file = try archive(m, extras: [(entry, .file, Data("synthetic".utf8))])
        let revision = try fixture.signed(1, [fixture.record(m, archive: file)])
        let release = try XCTUnwrap(store.accept(revision).releases[m.id])
        XCTAssertThrowsError(try PluginPackage.prepareOfficial(file: file, release: release, stagingRoot: root.appendingPathComponent("staging"))) {
            XCTAssertTrue($0.localizedDescription.contains("发布者"), $0.localizedDescription)
        }
    }
}
