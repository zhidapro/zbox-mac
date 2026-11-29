import CFNetwork
import Foundation
import Network
import Security
import Darwin

public struct UserModelReply {
    public let status: Int
    public let text: String
    public var value: [String: Any] { ["status": status, "text": text] }
    public func translation() throws -> String {
        let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        if status != 200 || json?["error"] != nil {
            let code = [400: "request_invalid", 401: "unauthorized", 403: "request_forbidden", 404: "model_unavailable", 429: "rate_limited"][status] ?? "service_unavailable"
            throw UserModelError(code)
        }
        guard let choice = (json?["choices"] as? [[String: Any]])?.first else { throw UserModelError("invalid_response") }
        if choice["finish_reason"] as? String == "length" { throw UserModelError("output_too_large") }
        guard let message = choice["message"] as? [String: Any], let text = message["content"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw UserModelError("empty_response") }
        return text
    }
}

/// Connects to a validated address or uses the system's local HTTPS proxy for supported DNS aliases.
/// TLS verifies the original hostname. No redirect, cookie, proxy credential or ambient browser session.
public final class UserModelRequest {
    private let queue = DispatchQueue(label: "com.zbox.user-model-request")
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    private var completion: ((Result<UserModelReply, Error>) -> Void)?
    private var received = Data()
    public init() {}
    public func start(model: UserModelEndpoint, body: String, secret: String?, completion: @escaping (Result<UserModelReply, Error>) -> Void) {
        queue.async { [self] in
            self.completion = completion
            do {
                try model.validateBody(body); let url = try model.target()
                if model.authentication == "apiKey" {
                    guard let secret, !secret.isEmpty, secret.utf8.count <= 4096,
                          !secret.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) else { throw UserModelError("credential_missing") }
                }
                let timer = DispatchSource.makeTimerSource(queue: self.queue); self.timer = timer
                timer.schedule(deadline: .now() + .seconds(model.timeout)); timer.setEventHandler { [weak self] in self?.finish(.failure(UserModelError("timeout"))) }; timer.resume()
                DispatchQueue.global(qos: .userInitiated).async {
                    let resolved = Result { try Self.resolve(url) }
                    self.queue.async {
                        guard self.completion != nil else { return }
                        do { try self.connect(url, route: resolved.get(), body: body, secret: model.authentication == "apiKey" ? secret : nil) }
                        catch { self.finish(.failure(error)) }
                    }
                }
            } catch { self.finish(.failure(error)) }
        }
    }
    public func cancel() { queue.async { self.finish(.failure(UserModelError("cancelled"))) } }
    private func finish(_ result: Result<UserModelReply, Error>) {
        guard let callback = completion else { return }; completion = nil
        timer?.cancel(); timer = nil; connection?.cancel(); connection = nil; received.removeAll()
        DispatchQueue.main.async { callback(result) }
    }
    static func permittedAddress(_ text: String, local: Bool) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 {
            let n = UInt32(bigEndian: v4.s_addr), a = n >> 24, b = (n >> 16) & 255
            if local { return a == 127 }
            return !(a == 0 || a == 10 || a == 127 || a >= 224 || (a == 100 && (64...127).contains(b)) ||
                     (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) || (a == 192 && [0, 168].contains(b)) ||
                     (a == 198 && [18, 19, 51].contains(b)) || (a == 203 && b == 0))
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, text, &v6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        if local { return bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1 }
        // Only global unicast; excludes mapped IPv4, loopback, multicast, ULA, link-local,
        // documentation, transition and protocol-assignment ranges.
        return bytes[0] & 0xe0 == 0x20 && !(bytes[0] == 0x20 && bytes[1] == 1 && (bytes[2] < 2 || (bytes[2] == 0x0d && bytes[3] == 0xb8))) && !(bytes[0] == 0x20 && bytes[1] == 2)
    }
    static func resolve(_ url: URL) throws -> (host: String, proxy: NWEndpoint?) {
        let original = url.host!
        let host = original.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), local = UserModelEndpoint.isLocalHost(original)
        var hints = addrinfo(); hints.ai_family = AF_UNSPEC; hints.ai_socktype = SOCK_STREAM; hints.ai_protocol = IPPROTO_TCP
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { throw UserModelError(local ? "local_unavailable" : "network_error") }
        defer { freeaddrinfo(first) }
        var addresses: [(Int32, String)] = [], cursor: UnsafeMutablePointer<addrinfo>? = first
        while let item = cursor {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(item.pointee.ai_addr, item.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { throw UserModelError("network_error") }
            addresses.append((item.pointee.ai_family, String(cString: buffer))); cursor = item.pointee.ai_next
        }
        return try route(for: url, addresses: addresses) { localHTTPSProxy(for: url) }
    }
    static func route(for url: URL, addresses: [(Int32, String)], proxy: () -> NWEndpoint?) throws -> (host: String, proxy: NWEndpoint?) {
        let host = url.host!, local = UserModelEndpoint.isLocalHost(host)
        let denied = addresses.filter { !permittedAddress($0.1, local: local) }
        if !denied.isEmpty {
            // Some proxies return synthetic DNS addresses in 198.18.0.0/15.
            // Only let the configured loopback proxy resolve known public HTTPS origins.
            guard !local, url.scheme == "https", (url.port ?? 443) == 443,
                  UserModelPreset.all.contains(where: { URL(string: $0.url)?.host?.lowercased() == host.lowercased() }),
                  denied.allSatisfy({ address in
                      guard let bytes = IPv4Address(address.1)?.rawValue else { return false }
                      return bytes.starts(with: [198, 18]) || bytes.starts(with: [198, 19])
                  }), let endpoint = proxy() else { throw UserModelError("address_denied") }
            return (host, endpoint)
        }
        guard let address = (addresses.first { $0.0 == AF_INET } ?? addresses.first)?.1 else { throw UserModelError("network_error") }
        return (address, nil)
    }
    private static func localHTTPSProxy(for url: URL) -> NWEndpoint? {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
              let proxies = CFNetworkCopyProxiesForURL(url as CFURL, settings).takeRetainedValue() as? [[String: Any]],
              let proxy = proxies.first, proxy[kCFProxyTypeKey as String] as? String == kCFProxyTypeHTTPS as String,
              let proxyHost = proxy[kCFProxyHostNameKey as String] as? String,
              let rawPort = proxy[kCFProxyPortNumberKey as String] as? UInt16, let port = NWEndpoint.Port(rawValue: rawPort), rawPort != 0 else { return nil }
        let host = proxyHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard permittedAddress(host, local: true) else { return nil }
        return .hostPort(host: NWEndpoint.Host(host), port: port)
    }
    private func connect(_ url: URL, route: (host: String, proxy: NWEndpoint?), body: String, secret: String?) throws {
        let host = url.host!.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let tls = url.scheme == "https" ? NWProtocolTLS.Options() : nil
        if let tls {
            sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, host)
            sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
                let value = sec_trust_copy_ref(trust).takeRetainedValue()
                SecTrustSetPolicies(value, SecPolicyCreateSSL(true, host as CFString))
                complete(SecTrustEvaluateWithError(value, nil))
            }, queue)
        }
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        if let proxy = route.proxy {
            let context = NWParameters.PrivacyContext(description: "zbox model proxy")
            context.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: proxy, tlsOptions: nil)]
            parameters.setPrivacyContext(context)
        }
        let connection = NWConnection(host: NWEndpoint.Host(route.host), port: NWEndpoint.Port(rawValue: UInt16(url.port ?? (tls == nil ? 80 : 443)))!, using: parameters)
        self.connection = connection
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let authority = (host.contains(":") ? "[\(host)]" : host) + (url.port.map { ":\($0)" } ?? "")
        let headers = "POST \(components.percentEncodedPath) HTTP/1.1\r\nHost: \(authority)\r\nContent-Type: application/json\r\nAccept: application/json\r\nAccept-Encoding: identity\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n" + (secret.map { "Authorization: Bearer \($0)\r\n" } ?? "") + "\r\n"
        let packet = Data((headers + body).utf8)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, self.completion != nil else { return }
            switch state {
            case .ready:
                connection?.send(content: packet, completion: .contentProcessed { error in
                    if error != nil { self.finish(.failure(UserModelError("network_error"))) } else { self.receive() }
                })
            case .waiting(let error), .failed(let error):
                let code: String
                if case .tls = error { code = "tls_error" } else { code = UserModelEndpoint.isLocalHost(host) ? "local_unavailable" : "network_error" }
                self.finish(.failure(UserModelError(code)))
            default: break
            }
        }
        connection.start(queue: queue)
    }
    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, complete, error in
            guard let self, self.completion != nil else { return }
            if let data { self.received.append(data) }
            do {
                if let reply = try ModelHTTPResponse.parse(self.received, complete: complete) { self.finish(.success(reply)); return }
                if error != nil { throw UserModelError("network_error") }
                self.receive()
            } catch { self.finish(.failure(error)) }
        }
    }
}

/// Bounded HTTP/1.1 framing for the pinned connection. Decode only JSON and discard upstream
/// headers and error prose before replying to the page.
enum ModelHTTPResponse {
    static let limit = 131072
    static func parse(_ data: Data, complete: Bool) throws -> UserModelReply? {
        guard data.count <= limit * 2 else { throw UserModelError("output_too_large") }
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 16384 || complete { throw UserModelError("invalid_response") }; return nil
        }
        guard split.lowerBound <= 16384, let header = String(data: data[..<split.lowerBound], encoding: .utf8) else { throw UserModelError("invalid_response") }
        let lines = header.components(separatedBy: "\r\n"), statusParts = lines[0].split(separator: " ")
        guard statusParts.count >= 2, ["HTTP/1.0", "HTTP/1.1"].contains(String(statusParts[0])), let status = Int(statusParts[1]), (200...599).contains(status) else { throw UserModelError("invalid_response") }
        if (300...399).contains(status) { throw UserModelError("redirect_denied") }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw UserModelError("invalid_response") }
            let name = line[..<colon].lowercased(), value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces).lowercased()
            if headers[name] != nil && ["content-length", "transfer-encoding", "content-encoding"].contains(name) { throw UserModelError("invalid_response") }
            headers[name] = value
        }
        if let encoding = headers["content-encoding"], encoding != "identity" { throw UserModelError("invalid_response") }
        let raw = Data(data[split.upperBound...]); let body: Data
        if let transfer = headers["transfer-encoding"] {
            guard transfer == "chunked", headers["content-length"] == nil else { throw UserModelError("invalid_response") }
            guard let decoded = try chunks(raw) else { if complete { throw UserModelError("invalid_response") }; return nil }; body = decoded
        } else if let length = headers["content-length"] {
            guard let n = Int(length), n >= 0, n <= limit else { throw UserModelError("output_too_large") }
            guard raw.count >= n else { if complete { throw UserModelError("invalid_response") }; return nil }; body = Data(raw.prefix(n))
        } else { guard complete else { return nil }; body = raw }
        guard body.count <= limit else { throw UserModelError("output_too_large") }
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let safe: [String: Any]
        if status != 200 || json?["error"] != nil {
            let error = json?["error"] as? [String: Any] ?? json ?? [:]
            let raw = error["code"].map { String(describing: $0) } ?? ""
            let code = raw.range(of: "^[a-zA-Z0-9_.-]{1,64}$", options: .regularExpression) == nil ? "" : raw
            safe = ["error": ["code": code]]
        } else {
            guard let choice = (json?["choices"] as? [[String: Any]])?.first,
                  let message = choice["message"] as? [String: Any], let content = message["content"] as? String else { throw UserModelError("invalid_response") }
            guard content.utf8.count <= 12288 else { throw UserModelError("output_too_large") }
            safe = ["choices": [["message": ["content": content], "finish_reason": choice["finish_reason"] as? String == "length" ? "length" : "stop"]]]
        }
        return UserModelReply(status: status, text: String(data: try JSONSerialization.data(withJSONObject: safe), encoding: .utf8)!)
    }
    private static func chunks(_ data: Data) throws -> Data? {
        var offset = 0, output = Data(), count = 0
        while offset < data.count {
            guard let line = data.range(of: Data("\r\n".utf8), in: offset..<data.count) else { return nil }
            guard line.lowerBound - offset <= 128, let size = String(data: data[offset..<line.lowerBound], encoding: .ascii)?.split(separator: ";").first,
                  let n = Int(size, radix: 16), n >= 0, n <= limit - output.count else { throw UserModelError("output_too_large") }
            offset = line.upperBound; count += 1
            guard count <= 8192 else { throw UserModelError("output_too_large") }
            if n == 0 {
                guard data.count >= offset + 2 else { return nil }
                if data[offset..<offset+2] == Data("\r\n".utf8) || data.range(of: Data("\r\n\r\n".utf8), in: offset..<data.count) != nil { return output }
                return nil
            }
            guard data.count >= offset + n + 2 else { return nil }
            guard data[offset+n..<offset+n+2] == Data("\r\n".utf8) else { throw UserModelError("invalid_response") }
            output.append(data[offset..<offset+n]); offset += n + 2
        }
        return nil
    }
}
