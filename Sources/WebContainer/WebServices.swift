import Foundation
import ToolboxCore

struct WebServiceError: Error { let code: String }

/// File keys stay within the current light app's declared business directories.
struct WebStorage {
    static let limit = 128 * 1024
    let root: URL
    let configuration: WebConfiguration
    private let local: Bool
    init(root: URL, configuration: WebConfiguration, local: Bool = false) {
        self.root = root
        self.configuration = configuration
        self.local = local
    }

    private func validDirectory(_ name: String) -> Bool {
        !local || !["window-state", "settings.json"].contains(name.lowercased())
    }
    private func resolve(_ key: String) throws -> URL {
        guard configuration.allowsKey(key), let directory = key.split(separator: "/").first,
              validDirectory(String(directory)) else { throw WebServiceError(code: "permission_denied") }
        let fm = FileManager.default
        guard (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { throw WebServiceError(code: "permission_denied") }
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        var url = base
        for part in key.split(separator: "/") {
            url.appendPathComponent(String(part))
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { throw WebServiceError(code: "permission_denied") }
        }
        guard url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(base.path + "/") else { throw WebServiceError(code: "permission_denied") }
        if fm.fileExists(atPath: url.path), (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile != true { throw WebServiceError(code: "invalid_key") }
        if local, fm.fileExists(atPath: url.path), (try fm.attributesOfItem(atPath: url.path)[.referenceCount] as? NSNumber)?.intValue != 1 {
            throw WebServiceError(code: "permission_denied")
        }
        return url
    }
    func read(_ key: String) throws -> String? {
        let url = try resolve(key)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= Self.limit else { throw WebServiceError(code: "too_large") }
        let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
        let data = try file.read(upToCount: Self.limit + 1) ?? Data()
        guard data.count <= Self.limit, let text = String(data: data, encoding: .utf8) else { throw WebServiceError(code: "invalid_text") }
        return text
    }
    func write(_ key: String, text: String, authorized: () -> Bool = { true }) throws {
        let data = Data(text.utf8)
        guard data.count <= Self.limit else { throw WebServiceError(code: "too_large") }
        let url = try resolve(key), fm = FileManager.default
        var total = 0, count = 0
        if local {
            // Include the new file and any intermediate directories in the projected
            // item count. The declared top-level directories aren't billed.
            var path = root.resolvingSymlinksInPath().standardizedFileURL
            for (i, part) in key.split(separator: "/").enumerated() {
                path.appendPathComponent(String(part))
                if i > 0 && !fm.fileExists(atPath: path.path) { count += 1 }
            }
        }
        for name in configuration.storageDirectories ?? [] {
            guard validDirectory(name) else { continue }
            let folder = root.appendingPathComponent(name)
            guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { throw WebServiceError(code: "permission_denied") }
            if local && !fm.fileExists(atPath: folder.path) { continue }
            var failed = false
            let handler: ((URL, Error) -> Bool)? = local ? { _, _ in failed = true; return false } : nil
            if let files = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey], errorHandler: handler) {
                for case let file as URL in files {
                    count += 1; if count > 4096 { throw WebServiceError(code: "quota_exceeded") }
                    let info = try file.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
                    guard info.isSymbolicLink != true else { throw WebServiceError(code: "permission_denied") }
                    if info.isRegularFile == true {
                        let current = local ? file.resolvingSymlinksInPath() : file
                        if current.standardizedFileURL != url.standardizedFileURL { total += info.fileSize ?? 0 }
                    }
                    if total + data.count > 32 * 1024 * 1024 { throw WebServiceError(code: "quota_exceeded") }
                }
            } else { failed = true }
            if local && failed { throw WebServiceError(code: "io_error") }
        }
        // Scanning the declared directories may take longer than a host revocation.
        guard authorized() else { throw WebServiceError(code: "permission_revoked") }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        _ = try resolve(key)
        guard authorized() else { throw WebServiceError(code: "permission_revoked") }
        try data.write(to: url, options: .atomic)
    }
}

/// One bounded request: legacy GETs or an exact declared endpoint with native credentials.
final class WebNetworkRequest: NSObject, URLSessionDataDelegate {
    private let configuration: WebConfiguration
    private let protocols: [AnyClass]?
    private let cookieStore: HTTPCookieStorage?
    private var usesCookies = false
    private var session: URLSession?
    private var completion: ((Result<[String: Any], Error>) -> Void)?
    private var bytes = Data()
    private var status = 0
    private var redirects = 0
    private var limit = WebStorage.limit
    private var permitsRedirects = true
    init(configuration: WebConfiguration, protocols: [AnyClass]? = nil, cookieStore: HTTPCookieStorage? = nil) { self.configuration = configuration; self.protocols = protocols; self.cookieStore = cookieStore }
    func start(_ url: URL, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        self.completion = completion
        guard configuration.allows(url) else { finish(.failure(WebServiceError(code: "permission_denied"))); return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        launch(request)
    }
    func start(endpoint: WebRequestEndpoint, plugin: String, query: [String: String], body: String?, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        self.completion = completion; permitsRedirects = false; limit = endpoint.responseLimit ?? WebStorage.limit
        usesCookies = endpoint.sessionCookies == true
        do {
            var request = try endpoint.request(query: query, body: body)
            if let name = endpoint.credential {
                guard let secret = try PluginCredentials.read(plugin, name) else { throw WebServiceError(code: "credential_missing") }
                request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
            }
            launch(request)
        } catch { finish(.failure((error as? WebServiceError) ?? WebServiceError(code: "credential_or_request_invalid"))) }
    }
    private func launch(_ request: URLRequest) {
        let config = URLSessionConfiguration.ephemeral
        if let protocols { config.protocolClasses = protocols }
        config.timeoutIntervalForRequest = 20; config.timeoutIntervalForResource = 20
        config.httpShouldSetCookies = usesCookies; config.httpCookieStorage = usesCookies ? cookieStore : nil
        config.urlCredentialStorage = nil; config.urlCache = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: .main); self.session = session
        session.dataTask(with: request).resume()
    }
    func cancel() { finish(.failure(WebServiceError(code: "cancelled"))) }
    private func finish(_ result: Result<[String: Any], Error>) {
        let callback = completion; completion = nil
        session?.invalidateAndCancel(); session = nil; callback?(result)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        guard permitsRedirects, redirects <= 3, let url = request.url, configuration.allows(url) else {
            completionHandler(nil); finish(.failure(WebServiceError(code: "redirect_denied"))); return
        }
        var clean = URLRequest(url: url); clean.setValue("application/json", forHTTPHeaderField: "Accept")
        completionHandler(clean)
    }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let response = response as? HTTPURLResponse, response.expectedContentLength <= limit else {
            completionHandler(.cancel); finish(.failure(WebServiceError(code: "too_large"))); return
        }
        status = response.statusCode; completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard bytes.count + data.count <= limit else { finish(.failure(WebServiceError(code: "too_large"))); return }
        bytes.append(data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard completion != nil else { return }
        if let error { finish(.failure(error)); return }
        guard let text = String(data: bytes, encoding: .utf8) else { finish(.failure(WebServiceError(code: "invalid_text"))); return }
        finish(.success(["status": status, "text": text]))
    }
}
