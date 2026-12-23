import Foundation
import PluginPackages
import ToolboxCore
import ZIPFoundation

enum AuthorArchive {
    /// Authoring never modifies the source. The final ZIP goes through the host's own importer,
    /// so a successful validation includes decompression, CRC, assets and manifest semantics.
    static func write(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let manifestURL = source.appendingPathComponent("manifest.json")
        let info = try manifestURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? Int.max) <= 65_536 else {
            throw WebValidationError("invalid_manifest", "manifest.json", "请在根目录放置不超过 64 KiB 的清单文件。")
        }
        let manifest = try PluginPackage.decodeManifest(Data(contentsOf: manifestURL))
        var files = [(path: String, url: URL, size: Int, mode: UInt16)]()
        var total = 0
        var traversalError: Error?
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let items = fm.enumerator(at: source, includingPropertiesForKeys: Array(keys), errorHandler: { _, error in
            traversalError = error
            return false
        }) else { throw CocoaError(.fileReadUnknown) }
        for case let url as URL in items {
            let info = try url.resourceValues(forKeys: keys)
            let name = url.lastPathComponent
            // Foundation can expand /var to /private/var during enumeration.
            let relative = url.pathComponents.suffix(items.level).joined(separator: "/")
            guard info.isSymbolicLink != true, PluginPackage.safePath(relative) else {
                throw WebValidationError("invalid_path", relative, "不允许符号链接和非法路径。")
            }
            if info.isDirectory == true { continue }
            if [".DS_Store", ".localized"].contains(name) || name.hasPrefix("._") { continue }
            guard info.isRegularFile == true, let size = info.fileSize, size >= 0,
                  size <= PluginPackage.maxExpandedBytes - total, files.count < PluginPackage.maxEntries else {
                throw WebValidationError("invalid_file", relative, "只允许普通文件。上限为 4096 项、展开后 256 MiB。")
            }
            total += size
            let executable = manifest.runtime == "native" && (relative == manifest.entry || fm.isExecutableFile(atPath: url.path))
            files.append((relative, url, size, executable ? 0o755 : 0o644))
        }
        if let traversalError { throw traversalError }
        let archive = try Archive(url: destination, accessMode: .create)
        // 1980-01-01 UTC, the first representable DOS timestamp.
        let epoch = Date(timeIntervalSince1970: 315_532_800)
        for file in files.sorted(by: { $0.path < $1.path }) {
            let handle = try FileHandle(forReadingFrom: file.url)
            defer { try? handle.close() }
            try archive.addEntry(with: file.path, type: .file, uncompressedSize: Int64(file.size),
                                 modificationDate: epoch, permissions: file.mode, compressionMethod: .deflate) { _, count in
                let bytes = try handle.read(upToCount: count) ?? Data()
                guard bytes.count == count else { throw CocoaError(.fileReadCorruptFile) }
                return bytes
            }
        }
    }
}
