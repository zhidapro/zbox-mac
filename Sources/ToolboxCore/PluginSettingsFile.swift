import Foundation

public struct PluginSettingsFile {
    public static let maximumBytes = 65_536
    private let url: URL
    public let original: Data?
    public let values: [String: String]

    public init(root: URL) throws {
        url = root.appendingPathComponent("settings.json")
        do { original = try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { original = nil }
        guard (original?.count ?? 0) <= Self.maximumBytes else { throw UserModelError("invalid_configuration") }
        values = try original.map { try JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    public func patch(_ changes: [String: String]) throws {
        let updated = values.merging(changes) { _, new in new }
        guard values != updated else { return }
        let data = try JSONEncoder().encode(updated)
        guard data.count <= Self.maximumBytes else { throw UserModelError("invalid_configuration") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
    }
}
