import Foundation
import PluginPackages

/// The host never follows a redirect outside a signed URL. The local mirror is available
/// only to verified ad-hoc builds, and its contents pass exactly the same package checks.
struct MarketDownload {
    private let mirror: URL?
    private let session: URLSession

    init(mirror: URL? = CatalogStore.localMarketURL) {
        self.mirror = mirror
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpMaximumConnectionsPerHost = 3
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 180
        session = URLSession(configuration: config)
    }

    func catalog() async throws -> Data {
        try await data(CatalogStore.catalogURL, local: mirror?.appendingPathComponent("catalog.json"),
                       limit: CatalogStore.maxCatalogBytes)
    }

    func screenshot(_ url: URL) async throws -> Data {
        try await data(url, local: mirror?.deletingLastPathComponent().appendingPathComponent(String(url.path.dropFirst("/apps/".count))),
                       limit: 8 * 1024 * 1024)
    }

    private func data(_ url: URL, local: URL?, limit: Int) async throws -> Data {
        let file: URL
        if let local { file = local }
        else { file = try await fetch(url, limit: limit, progress: nil) }
        defer { if local == nil { try? FileManager.default.removeItem(at: file) } }
        guard let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...limit).contains(bytes) else { throw URLError(.dataLengthExceedsMaximum) }
        return try Data(contentsOf: file)
    }

    func package(_ release: OfficialRelease, to destination: URL, progress: @escaping (Double) -> Void) async throws {
        let fm = FileManager.default
        if let mirror {
            let source = mirror.appendingPathComponent("packages/\(release.id)/\(release.version).zbox")
            guard try source.resourceValues(forKeys: [.fileSizeKey]).fileSize == release.bytes else {
                throw PluginPackageError("轻应用包大小与目录不一致。 / Incorrect package size.")
            }
            try fm.copyItem(at: source, to: destination)
        } else {
            let temp = try await fetch(release.downloadURL, limit: release.bytes, progress: progress)
            defer { try? fm.removeItem(at: temp) }
            try fm.moveItem(at: temp, to: destination)
        }
    }

    private func fetch(_ url: URL, limit: Int, progress: ((Double) -> Void)?) async throws -> URL {
        let delegate = Transfer(limit: limit, progress: progress)
        let (file, response) = try await session.download(from: url, delegate: delegate)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url else {
            try? FileManager.default.removeItem(at: file)
            throw URLError(.badServerResponse)
        }
        return file
    }

    private final class Transfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let limit: Int
        let progress: ((Double) -> Void)?

        init(limit: Int, progress: ((Double) -> Void)?) {
            self.limit = limit
            self.progress = progress
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            guard totalBytesWritten <= limit, totalBytesExpectedToWrite <= limit else { downloadTask.cancel(); return }
            progress?(Double(totalBytesWritten) / Double(limit))
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }
}
