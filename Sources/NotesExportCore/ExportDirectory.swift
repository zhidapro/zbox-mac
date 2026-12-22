import Foundation
import Darwin

public enum ExportDirectoryError: Error { case invalidParent, fileSystem(Int32), invalidExtension }

/// Owns a newly-created private export directory; existing files are never replaced.
public final class ExportDirectory {
    public let url: URL
    private var descriptors: [String: Int32]
    private var paths: [String: [String]]
    private let rootKey = ""
    private let lock = NSLock()
    private struct Name: Hashable {
        let directory: Int32
        let base: String
        let suffix: String
    }
    private var nextIndex: [Name: Int] = [:]

    public init(parent: URL, date: Date = Date()) throws {
        let parentFD = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parentFD >= 0 else { throw ExportDirectoryError.invalidParent }
        defer { close(parentFD) }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let base = "备忘录导出 " + formatter.string(from: date)
        var name = base; var sequence = 1
        while mkdirat(parentFD, name, 0o700) != 0 {
            guard errno == EEXIST, sequence < 10_000 else { throw ExportDirectoryError.fileSystem(errno) }
            sequence += 1; name = "\(base) (\(sequence))"
        }
        let descriptor = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { let code = errno; _ = unlinkat(parentFD, name, AT_REMOVEDIR); throw ExportDirectoryError.fileSystem(code) }
        url = parent.appendingPathComponent(name, isDirectory: true)
        descriptors = [rootKey: descriptor]
        paths = [rootKey: []]
    }

    /// IDs identify source folders and prevent accidental merging of different same-named folders.
    @discardableResult public func folder(id: String, name: String, parentID: String? = nil) throws -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard !id.isEmpty, descriptors[id] == nil, let parent = descriptors[parentID ?? rootKey] else { throw ExportDirectoryError.invalidParent }
        let candidate = try createUniqueName(in: parent, base: Self.clean(name)) {
            mkdirat(parent, $0, 0o700)
        }
        let descriptor = openat(parent, candidate, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { let code = errno; _ = unlinkat(parent, candidate, AT_REMOVEDIR); throw ExportDirectoryError.fileSystem(code) }
        descriptors[id] = descriptor
        let components = (paths[parentID ?? rootKey] ?? []) + [candidate]
        paths[id] = components
        return components
    }

    /// Writes through a private temporary inode, then links it into place without overwriting.
    @discardableResult public func write(_ data: Data, title: String, fileExtension: String, folderID: String? = nil) throws -> String {
        guard let dir = lock.withLock({ descriptors[folderID ?? rootKey] }) else { throw ExportDirectoryError.invalidParent }
        guard !fileExtension.isEmpty, fileExtension.count <= 12, fileExtension.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII }) else { throw ExportDirectoryError.invalidExtension }
        let temp = ".zbox-\(UUID().uuidString).tmp"
        let fd = openat(dir, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ExportDirectoryError.fileSystem(errno) }
        defer { close(fd); _ = unlinkat(dir, temp, 0) }
        try data.withUnsafeBytes { bytes in
            var written = 0
            while written < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: written), bytes.count - written)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw ExportDirectoryError.fileSystem(errno) }
                written += count
            }
        }
        guard fsync(fd) == 0 else { throw ExportDirectoryError.fileSystem(errno) }
        let base = Self.clean(title)
        return try lock.withLock {
            try createUniqueName(in: dir, base: base, suffix: "." + fileExtension) {
                linkat(dir, temp, dir, $0, 0)
            }
        }
    }

    /// Called under lock. Remember only repeated names, and always let mkdirat/linkat
    /// decide whether the candidate is available, including externally created files.
    private func createUniqueName(in directory: Int32, base: String, suffix: String = "",
                                  create: (String) -> Int32) throws -> String {
        let name = Name(directory: directory, base: base, suffix: suffix)
        var index = nextIndex[name] ?? 1
        while index <= 10_000 {
            let candidate = index == 1 ? base + suffix : "\(base) (\(index))" + suffix
            if create(candidate) == 0 {
                if index > 1 { nextIndex[name] = index + 1 }
                return candidate
            }
            guard errno == EEXIST else { throw ExportDirectoryError.fileSystem(errno) }
            index += 1
        }
        throw ExportDirectoryError.fileSystem(EEXIST)
    }

    public static func clean(_ name: String) -> String {
        let replaced = name.unicodeScalars.map { scalar -> String in
            if scalar == "/" || scalar == ":" || CharacterSet.controlCharacters.contains(scalar) { return "_" }
            return String(scalar)
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        let value = replaced.isEmpty || replaced == "." || replaced == ".." ? "未命名" : replaced
        var result = ""
        for character in value {
            if result.utf8.count + String(character).utf8.count > 180 { break }
            result.append(character)
        }
        return result.isEmpty ? "未命名" : result
    }
    deinit { for fd in descriptors.values { close(fd) } }
}
