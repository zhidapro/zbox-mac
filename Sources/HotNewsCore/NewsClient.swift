import Foundation

private final class NewsRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let target = request.url, NewsLinks.safe(target.absoluteString) != nil,
              task.originalRequest?.url?.host == target.host else { completionHandler(nil); return }
        completionHandler(request)
    }
}

public struct NewsClient: Sendable {
    private let session: URLSession
    private let conditional: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 16
        config.httpAdditionalHeaders = ["User-Agent": "ZBox/1.1 (macOS; Hot News Reader)"]
        session = URLSession(configuration: config)
        // AIHOT asks clients to honor max-age and validate stale results with ETag.
        config.urlCache = URLCache(memoryCapacity: 1024 * 1024, diskCapacity: 0, diskPath: nil)
        conditional = URLSession(configuration: config)
    }

    func get(_ url: String, headers: [String: String] = [:], timeout: TimeInterval = 10) async throws -> Data {
        try Task.checkCancellation()
        guard let location = NewsLinks.safe(url) else { throw NewsError.invalidData }
        var request = URLRequest(url: location, timeoutInterval: timeout)
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        let (stream, response) = try await (location.host == "aihot.news" ? conditional : session).bytes(for: request, delegate: NewsRedirects())
        let limit = 4 * 1024 * 1024
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit else {
            stream.task.cancel()
            throw NewsError.unavailable
        }
        var data = Data()
        for try await byte in stream {
            guard data.count < limit else { stream.task.cancel(); throw NewsError.invalidData }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }

    public func load(_ id: FeedID) async throws -> NewsFeed {
        let board: NewsFeed
        switch id {
        case .weibo, .baidu, .douyin, .red, .zhihu, .kuaishou: board = try await ChinaFeeds.load(id, client: self)
        case .x, .ai, .sina, .hn, .github: board = try await WorldFeeds.load(id, client: self)
        }
        try Task.checkCancellation()
        return try board.validated()
    }
}
