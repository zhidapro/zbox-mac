import Foundation
import Darwin

/// Records only our temporary output names, so an interrupted write can be cleaned up later.
final class ExportJournal {
    private let url: URL
    init(root: URL) { url = root.appendingPathComponent("export-journal.json") }
    private func entries() throws -> [String] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        guard data.count <= 64 * 1024 else { throw FileExport.ExportError.invalidName }
        let paths = try JSONDecoder().decode([String].self, from: data)
        guard paths.count <= 256, paths.allSatisfy(Self.validTemporaryPath) else { throw FileExport.ExportError.invalidName }
        return paths
    }
    private static func validTemporaryPath(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path.utf8.count <= 4096 else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.dropFirst().allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              let name = components.last, name.hasPrefix(".zbox-export-") else { return false }
        return UUID(uuidString: String(name.dropFirst(".zbox-export-".count))) != nil
    }
    private func save(_ paths: [String]) throws {
        if paths.isEmpty { if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }; return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(paths).write(to: url, options: .atomic)
    }
    func record(_ temp: URL) throws {
        guard Self.validTemporaryPath(temp.path) else { throw FileExport.ExportError.invalidName }
        var paths = try entries(); guard paths.count < 256 else { throw FileExport.ExportError.tooManyCollisions }
        paths.append(temp.path); try save(paths)
    }
    func forget(_ temp: URL) { if let paths = try? entries() { try? save(paths.filter { $0 != temp.path }) } }
    func cleanup() {
        guard let paths = try? entries() else { return }
        var remaining = [String]()
        for path in paths {
            var info = stat()
            if lstat(path, &info) != 0 { if errno != ENOENT { remaining.append(path) }; continue }
            let type = info.st_mode & S_IFMT
            guard type == S_IFREG || type == S_IFLNK else { remaining.append(path); continue }
            if unlink(path) != 0 && errno != ENOENT { remaining.append(path) }
        }
        try? save(remaining)
    }
}
