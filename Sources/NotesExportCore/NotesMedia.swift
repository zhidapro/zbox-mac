import Foundation
import Darwin

public enum NotesMediaError: Error, Equatable { case inaccessible, missing, ambiguous, invalidName, tooLarge, interrupted, changed }

/// Holds an already-open regular file so later path changes cannot redirect the read.
public final class NotesMediaFile {
    private let fd: Int32
    fileprivate init(_ fd: Int32) { self.fd = fd }
    deinit { close(fd) }
    public func read(maximumBytes: Int = 256 * 1024 * 1024, shouldCancel: () -> Bool = { false }) throws -> Data {
        guard maximumBytes >= 0 else { throw NotesMediaError.tooLarge }
        var before = stat()
        guard fstat(fd, &before) == 0, lseek(fd, 0, SEEK_SET) >= 0 else { throw NotesMediaError.inaccessible }
        guard before.st_size <= maximumBytes else { throw NotesMediaError.tooLarge }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 32_768)
        while true {
            if shouldCancel() { throw NotesMediaError.interrupted }
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw NotesMediaError.inaccessible }
            if count == 0 {
                var after = stat()
                guard fstat(fd, &after) == 0 else { throw NotesMediaError.inaccessible }
                guard before.st_size == after.st_size, before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
                      before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec, before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
                      before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else { throw NotesMediaError.changed }
                return data
            }
            guard count <= maximumBytes - data.count else { throw NotesMediaError.tooLarge }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
}

public enum NotesMedia {
    /// Search only Accounts/*/Media/<media UUID>/{filename, generation/filename}.
    /// All path components are opened without following symbolic links.
    public static func open(container: URL, metadata: AttachmentMetadata) throws -> NotesMediaFile {
        guard UUID(uuidString: metadata.mediaIdentifier) != nil,
              !metadata.fileName.isEmpty, metadata.fileName != ".", metadata.fileName != "..",
              !metadata.fileName.contains("/"), !metadata.fileName.contains("\0") else { throw NotesMediaError.invalidName }
        let root = Darwin.open(container.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw NotesMediaError.inaccessible }; defer { close(root) }
        let accounts = openat(root, "Accounts", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard accounts >= 0 else { throw NotesMediaError.inaccessible }; defer { close(accounts) }
        var matches: [Int32] = []
        defer { for fd in matches { close(fd) } }
        func addFile(_ dir: Int32) {
            let fd = openat(dir, metadata.fileName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return }
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { close(fd); return }
            matches.append(fd)
        }
        for accountName in try entries(accounts) {
            let account = openat(accounts, accountName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if account < 0 { continue }; defer { close(account) }
            let media = openat(account, "Media", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if media < 0 { continue }; defer { close(media) }
            let object = openat(media, metadata.mediaIdentifier, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if object < 0 { continue }; defer { close(object) }
            addFile(object)
            for generation in try entries(object) {
                let child = openat(object, generation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                if child < 0 { continue }
                addFile(child); close(child)
            }
        }
        guard !matches.isEmpty else { throw NotesMediaError.missing }
        guard matches.count == 1 else { throw NotesMediaError.ambiguous }
        let result = matches.removeLast()
        return NotesMediaFile(result)
    }
    private static func entries(_ fd: Int32) throws -> [String] {
        // A fresh descriptor prevents changing the caller's directory cursor.
        let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard copy >= 0 else { throw NotesMediaError.inaccessible }
        guard let dir = fdopendir(copy) else { close(copy); throw NotesMediaError.inaccessible }
        defer { closedir(dir) }
        var names: [String] = []
        errno = 0
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
            }
            if name != "." && name != ".." { names.append(name) }
            if names.count > 10_000 { throw NotesMediaError.tooLarge }
            errno = 0
        }
        guard errno == 0 else { throw NotesMediaError.inaccessible }
        return names
    }
}
