import Foundation

public enum NewsCache {
    private static func file(_ id: FeedID, in root: URL) -> URL {
        root.appendingPathComponent("boards", isDirectory: true).appendingPathComponent(id.rawValue + ".json")
    }

    public static func hasData(in root: URL) -> Bool {
        FeedID.allCases.contains { FileManager.default.fileExists(atPath: file($0, in: root).path) }
    }

    public static func clear(in root: URL) throws {
        for id in FeedID.allCases {
            do { try FileManager.default.removeItem(at: file(id, in: root)) }
            catch CocoaError.fileNoSuchFile { continue }
        }
    }

    public static func load(_ id: FeedID, in root: URL) -> NewsFeed? {
        guard id != .x else { return nil }
        let url = file(id, in: root)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4_194_304,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(NewsFeed.self, from: data).validated()
    }

    public static func save(_ feed: NewsFeed, for id: FeedID, in root: URL) throws {
        // The public US trend page is for on-screen reading only.
        guard id != .x else { return }
        let url = file(id, in: root)
        let data = try JSONEncoder().encode(feed.validated())
        guard data.count <= 4_194_304 else { throw NewsError.invalidData }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
    }
}
