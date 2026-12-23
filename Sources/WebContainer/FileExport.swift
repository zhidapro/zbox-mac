import Foundation
import Darwin
import ToolboxCore

/// Writes complete files into a user-selected directory without replacing existing entries.
enum FileExport {
    static func defaultDirectory(for id: String) -> OutputDirectory {
        id == "official.image-workbench" ? .image : .file
    }

    enum ExportError: Error { case invalidName, tooManyCollisions }
    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 200 &&
        !name.contains("/") && !name.contains("\\") && !name.contains(":") &&
        !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
    static func validLocalExport(_ name: String) -> Bool {
        let suffix = (name as NSString).pathExtension.lowercased()
        return validName(name) && !name.hasPrefix(".") &&
            !name.unicodeScalars.contains { $0.properties.isBidiControl } &&
            ["txt", "md", "csv", "json", "tsv", "log", "png", "jpg", "jpeg", "webp"].contains(suffix)
    }
    static func write(_ data: Data, name: String, directory: URL, journal: ExportJournal? = nil) throws -> String {
        guard validName(name) else { throw ExportError.invalidName }
        let temp = directory.appendingPathComponent(".zbox-export-" + UUID().uuidString)
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var closed = false
        defer {
            if !closed { _ = close(fd) }
            if unlink(temp.path) == 0 || errno == ENOENT { journal?.forget(temp) }
        }
        try journal?.record(temp)
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                offset += count
            }
        }
        let closeResult = close(fd); closed = true
        guard closeResult == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let ext = (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        for n in 0..<10000 {
            let suffix = n == 0 ? "" : "-\(n)"
            let candidate = stem + suffix + (ext.isEmpty ? "" : "." + ext)
            do {
                try FileManager.default.linkItem(at: temp, to: directory.appendingPathComponent(candidate))
                return candidate
            } catch {
                if FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path) || (try? FileManager.default.destinationOfSymbolicLink(atPath: directory.appendingPathComponent(candidate).path)) != nil { continue }
                throw error
            }
        }
        throw ExportError.tooManyCollisions
    }
}

