import Foundation
import ToolboxCore
import XCTest
@testable import zBox

final class LocalPackageRuntimeTests: XCTestCase {
    let id = "com.example.drafts"
    let fm = FileManager.default
    var repository: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    func profile() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("plugins/\(id)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try fm.copyItem(at: repository.appendingPathComponent("SDK/Examples/drafts"), to: folder.appendingPathComponent("current"))
        return root
    }

    func runtime(_ root: URL) throws -> PluginRuntime {
        try PluginRuntime(dataRootOverride: root, hostVersionOverride: "2.0.5", startUsageTimer: false)
    }

    func seed(_ root: URL) throws -> PluginRuntime {
        let runtime = try runtime(root)
        let path = "plugins/\(id)/current"
        let folder = root.appendingPathComponent(path)
        let index = try LocalWebIndex(root: folder)
        let manifest = try JSONDecoder().decode(Manifest.self, from: index.read("manifest.json", in: folder))
        let identity = try LocalIdentity(manifest: manifest, root: folder, index: index, sha256: nil)
        let record = LocalInstallRecord(id: id, generation: UUID(), package: identity, old: nil,
                                        previous: nil, granted: ["settings.read", "storage.writeText"], opened: true)
        let state = PluginState(installed: true, enabled: true, packagePath: path, version: manifest.version,
                                transaction: record.generation, localOwner: record.owner)
        try runtime.localStore(id).publish(record, index: index, checkpoint: nil) { try runtime.writeRegistry([id: state]) }
        return try self.runtime(root)
    }

    func testOfficialManifestBaselineAndRoutes() throws {
        struct Item: Decodable { let manifest: Manifest; let sha256: String }
        let url = repository.appendingPathComponent("Tests/IntegrationSupport/official-2.0.5.json")
        let items = try JSONDecoder().decode([String: Item].self, from: Data(contentsOf: url))
        XCTAssertEqual(Set(items.keys).union(["official.computer-info"]), Set(HostTools.ids))
        XCTAssertEqual(items.count, 24)
        XCTAssertEqual(items.values.filter { $0.manifest.runtime == "web" }.count, 8)
        XCTAssertEqual(items.keys.filter { HostTools.entry($0) == .settings }.count, 6)
        XCTAssertEqual(items.keys.filter { HostTools.entry($0) == .direct }.count, 3)
        for (id, item) in items {
            XCTAssertFalse(PluginRuntime.isLocal(id))
            XCTAssertEqual(id, item.manifest.id)
            XCTAssertEqual(item.sha256.count, 64)
            XCTAssertNil(PluginCompatibility.issue(item.manifest, hostVersion: "2.0.5"))
            XCTAssertNoThrow(try item.manifest.validateWebConfiguration())
            if item.manifest.runtime == "web" { XCTAssertEqual(HostTools.entry(id), .window) }
        }
    }

    func testFilesAndAuthorizationAreCheckedOnSubsequentReads() throws {
        let root = try profile()
        let host = try seed(root)
        var policy = try XCTUnwrap(host.verifiedPolicy(for: try XCTUnwrap(host.manifests[id])))
        let index = try policy.verifiedIndex()
        policy.authorizationFile = root.appendingPathComponent("grant")
        let url = try XCTUnwrap(policy.authorizationFile)
        try policy.authorizationStamp.write(to: url)
        let old = try LocalWebPolicy(values: policy.values())
        XCTAssertTrue(old.authorizationIsCurrent)
        policy.revision += 1
        try policy.authorizationStamp.write(to: url, options: .atomic)
        XCTAssertFalse(old.authorizationIsCurrent)
        XCTAssertTrue(policy.authorizationIsCurrent)
        try fm.removeItem(at: url)
        XCTAssertFalse(policy.authorizationIsCurrent)
        XCTAssertThrowsError(try index.read("../registry.json", in: policy.root))
        let script = policy.root.appendingPathComponent("app.js")
        let copy = root.appendingPathComponent("copy.js")
        try fm.moveItem(at: script, to: copy)
        try fm.createSymbolicLink(at: script, withDestinationURL: copy)
        XCTAssertThrowsError(try index.read("app.js", in: policy.root))
        XCTAssertThrowsError(try policy.verifiedIndex())
        try fm.removeItem(at: script)
        try Data("changed".utf8).write(to: script)
        XCTAssertThrowsError(try index.read("app.js", in: policy.root))
    }

    func testReceiptWriteFailureAndInterruptedCommitKeepPriorDecision() throws {
        let root = try profile()
        let host = try seed(root)
        let store = host.localStore(id)
        let original = try XCTUnwrap(host.localRecords[id])
        let candidate = LocalInstallRecord(id: id, generation: UUID(), package: original.package,
                                           old: original.owner, previous: original.package, granted: [], opened: false)
        XCTAssertThrowsError(try store.publish(candidate, index: nil, checkpoint: nil) { throw CocoaError(.fileWriteOutOfSpace) })
        XCTAssertFalse(fm.fileExists(atPath: store.folder(candidate.generation).path))
        XCTAssertEqual(try store.read(XCTUnwrap(host.states[id])), original)
        // Left by a process that exited after staging a new receipt, before registry replacement.
        try fm.createDirectory(at: store.folder(candidate.generation), withIntermediateDirectories: true)
        try store.save(candidate)
        let restarted = try runtime(root)
        XCTAssertEqual(restarted.localRecords[id], original)
        XCTAssertFalse(fm.fileExists(atPath: store.folder(candidate.generation).path))
        try fm.removeItem(at: store.folder(original.generation))
        let damaged = try runtime(root)
        XCTAssertFalse(damaged.needsLocalAdoption(id))
        XCTAssertTrue(damaged.localPermissions(id).isEmpty)
        XCTAssertThrowsError(try damaged.verifiedPolicy(for: XCTUnwrap(damaged.manifests[id])))
    }

    func testSettingsAndDataLifecycle() throws {
        let root = try profile()
        let host = try seed(root)
        let data = host.businessRoot(id)
        try PluginSettingsFile(root: data).patch(["private": "never expose", "web.removed": "old"])
        try host.patchSettings(id, changes: ["web.size": "18", "web.title": "offline"])
        XCTAssertEqual(host.settingsValues(id), ["confirmBeforeClosing": "true", "size": "18", "title": "offline", "font": "System", "count": "true"])
        XCTAssertThrowsError(try host.patchSettings(id, changes: ["web.size": "0"]))
        XCTAssertThrowsError(try host.patchSettings(id, changes: ["arbitrary": "value"]))
        XCTAssertThrowsError(try host.setLocalPermission(id, capability: "clipboard.readText", allowed: true))
        try host.setLocalPermission(id, capability: "settings.read", allowed: false)
        XCTAssertEqual(host.settingsValues(id), ["confirmBeforeClosing": "true"])
        XCTAssertEqual(try PluginSettingsFile(root: data).values["web.removed"], "old")
        let restarted = try runtime(root)
        XCTAssertEqual(restarted.localPermissions(id), ["storage.writeText"])
        let backup = root.appendingPathComponent("backup")
        try restarted.exportLocalData(id, to: backup)
        XCTAssertThrowsError(try restarted.deleteLocalData(id))
        restarted.setEnabled(id, false) { XCTAssertTrue($0) }
        try restarted.deleteLocalData(id)
        XCTAssertFalse(fm.fileExists(atPath: data.path))
        XCTAssertEqual(try PluginSettingsFile(root: backup).values["web.size"], "18")
        XCTAssertTrue(try runtime(root).localPermissions(id).isEmpty)
    }

    func testOldHostRegistryRewriteDoesNotAuthorizeOrEraseOwnership() throws {
        let root = try profile()
        let host = try seed(root)
        let original = try XCTUnwrap(host.localRecords[id])
        var state = try XCTUnwrap(host.states[id])
        state.localOwner = nil
        for token in [original.generation, UUID()] {
            state.transaction = token
            try host.writeRegistry([id: state])
            let downgraded = try runtime(root)
            XCTAssertTrue(downgraded.localPermissions(id).isEmpty)
            XCTAssertFalse(downgraded.needsLocalAdoption(id))
            XCTAssertThrowsError(try downgraded.verifiedPolicy(for: XCTUnwrap(downgraded.manifests[id])))
            XCTAssertEqual(try downgraded.localStore(id).repairOwner(state), original.owner)
        }
    }

    func testDataRemovalUsesRegistryCommitPoint() throws {
        let root = try profile()
        let host = try seed(root)
        let tx = PackageTransaction(root: root, id: id)
        try tx.begin(lastCommit: host.states[id]?.transaction)
        let folder = host.businessRoot(id)
        try PluginSettingsFile(root: folder).patch(["untouched": "1"])
        let state = try XCTUnwrap(host.states[id])
        XCTAssertThrowsError(try tx.apply(.settings, path: XCTUnwrap(state.packagePath), settings: nil, changes: [:], removeBusiness: true) { _ in
            XCTAssertFalse(self.fm.fileExists(atPath: folder.path))
            throw CocoaError(.fileWriteNoPermission)
        })
        XCTAssertEqual(try PluginSettingsFile(root: folder).values["untouched"], "1")
        XCTAssertEqual(try runtime(root).localPermissions(id), ["settings.read", "storage.writeText"])
    }

    func testUninstallBeforeAdoptionKeepsRuntimeIdentityWithoutGrants() throws {
        let root = try profile()
        let path = "plugins/\(id)/current"
        let file = root.appendingPathComponent(path + "/manifest.json")
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        legacy["schemaVersion"] = 2
        try JSONSerialization.data(withJSONObject: legacy).write(to: file)
        let host = try runtime(root)
        try host.writeRegistry([id: PluginState(installed: true, enabled: true, packagePath: path, version: legacy["version"] as? String)])
        let before = try runtime(root)
        XCTAssertTrue(before.needsLocalAdoption(id))
        before.uninstall(id) { XCTAssertTrue($0) }
        let after = try runtime(root)
        XCTAssertFalse(try XCTUnwrap(after.states[id]).installed)
        let receipt = try XCTUnwrap(after.localRecords[id])
        XCTAssertEqual(receipt.package.runtime, "web")
        XCTAssertTrue(receipt.granted.isEmpty)
        XCTAssertNil(receipt.package.sha256)
        let native = Manifest(id: id, name: "Other", runtime: "native", entry: "file", capabilities: [])
        XCTAssertThrowsError(try receipt.package.validateSuccessor(native, at: root))
    }
}
