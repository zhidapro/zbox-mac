import Foundation
import Darwin

public enum ExportDirectoryError: Error { case invalidParent, fileSystem(Int32), invalidExtension }

/// Owns a newly-created private export directory; existing files are never replaced.
public final class ExportDirectory {
    public let url: URL
    private var descriptors: [String: Int32]
    private var paths: [String: [String]]
    private let rootKey = ""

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
        guard !id.isEmpty, descriptors[id] == nil, let parent = descriptors[parentID ?? rootKey] else { throw ExportDirectoryError.invalidParent }
        let base = Self.clean(name), descriptor: Int32
        var candidate = base, index = 1
        while mkdirat(parent, candidate, 0o700) != 0 {
            guard errno == EEXIST, index < 10_000 else { throw ExportDirectoryError.fileSystem(errno) }
            index += 1; candidate = "\(base) (\(index))"
        }
        descriptor = openat(parent, candidate, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { let code = errno; _ = unlinkat(parent, candidate, AT_REMOVEDIR); throw ExportDirectoryError.fileSystem(code) }
        descriptors[id] = descriptor
        let components = (paths[parentID ?? rootKey] ?? []) + [candidate]
        paths[id] = components
        return components
    }

    /// Writes through a private temporary inode, then links it into place without overwriting.
    @discardableResult public func write(_ data: Data, title: String, fileExtension: String, folderID: String? = nil) throws -> String {
        guard let dir = descriptors[folderID ?? rootKey] else { throw ExportDirectoryError.invalidParent }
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
        let base = Self.clean(title), ext = "." + fileExtension
        var candidate = base + ext, index = 1
        while linkat(dir, temp, dir, candidate, 0) != 0 {
            guard errno == EEXIST, index < 10_000 else { throw ExportDirectoryError.fileSystem(errno) }
            index += 1; candidate = "\(base) (\(index))" + ext
        }
        return candidate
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
