import Foundation

/// User-created output; app settings, caches and temporary files stay in app data.
public enum OutputDirectory: String, CaseIterable {
    case image, video, audio, file

    public func resolve(_ customPath: String? = nil) -> URL {
        if let customPath, customPath.hasPrefix("/") {
            return URL(fileURLWithPath: customPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("zBox", isDirectory: true)
            .appendingPathComponent(rawValue, isDirectory: true)
    }

    public func prepare(_ customPath: String? = nil) throws -> URL {
        let directory = resolve(customPath)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
