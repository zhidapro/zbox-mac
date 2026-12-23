import Foundation
import CryptoKit
import Darwin

/// Derived from the installed bytes, independently of the digest of the compressed archive.
/// The control channel carries only the digest. The container rebuilds the index, then
/// verifies the exact bytes it serves instead of trusting a path it checked earlier.
public struct LocalWebIndex: Codable, Equatable {
    private struct File: Codable, Equatable {
        let size: Int
        let sha256: String
        init(_ data: Data) {
            size = data.count
            sha256 = LocalWebIndex.hash(data)
        }
    }
    private let files: [String: File]
    public var byteCount: Int { files.values.reduce(0) { $0 + $1.size } }

    public var digest: String {
        var data = Data()
        for key in files.keys.sorted() {
            guard let file = files[key] else { continue }
            data.append(contentsOf: "\(key)\0\(file.size)\0\(file.sha256)\n".utf8)
        }
        return Self.hash(data)
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public init(root: URL) throws {
        var result = [String: File](), paths = Set<String>(), remaining = 256 * 1024 * 1024
        var pending = [""]
        while let prefix = pending.popLast() {
            let folder = root.appendingPathComponent(prefix, isDirectory: true)
            let attrs = try FileManager.default.attributesOfItem(atPath: folder.path)
            guard attrs[.type] as? FileAttributeType == .typeDirectory else { throw WireError.invalid }
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
                let path = prefix + name
                guard WebConfiguration.safeKey(path), paths.insert(path.lowercased()).inserted else { throw WireError.invalid }
                let attrs = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)
                if attrs[.type] as? FileAttributeType == .typeDirectory {
                    pending.append(path + "/")
                } else {
                    guard result.count < 4096, attrs[.type] as? FileAttributeType == .typeRegular else { throw WireError.invalid }
                    let bytes = try Self.load(path, in: root, limit: remaining)
                    remaining -= bytes.count
                    result[path.precomposedStringWithCanonicalMapping] = File(bytes)
                }
            }
        }
        guard let manifest = result["manifest.json"], manifest.size <= 65_536 else { throw WireError.invalid }
        files = result
    }

    public func read(_ path: String, in root: URL) throws -> Data {
        guard WebConfiguration.safeKey(path), let file = files[path] else { throw WireError.invalid }
        let data = try Self.load(path, in: root, limit: file.size)
        guard File(data) == file else { throw WireError.invalid }
        return data
    }

    private static func load(_ path: String, in root: URL, limit: Int) throws -> Data {
        // Reject links in any component, including links swapped in after enumeration.
        let directory = open(root.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard directory >= 0 else { throw WireError.invalid }
        defer { close(directory) }
        let fd = openat(directory, path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw WireError.invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size >= 0, info.st_size <= limit else { throw WireError.invalid }
        let bytes = try handle.read(upToCount: Int(info.st_size) + 1) ?? Data()
        guard bytes.count == info.st_size else { throw WireError.invalid }
        return bytes
    }
}

public struct LocalWebPolicy: Codable {
    public let pluginID: String
    public let root: URL
    public let businessRoot: URL
    public let session: UUID
    public let generation: UUID
    public var revision: Int
    public var granted: Set<String>
    public let indexDigest: String
    public var expires: Date
    public var authorizationFile: URL?
    public var authorizationStamp: Data { Data("\(session.uuidString)/\(revision)".utf8) }

    // A live container can be waiting on a save panel when the user revokes access.
    // Invalidate the old revision before queuing the IPC update.
    public var authorizationIsCurrent: Bool {
        guard let authorizationFile else { return true }
        return (try? Data(contentsOf: authorizationFile)) == authorizationStamp
    }

    public init(pluginID: String, root: URL, businessRoot: URL, generation: UUID = UUID(),
                indexDigest: String, granted: Set<String>) {
        self.pluginID = pluginID
        self.root = root
        self.businessRoot = businessRoot
        session = UUID()
        self.generation = generation
        self.granted = granted
        self.indexDigest = indexDigest
        revision = 1
        expires = Date().addingTimeInterval(3600)
    }

    public func values() throws -> [String: String] {
        ["version": "1", "policy": try JSONEncoder().encode(self).base64EncodedString()]
    }

    public init(values: [String: String]) throws {
        guard values["version"] == "1", let value = values["policy"], let bytes = Data(base64Encoded: value) else { throw WireError.invalid }
        self = try JSONDecoder().decode(Self.self, from: bytes)
        guard revision > 0, expires > Date(), root.isFileURL, businessRoot.isFileURL,
              !pluginID.hasPrefix("official."), !pluginID.hasPrefix("dev."),
              pluginID.contains("."), pluginID.range(of: "^[a-z][a-z0-9]*(?:[.-][a-z0-9]+)*$", options: .regularExpression) != nil else {
            throw WireError.invalid
        }
    }

    public func verifiedIndex() throws -> LocalWebIndex {
        let index = try LocalWebIndex(root: root)
        guard index.digest == indexDigest else { throw WireError.invalid }
        return index
    }
}
