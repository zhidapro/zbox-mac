import Foundation

public struct ProbeResult: Codable, Sendable {
    public let ip, location, isp, asn: String?
    public let local: LocalAddress?
    public let ms: Int?
    public let error: String?

    public init(ip: String? = nil, location: String? = nil, isp: String? = nil, asn: String? = nil,
                ms: Int? = nil, error: String? = nil, local: LocalAddress? = nil) {
        self.local = local
        self.ip = local?.ip ?? ip
        self.location = location
        self.isp = isp
        self.asn = asn
        self.ms = ms
        self.error = error
    }
}

public enum ProbeTarget: Sendable, Equatable {
    case ipv4, local, ip138, ipcn, cloudflare, ipinfo
    case connectivity(String)
    case website(String)
}

/// One engine per batch. DNS, proxy selection and server trust stay with macOS.
public final class ProbeEngine: Sendable {
    private let http: ProbeHTTP
    private let locations = LocationCache()
    private let timeout: Int
    private let locale: Locale
    private let readLocalAddress: @Sendable () -> LocalAddress?

    public convenience init(timeout: Int, english: Bool) {
        self.init(timeout: timeout, english: english, configuration: .ephemeral)
    }

    init(timeout: Int, english: Bool, configuration: URLSessionConfiguration,
         readLocalAddress: @escaping @Sendable () -> LocalAddress? = { LocalNetwork.current() }) {
        self.readLocalAddress = readLocalAddress
        self.timeout = min(max(timeout, 1), 15)
        locale = Locale(identifier: english ? "en" : "zh-Hans")
        http = ProbeHTTP(configuration: configuration, timeout: self.timeout)
    }

    public func probe(_ target: ProbeTarget) async throws -> ProbeResult {
        try Task.checkCancellation()
        // The active interface is local data. Never send it to an IP or geolocation service.
        if target == .local {
            let address = readLocalAddress()
            try Task.checkCancellation()
            guard let address else { return ProbeResult(error: "noLocalIP") }
            return ProbeResult(local: address)
        }
        guard let endpoint = ProbeEndpoint(target) else { return ProbeResult(error: "invalid") }
        let started = ContinuousClock.now
        do {
            var reply = try await http.request(endpoint, timeout: Double(timeout))
            // Different edges sometimes omit the dedicated client IP field on GET or HEAD.
            // Retry once on the exact same host, retaining the first reply if the retry fails.
            if case .header = endpoint.format, endpoint.address(in: reply) == nil {
                let remaining = ContinuousClock.now.duration(to: started + .seconds(timeout)).components
                let seconds = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
                if seconds > 0.1, let alternative = try? await http.request(endpoint, timeout: seconds, head: true) {
                    reply = alternative
                }
            }
            try Task.checkCancellation()
            let elapsed = started.duration(to: .now).components
            let ms = max(1, Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000))
            if case .connectivity = target {
                // 3xx and access-controlled pages still answered HTTPS on this exact host.
                return ProbeResult(ms: ms)
            }
            guard let ip = endpoint.address(in: reply) else {
                if case .website = target { return ProbeResult(ms: ms, error: "noIP") }
                return ProbeResult(ms: ms, error: "invalid")
            }
            let details: GeoDetails?
            if endpoint.format == .geo {
                details = GeoDetails.parse(reply.data, ip: ip, locale: locale)
            } else {
                details = await locations.lookup(ip, http: http, locale: locale, deadline: started + .seconds(timeout))
            }
            try Task.checkCancellation()
            let country = endpoint.country(in: reply, locale: locale)
            return ProbeResult(ip: ip, location: details?.location ?? country, isp: details?.isp, asn: details?.asn, ms: ms)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            try Task.checkCancellation()
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: return ProbeResult(error: "timeout")
            case .notConnectedToInternet, .dataNotAllowed: return ProbeResult(error: "offline")
            case .badURL: return ProbeResult(error: "invalid")
            default: return ProbeResult(error: "failed")
            }
        }
    }
}

private final class ProbeHTTP: Sendable {
    private let session: URLSession

    init(configuration: URLSessionConfiguration, timeout: Int) {
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = Double(timeout)
        configuration.timeoutIntervalForRequest = Double(timeout)
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func request(_ endpoint: ProbeEndpoint, timeout: TimeInterval, head: Bool = false) async throws -> ProbeReply {
        try Task.checkCancellation()
        guard let url = endpoint.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        // Some sites send the client IP only on GET. Stop after headers for those sites.
        request.httpMethod = head || endpoint.format == .reachability ? "HEAD" : "GET"
        request.setValue("ZBox/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("no-store, no-cache", forHTTPHeaderField: "Cache-Control")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.url?.host == endpoint.host,
              (200..<500).contains(http.statusCode), http.statusCode != 407 else { throw URLError(.badServerResponse) }
        var data = Data()
        if !endpoint.headersOnly && http.statusCode == 200 {
            // Non-Cloudflare sites may return a full page for a diagnostic URL.
            let limit = 16_384
            if endpoint.readsPrefix || http.expectedContentLength <= limit {
                for try await byte in bytes {
                    if data.count >= limit { data.removeAll(); break }
                    data.append(byte)
                    if endpoint.readsPrefix && data.count == limit { break }
                }
            }
        }
        try Task.checkCancellation()
        return ProbeReply(http: http, data: data)
    }

    // A different URL could route through a different proxy. Never attribute its reply to this host.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

private actor LocationCache {
    // Share in-flight lookups too. Cancellation of a batch cancels its optional enrichment.
    private var tasks: [String: Task<GeoDetails?, Never>] = [:]
    private var nextLookup = ContinuousClock.now

    func lookup(_ ip: String, http: ProbeHTTP, locale: Locale, deadline: ContinuousClock.Instant) async -> GeoDetails? {
        guard !Task.isCancelled else { return nil }
        let task: Task<GeoDetails?, Never>
        if let existing = tasks[ip] {
            task = existing
        } else {
            let start = max(nextLookup, .now)
            guard start < deadline else { return nil }
            nextLookup = start + .milliseconds(250)
            task = Task {
                do {
                    try await Task.sleep(until: start, clock: .continuous)
                    let remaining = ContinuousClock.now.duration(to: deadline).components
                    let seconds = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
                    guard seconds > 0.1 else { return nil }
                    let result = try await http.request(ProbeEndpoint(geoIP: ip), timeout: seconds)
                    return GeoDetails.parse(result.data, ip: ip, locale: locale)
                } catch { return nil } // Preserve the measured exit even when lookup is unavailable.
            }
            tasks[ip] = task
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}
