import Foundation
import Darwin
import PluginPackages
import ToolboxCore

/// The registry token is the commit point. Keep rollback material until the new registry is durable.
struct PackageTransaction {
    enum Operation: String, Codable { case install, uninstall, settings }
    struct Journal: Codable {
        let token: UUID
        let operation: Operation
        let relativePath: String
        let hadPayload: Bool
        let candidateInode: UInt64?
        let changesSettings: Bool
        let previousSettings: Data?
    }

    let root: URL
    let id: String
    private let fm = FileManager.default
    var directory: URL { root.appendingPathComponent(".package-transactions").appendingPathComponent(id) }
    var staged: URL { directory.appendingPathComponent("payload") }
    private var business: URL { root.appendingPathComponent("business/\(id)") }
    private var retiredData: URL { directory.appendingPathComponent("retired-data") }
    private var marker: URL { directory.appendingPathComponent("journal.json") }

    func begin(lastCommit: UUID?) throws {
        try recover(lastCommit: lastCommit)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    func discardUnjournaled() {
        if !fm.fileExists(atPath: marker.path) { try? fm.removeItem(at: directory) }
    }

    private func inode(_ url: URL) throws -> UInt64 {
        guard let number = try fm.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber else { throw POSIXError(.EIO) }
        return number.uint64Value
    }

    private func swap(_ destination: URL) throws {
        guard renameatx_np(AT_FDCWD, staged.path, AT_FDCWD, destination.path, UInt32(RENAME_SWAP)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    func apply(_ operation: Operation, path: String, settings: PluginSettingsFile?, changes: [String: String],
               removeBusiness: Bool = false, commit: (UUID) throws -> Void) throws {
        guard PluginPackage.safePath(path), path.hasPrefix("plugins/\(id)/") else { throw CocoaError(.fileReadInvalidFileName) }
        let destination = root.appendingPathComponent(path)
        let record = Journal(token: UUID(), operation: operation, relativePath: path,
                             hadPayload: fm.fileExists(atPath: destination.path),
                             candidateInode: operation == .install ? try inode(staged) : nil,
                             changesSettings: !changes.isEmpty, previousSettings: settings?.original)
        try JSONEncoder().encode(record).write(to: marker, options: .atomic)
        do {
            switch operation {
            case .install:
                if record.hadPayload { try swap(destination) }
                else {
                    try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.moveItem(at: staged, to: destination)
                }
            case .settings:
                if removeBusiness, fm.fileExists(atPath: business.path) {
                    try fm.moveItem(at: business, to: retiredData)
                }
            case .uninstall:
                if record.hadPayload { try fm.moveItem(at: destination, to: staged) }
            }
            try settings?.patch(changes)
            try commit(record.token)
        } catch {
            try recover(lastCommit: nil)
            throw error
        }
        try? fm.removeItem(at: directory)
    }

    func recover(lastCommit: UUID?) throws {
        guard fm.fileExists(atPath: directory.path) else { return }
        if fm.fileExists(atPath: marker.path) {
            let record = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: marker))
            guard PluginPackage.safePath(record.relativePath), record.relativePath.hasPrefix("plugins/\(id)/") else { throw CocoaError(.fileReadCorruptFile) }
            let destination = root.appendingPathComponent(record.relativePath)
            if record.token != lastCommit {
                switch record.operation {
                case .install:
                    if fm.fileExists(atPath: destination.path), try inode(destination) == record.candidateInode {
                        if record.hadPayload { try swap(destination) } else { try fm.removeItem(at: destination) }
                    }
                case .settings:
                    if fm.fileExists(atPath: retiredData.path) {
                        try fm.moveItem(at: retiredData, to: business)
                    }
                case .uninstall:
                    if fm.fileExists(atPath: staged.path) { try fm.moveItem(at: staged, to: destination) }
                }
                if PluginRuntime.isLocal(id) {
                    LocalInstallStore(root: root, id: id).discard(record.token)
                }
                if record.changesSettings {
                    let url = root.appendingPathComponent("business/\(id)/settings.json")
                    if let previous = record.previousSettings { try previous.write(to: url, options: .atomic) }
                    else if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
                }
            }
            try fm.removeItem(at: marker)
        }
        try fm.removeItem(at: directory)
    }
}
