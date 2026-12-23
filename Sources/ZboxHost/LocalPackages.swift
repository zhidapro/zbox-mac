import Foundation
import ToolboxCore
import PluginPackages

struct LocalPreview {
    enum Kind { case install, reinstall, update, repair, current }
    fileprivate let prepared: PreparedPlugin
    fileprivate let target: PluginState?
    fileprivate let change: LocalCommit
    let kind: Kind
    let inheritsData: Bool
    let rollbackVersion: String?
    var permissions: Set<String> { change.granted }
    var manifest: Manifest { prepared.manifest }
    var sha256: String { prepared.sha256 }
    var size: Int64 { prepared.archiveBytes }
    fileprivate var source: URL { prepared.root.appendingPathComponent("payload", isDirectory: true) }
    var iconURL: URL? { manifest.icon.map { source.appendingPathComponent($0) } }
}

extension PluginRuntime {
    static func isLocal(_ id: String) -> Bool {
        PluginPackage.validID(id) && id.contains(".") && !id.hasPrefix("official.") && !id.hasPrefix("dev.")
    }

    func localStore(_ id: String) -> LocalInstallStore { LocalInstallStore(root: dataRoot, id: id) }

    func loadLocalRecords() {
        // Resolve interrupted receipts after PackageTransaction has reconciled the payload.
        for (id, state) in states where Self.isLocal(id) {
            do {
                let store = localStore(id)
                if let record = try store.read(state) {
                    localRecords[id] = record
                    store.prune(keeping: record.generation)
                }
            } catch { launchFailures[id] = LocalInstallStore.damaged.localizedDescription }
        }
    }

    func localOwnerForRemoval(_ id: String) throws -> LocalOwner? {
        guard Self.isLocal(id), let state = states[id] else { return nil }
        if let owner = state.localOwner ?? (try? localStore(id).repairOwner(state)) { return owner }
        guard let manifest = manifests[id] else { return nil }
        let root = package(id)
        let identity = try LocalIdentity(manifest: manifest, root: root, index: LocalWebIndex(root: root), sha256: state.sha256)
        return LocalOwner(package: identity, highestVersion: identity.version, highestSHA256: identity.sha256)
    }

    func previewLocal(_ request: PluginInstallRequest, completion: @escaping (Result<LocalPreview, Error>) -> Void) {
        let staging = sessionRoot.appendingPathComponent("install", isDirectory: true)
        installationQueue.async {
            let result = Result { () -> (PreparedPlugin, LocalIdentity, LocalWebIndex) in
                let prepared = try PluginPackage.prepare(request, stagingRoot: staging)
                let source = prepared.root.appendingPathComponent("payload")
                let index = try LocalWebIndex(root: source)
                let identity = try LocalIdentity(manifest: prepared.manifest, root: source, index: index, sha256: prepared.sha256)
                return (prepared, identity, index)
            }
            DispatchQueue.main.async { [self] in
                completion(Result {
                    let (prepared, identity, index) = try result.get()
                    return try inspectLocal(prepared, identity: identity, index: index)
                })
            }
        }
    }

    private func inspectLocal(_ prepared: PreparedPlugin, identity: LocalIdentity, index: LocalWebIndex) throws -> LocalPreview {
        let manifest = prepared.manifest, id = manifest.id
        let source = prepared.root.appendingPathComponent("payload")
        guard Self.isLocal(id), !changingPackages.contains(id), !stoppingForExit,
              let version = PluginCompatibility.version(identity.version) else { throw WireError.invalid }
        if let issue = PluginCompatibility.issue(manifest, hostVersion: hostVersion) { throw PluginPackageError(issue) }
        let state = states[id], installed = state?.installed == true, existing = manifests[id]
        let old: LocalInstallRecord?
        var recovery: LocalOwner?
        do { old = try state.flatMap { try localStore(id).read($0) } }
        catch {
            guard let state, localRecords[id] == nil else { throw LocalInstallStore.damaged }
            let owner = try localStore(id).repairOwner(state)
            guard state.sha256 == identity.sha256 ||
                  (state.sha256 == nil && owner.package.indexDigest == identity.indexDigest) else { throw LocalInstallStore.damaged }
            old = nil
            recovery = owner
        }
        let inherits = state != nil || FileManager.default.fileExists(atPath: businessRoot(id).path)
        if let owner = old?.package ?? recovery?.package {
            try owner.validateSuccessor(manifest, at: source)
        } else if let existing {
            guard existing.runtime == manifest.runtime, (existing.dataVersion ?? 1) == identity.dataVersion else {
                throw PluginPackageError("原轻应用的运行方式或数据格式不同。 / Runtime or data format changed.")
            }
            if existing.runtime == "native" {
                guard manifest.entry == existing.entry else { throw CodeIdentity.Mismatch() }
                try CodeIdentity.validateUpdate(current: existing.resolvedEntry(in: package(id)), candidate: manifest.resolvedEntry(in: source))
            }
        } else if installed && state?.sha256 != identity.sha256 {
            throw LocalInstallStore.damaged
        }
        let high = old?.highestVersion ?? recovery?.highestVersion ?? state?.version ?? existing?.version
        let digest = old?.highestSHA256 ?? recovery?.highestSHA256 ?? state?.sha256
        let exactRepair = installed && state?.version == manifest.version &&
            (state?.sha256 == prepared.sha256 || recovery?.package.indexDigest == identity.indexDigest)
        if !exactRepair, let high, let highest = PluginCompatibility.version(high) {
            if version.lexicographicallyPrecedes(highest) {
                throw PluginPackageError("不能直接降级。已安装过 \(high)，请使用恢复上一版本。 / Downgrades require a verified restore point.")
            }
            if version == highest, digest != prepared.sha256 {
                throw PluginPackageError("同一版本的内容不同或原包摘要缺失，请递增 version。 / Different archive for this version. Increase version.")
            }
        }
        var kind: LocalPreview.Kind = installed ? .update : (inherits ? .reinstall : .install)
        if exactRepair {
            kind = .repair
            if let old, (try? localStore(id).verify(old, payload: package(id))) != nil { kind = .current }
        }
        let checkpoint = installed && manifest.runtime == "web" ? (old?.opened == true && kind == .update ? old?.package : old?.previous) : nil
        if kind != .current {
            try checkSpace(id, index: index, checkpoint: checkpoint != nil)
        }
        let supported = Set(manifest.capabilities).intersection(WebResource.capabilities)
        var granted = supported.subtracting(["file.export"])
        if installed, let old {
            granted = old.granted.intersection(supported)
            if old.package.sha256 != identity.sha256 {
                granted.remove("file.export")
                if Set(manifest.web?.storageDirectories ?? []) != Set(existing?.web?.storageDirectories ?? []) {
                    granted.subtract(["storage.readText", "storage.writeText"])
                }
            }
        }
        if manifest.runtime != "web" || recovery != nil { granted = [] }
        let change = LocalCommit(package: identity, index: index, old: old, repairOwner: recovery, granted: granted, restoring: false, repairing: kind == .repair)
        return LocalPreview(prepared: prepared, target: state, change: change, kind: kind,
                            inheritsData: inherits, rollbackVersion: checkpoint?.version)
    }

    private func checkSpace(_ id: String, index: LocalWebIndex, checkpoint: Bool) throws {
        let fm = FileManager.default
        var required = Int64(index.byteCount) + 1024 * 1024
        if checkpoint {
            let old = localRecords[id]
            let sources = old?.opened == true ? [package(id), businessRoot(id)] : old.map { [localStore(id).checkpoint($0.generation)] } ?? []
            for url in sources where fm.fileExists(atPath: url.path) {
                guard let files = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { throw WireError.invalid }
                for case let file as URL in files { required += Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
            }
        }
        let free = try fm.attributesOfFileSystem(forPath: dataRoot.path)[.systemFreeSize] as? NSNumber
        if let free, free.int64Value < required {
            let size = ByteCountFormatter.string(fromByteCount: required, countStyle: .file)
            throw PluginPackageError("安装和恢复点需要 \(size) 可用空间。 / Installation and recovery require \(size) free space.")
        }
    }

    func commitLocal(_ preview: LocalPreview, completion: @escaping (Result<String, Error>) -> Void) {
        let manifest = preview.manifest, id = manifest.id
        let validate = { [self] in
            guard !stoppingForExit, states[id] == preview.target, localRecords[id] == preview.change.old,
                  try LocalWebIndex(root: preview.source) == preview.change.index else { throw LocalInstallStore.damaged }
            if let owner = preview.change.repairOwner, let state = states[id] {
                guard try localStore(id).repairOwner(state) == owner else { throw LocalInstallStore.damaged }
            } else if try states[id].flatMap({ try localStore(id).read($0) }) != preview.change.old {
                throw LocalInstallStore.damaged
            }
            try checkSpace(id, index: preview.change.index, checkpoint: preview.rollbackVersion != nil)
        }
        do {
            try validate()
            if preview.kind == .current {
                guard let record = localRecords[id] else { throw WireError.invalid }
                try localStore(id).verify(record, payload: package(id))
                completion(.success(id))
                return
            }
            replacePackage(preview.source, manifest: manifest, sha256: preview.sha256, local: preview.change,
                           validate: validate, completion: completion)
        } catch { completion(.failure(error)) }
    }

    func previousVersion(_ id: String) -> String? {
        guard states[id]?.installed == true, let record = localRecords[id], let previous = record.previous,
              FileManager.default.fileExists(atPath: localStore(id).checkpoint(record.generation).appendingPathComponent("payload").path) else { return nil }
        return previous.version
    }

    func restoreLocal(_ id: String, completion: @escaping (Result<String, Error>) -> Void) {
        do {
            guard let old = localRecords[id], let previous = old.previous, let state = states[id], state.installed,
                  old.package.runtime == "web", previous.runtime == "web",
                  old.package.dataVersion == previous.dataVersion else { throw WireError.invalid }
            let root = localStore(id).checkpoint(old.generation).appendingPathComponent("payload")
            let index = try LocalWebIndex(root: root)
            guard index.digest == previous.indexDigest else { throw LocalInstallStore.damaged }
            let manifest = try PluginPackage.decodeManifest(index.read("manifest.json", in: root))
            try PluginPackage.validate(manifest, in: root)
            guard manifest.id == id, manifest.version == previous.version, manifest.runtime == "web",
                  (manifest.dataVersion ?? 1) == previous.dataVersion else { throw LocalInstallStore.damaged }
            if let issue = PluginCompatibility.issue(manifest, hostVersion: hostVersion) { throw PluginPackageError(issue) }
            var granted = old.granted.intersection(manifest.capabilities)
            granted.remove("file.export")
            if Set(manifests[id]?.web?.storageDirectories ?? []) != Set(manifest.web?.storageDirectories ?? []) {
                granted.subtract(["storage.readText", "storage.writeText"])
            }
            let change = LocalCommit(package: previous, index: index, old: old, repairOwner: nil, granted: granted, restoring: true, repairing: false)
            try checkSpace(id, index: index, checkpoint: false)
            replacePackage(root, manifest: manifest, sha256: previous.sha256, local: change, validate: { [self] in
                guard !stoppingForExit, states[id] == state, localRecords[id] == old,
                      try localStore(id).read(state) == old, try LocalWebIndex(root: root) == index else { throw LocalInstallStore.damaged }
            }, completion: completion)
        } catch { completion(.failure(error)) }
    }

    func needsLocalAdoption(_ id: String) -> Bool {
        guard Self.isLocal(id), let state = states[id], state.installed, state.localOwner == nil,
              let manifest = manifests[id], manifest.runtime == "web", manifest.schemaVersion < 3,
              localRecords[id] == nil else { return false }
        do { return try localStore(id).read(state) == nil } catch { return false }
    }

    func adoptLocal(_ id: String, completion: @escaping (Result<String, Error>) -> Void) {
        do {
            guard needsLocalAdoption(id), let manifest = manifests[id], let state = states[id], runs[id] == nil,
                  !stoppingForExit, changingPackages.insert(id).inserted else { throw WireError.invalid }
            defer { changingPackages.remove(id) }
            let root = package(id)
            let index = try LocalWebIndex(root: root)
            let actual = try PluginPackage.decodeManifest(index.read("manifest.json", in: root))
            try PluginPackage.validate(actual, in: root)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            guard state.version == nil || actual.version == state.version, try encoder.encode(actual) == encoder.encode(manifest),
                  PluginCompatibility.issue(actual, hostVersion: hostVersion) == nil else { throw LocalInstallStore.damaged }
            let identity = try LocalIdentity(manifest: actual, root: root, index: index, sha256: state.sha256)
            let granted = Set(actual.capabilities).intersection(WebResource.capabilities).subtracting(["file.export", "clipboard.writeText"])
            let tx = PackageTransaction(root: dataRoot, id: id)
            try tx.begin(lastCommit: state.transaction)
            defer { tx.discardUnjournaled() }
            var next = states
            try tx.apply(.settings, path: state.packagePath ?? "plugins/\(id)/current", settings: nil, changes: [:]) { token in
                let record = LocalInstallRecord(id: id, generation: token, package: identity, old: nil,
                                                previous: nil, granted: granted, opened: false)
                next[id]?.transaction = token
                next[id]?.version = identity.version
                next[id]?.localOwner = record.owner
                try localStore(id).publish(record, index: index, checkpoint: nil) { try writeRegistry(next) }
                localRecords[id] = record
            }
            states = next
            launchFailures[id] = nil
        } catch { completion(.failure(error)); return }
        changed?()
        completion(.success(id))
    }
}
