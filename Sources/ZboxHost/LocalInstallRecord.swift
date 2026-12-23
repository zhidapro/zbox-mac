import Foundation
import ToolboxCore
import PluginPackages

/// Ordinary imports can never acquire a signed catalog's identity. The registry keeps
/// its existing transaction token. A private directory named by that token owns the
/// receipt, installed file index and (at most) one previously working Web version.
struct LocalIdentity: Codable, Equatable {
    let version: String
    let sha256: String?
    let indexDigest: String
    let runtime: String
    let entry: String
    let dataVersion: Int
    let nativeRequirement: Data?

    init(manifest: Manifest, root: URL, index: LocalWebIndex, sha256: String?) throws {
        guard let version = manifest.version, PluginCompatibility.version(version) != nil else { throw WireError.invalid }
        self.version = version
        self.sha256 = sha256
        indexDigest = index.digest
        runtime = manifest.runtime
        entry = manifest.entry
        dataVersion = manifest.dataVersion ?? 1
        nativeRequirement = runtime == "native" ? try CodeIdentity.signingRequirement(manifest.resolvedEntry(in: root)) : nil
    }

    func validateSuccessor(_ manifest: Manifest, at root: URL) throws {
        guard runtime == manifest.runtime, dataVersion == (manifest.dataVersion ?? 1) else {
            throw PluginPackageError("不能更换运行方式或数据格式，请使用新 ID。 / Runtime or data format changed. Use a separate ID.")
        }
        if runtime == "native" {
            guard entry == manifest.entry else { throw CodeIdentity.Mismatch() }
            if let nativeRequirement { try CodeIdentity.validate(candidate: manifest.resolvedEntry(in: root), identity: nativeRequirement) }
        }
    }
}

/// Kept with the registry so a missing receipt can be repaired without ever
/// recovering its grants or trusting a new publisher solely by application ID.
struct LocalOwner: Codable, Equatable {
    let package: LocalIdentity
    let highestVersion: String
    let highestSHA256: String?
}

struct LocalInstallRecord: Codable, Equatable {
    let id: String
    let generation: UUID
    let package: LocalIdentity
    let highestVersion: String
    let highestSHA256: String?
    var previous: LocalIdentity?
    var granted: Set<String>
    var opened: Bool
    let policyVersion: Int
    var owner: LocalOwner { .init(package: package, highestVersion: highestVersion, highestSHA256: highestSHA256) }

    init(id: String, generation: UUID, package: LocalIdentity, old: LocalOwner?,
         previous: LocalIdentity?, granted: Set<String>, opened: Bool) {
        self.id = id
        self.generation = generation
        self.package = package
        self.previous = previous
        self.granted = granted
        self.opened = opened
        policyVersion = 1
        if let old, let current = PluginCompatibility.version(package.version),
           let high = PluginCompatibility.version(old.highestVersion), current.lexicographicallyPrecedes(high) {
            highestVersion = old.highestVersion
            highestSHA256 = old.highestSHA256
        } else {
            highestVersion = package.version
            highestSHA256 = package.sha256
        }
    }
}

struct LocalInstallStore {
    let root: URL
    let id: String
    private var parent: URL { root.appendingPathComponent("local-packages/\(id)", isDirectory: true) }
    func folder(_ token: UUID) -> URL { parent.appendingPathComponent(token.uuidString, isDirectory: true) }
    func checkpoint(_ token: UUID) -> URL { folder(token).appendingPathComponent("previous", isDirectory: true) }
    private let fm = FileManager.default

    func read(_ state: PluginState) throws -> LocalInstallRecord? {
        guard let token = state.transaction, fm.fileExists(atPath: folder(token).path) else {
            guard state.localOwner == nil, !fm.fileExists(atPath: parent.path) else { throw Self.damaged }
            return nil
        }
        let record = try JSONDecoder().decode(LocalInstallRecord.self, from: Data(contentsOf: folder(token).appendingPathComponent("record.json")))
        guard record.id == id, record.policyVersion == 1, record.generation == token, state.localOwner == record.owner,
              record.package.version == state.version, record.package.sha256 == state.sha256 else { throw Self.damaged }
        return record
    }

    // Old hosts discard unknown registry fields. Use remaining identity evidence
    // only as an additional constraint on explicit repair, never to grant access.
    func repairOwner(_ state: PluginState) throws -> LocalOwner {
        if let owner = state.localOwner { return owner }
        let tokens = try fm.contentsOfDirectory(atPath: parent.path).compactMap(UUID.init(uuidString:))
        guard tokens.count == 1, let token = tokens.first else { throw Self.damaged }
        let record = try JSONDecoder().decode(LocalInstallRecord.self, from: Data(contentsOf: folder(token).appendingPathComponent("record.json")))
        guard record.id == id, record.generation == token else { throw Self.damaged }
        return record.owner
    }

    func save(_ record: LocalInstallRecord) throws {
        try JSONEncoder().encode(record).write(to: folder(record.generation).appendingPathComponent("record.json"), options: .atomic)
    }

    func verify(_ record: LocalInstallRecord, payload: URL) throws {
        let data = try Data(contentsOf: folder(record.generation).appendingPathComponent("index.json"))
        let index = try JSONDecoder().decode(LocalWebIndex.self, from: data)
        guard index.digest == record.package.indexDigest, try LocalWebIndex(root: payload) == index else { throw Self.damaged }
    }

    static let damaged = PluginPackageError("轻应用文件或安装记录已变化，请重新导入原包修复。 / Package changed. Reimport the original archive to repair it.")

    // The directory is published before the atomic registry write. If that write
    // fails, the old registry still points at the original receipt and payload.
    func publish(_ record: LocalInstallRecord, index: LocalWebIndex?, checkpoint: URL?, commit: () throws -> Void) throws {
        let directory = folder(record.generation)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            try save(record)
            if let index {
                try JSONEncoder().encode(index).write(to: directory.appendingPathComponent("index.json"), options: .atomic)
            }
            if let checkpoint { try fm.moveItem(at: checkpoint, to: self.checkpoint(record.generation)) }
            try commit()
        } catch {
            try? fm.removeItem(at: directory)
            try? removeEmptyDirectory()
            throw error
        }
        prune(keeping: record.generation)
    }

    private func removeEmptyDirectory() throws {
        if try fm.contentsOfDirectory(atPath: parent.path).isEmpty { try fm.removeItem(at: parent) }
    }

    func discard(_ token: UUID) {
        try? fm.removeItem(at: folder(token))
        try? removeEmptyDirectory()
    }

    func prune(keeping token: UUID) {
        for name in (try? fm.contentsOfDirectory(atPath: parent.path)) ?? [] {
            guard let uuid = UUID(uuidString: name), uuid != token else { continue }
            try? fm.removeItem(at: folder(uuid))
        }
        try? removeEmptyDirectory()
    }
}

/// Materialize the recovery point *before* changing the payload. Keep the latest
/// successfully opened version across a chain of updates nobody has opened yet.
struct LocalCommit {
    let package: LocalIdentity
    let index: LocalWebIndex
    let old: LocalInstallRecord?
    let repairOwner: LocalOwner?
    let granted: Set<String>
    let restoring: Bool
    let repairing: Bool

    func stageCheckpoint(_ runtime: PluginRuntime, tx: PackageTransaction) throws -> (LocalIdentity?, URL?) {
        let id = tx.id
        guard let old, package.runtime == "web", !restoring, runtime.states[id]?.installed == true else { return (nil, nil) }
        let fm = FileManager.default
        let checkpoint = tx.directory.appendingPathComponent("previous", isDirectory: true)
        let payload = checkpoint.appendingPathComponent("payload", isDirectory: true)
        if old.opened && !repairing {
            try runtime.localStore(id).verify(old, payload: runtime.package(id))
            try fm.createDirectory(at: checkpoint, withIntermediateDirectories: true)
            try fm.copyItem(at: runtime.package(id), to: payload)
            let data = runtime.businessRoot(id)
            if fm.fileExists(atPath: data.path) {
                try fm.copyItem(at: data, to: checkpoint.appendingPathComponent("business"))
            }
            guard try LocalWebIndex(root: payload).digest == old.package.indexDigest else { throw LocalInstallStore.damaged }
            return (old.package, checkpoint)
        }
        if let previous = old.previous {
            try fm.copyItem(at: runtime.localStore(id).checkpoint(old.generation), to: checkpoint)
            guard try LocalWebIndex(root: payload).digest == previous.indexDigest else { throw LocalInstallStore.damaged }
            return (previous, checkpoint)
        }
        return (nil, nil)
    }
}
