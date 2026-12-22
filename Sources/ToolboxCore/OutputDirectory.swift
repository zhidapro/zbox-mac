import Foundation
import Darwin

/// User-created output; app settings, caches and temporary files stay in app data.
public enum OutputDirectory: String, CaseIterable {
    case image, video, audio, file

    private static let home: URL = {
        let env = ProcessInfo.processInfo.environment
        if env["TOOLBOX_TESTING"] == "1", let path = env["TOOLBOX_DATA_ROOT"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }()

    /// Only existing managed stores may need the old spelling on case-sensitive volumes.
    public static func root(in home: URL? = nil, preserving stores: [String] = []) -> URL {
        let home = home ?? self.home
        let root = home.appendingPathComponent("ZBox", isDirectory: true)
        func containsStore(_ parent: URL) -> Bool {
            stores.contains { FileManager.default.fileExists(atPath: parent.appendingPathComponent($0).path) }
        }
        if stores.isEmpty || containsStore(root) { return root }
        let legacy = home.appendingPathComponent("zBox", isDirectory: true)
        return containsStore(legacy) ? legacy : root
    }

    /// Correct Finder's spelling only when both paths already refer to the same directory.
    /// Never move a distinct user folder, replace a symlink, or merge two trees.
    public static func normalizeRootName(in home: URL) {
        let current = root(in: home)
        guard let info = try? current.resourceValues(forKeys: [.nameKey, .isDirectoryKey, .isSymbolicLinkKey]),
              info.name == "zBox", info.isDirectory == true, info.isSymbolicLink == false else { return }
        let knownFolders = allCases.map(\.rawValue) + ["backgrounds/official.screenshot", "ZBox-official.wechat-editor"]
        guard knownFolders.contains(where: { FileManager.default.fileExists(atPath: current.appendingPathComponent($0).path) }) else { return }
        let legacy = home.appendingPathComponent("zBox", isDirectory: true)
        _ = renamex_np(legacy.path, current.path, UInt32(RENAME_EXCL))
    }

    public func resolve(_ customPath: String? = nil) -> URL {
        let directory = Self.root().appendingPathComponent(rawValue, isDirectory: true)
        guard let customPath, customPath.hasPrefix("/") else { return directory }
        // A save panel can remember the old default even after a case-only rename.
        if customPath == Self.home.appendingPathComponent("zBox/" + rawValue).path,
           (try? Self.home.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames == false {
            return directory
        }
        return URL(fileURLWithPath: customPath, isDirectory: true)
    }

    public func prepare(_ customPath: String? = nil) throws -> URL {
        let directory = resolve(customPath)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
