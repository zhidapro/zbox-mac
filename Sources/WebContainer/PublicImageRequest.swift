import Foundation
import Network
import Security
import ImageIO
import Darwin

/// Fetch only a resolved public address. Connecting to that address directly keeps
/// a DNS change between validation and connection from redirecting a request inward.
final class PublicImageRequest {
    enum Failure: Error { case invalidURL, deniedAddress, network, timeout, response, tooLarge, unsupported }
    private let queue = DispatchQueue(label: "zbox.public-image-request")
    private var connection: NWConnection?
    private var completion: ((Result<(Data, String), Error>) -> Void)?
    private var received = Data()
    private var deadline: DispatchWorkItem?
    private let limit = 10 * 1024 * 1024

    static func publicIPv4(_ b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        if b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 { return false }
        if b[0] == 100 && (64...127).contains(b[1]) { return false }
        if b[0] == 169 && b[1] == 254 { return false }
        if b[0] == 172 && (16...31).contains(b[1]) { return false }
        if b[0] == 192 && (b[1] == 168 || b[1] == 0 || (b[1] == 88 && b[2] == 99)) { return false }
        if b[0] == 198 && ((18...19).contains(b[1]) || (b[1] == 51 && b[2] == 100)) { return false }
        if b[0] == 203 && b[1] == 0 && b[2] == 113 { return false }
        return true
    }
    static func publicIPv6(_ b: [UInt8]) -> Bool {
        guard b.count == 16, (b[0] & 0xe0) == 0x20 else { return false }
        // Documentation addresses are not destinations for public content.
        return !(b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8)
    }
    static func validatedURL(_ raw: String) throws -> URL {
        guard raw.utf8.count <= 4096, let url = URL(string: raw), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(), host.contains("."),
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443,
              !host.hasSuffix(".local"), !host.hasSuffix(".localhost"), host != "localhost",
              host.utf8.allSatisfy({ ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 || $0 == 46 }),
              !host.split(separator: ".").allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { throw Failure.invalidURL }
        return url
    }
    private static func resolve(_ host: String) throws -> String {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: IPPROTO_TCP, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var pointer: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hints, &pointer) == 0, let first = pointer else { throw Failure.network }
        defer { freeaddrinfo(first) }
        var current: UnsafeMutablePointer<addrinfo>? = first, addresses4: [String] = [], addresses6: [String] = []
        while let node = current {
            let info = node.pointee
            if let address = info.ai_addr {
                var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                if info.ai_family == AF_INET {
                    var addr = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                    let bytes = withUnsafeBytes(of: &addr) { Array($0) }
                    guard publicIPv4(bytes) else { throw Failure.deniedAddress }
                    if inet_ntop(AF_INET, &addr, &buffer, socklen_t(buffer.count)) != nil { addresses4.append(String(cString: buffer)) }
                } else if info.ai_family == AF_INET6 {
                    var addr = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                    let bytes = withUnsafeBytes(of: &addr) { Array($0) }
                    guard publicIPv6(bytes) else { throw Failure.deniedAddress }
                    if inet_ntop(AF_INET6, &addr, &buffer, socklen_t(buffer.count)) != nil { addresses6.append(String(cString: buffer)) }
                }
            }
            current = info.ai_next
        }
        guard let address = (addresses4 + addresses6).first else { throw Failure.network }
        return address
    }
    func start(_ raw: String, completion: @escaping (Result<(Data, String), Error>) -> Void) {
        queue.async { [self] in
            self.completion = completion
            let deadline = DispatchWorkItem { [weak self] in self?.finish(.failure(Failure.timeout)) }; self.deadline = deadline
            queue.asyncAfter(deadline: .now() + 20, execute: deadline)
            do {
                let url = try Self.validatedURL(raw), host = url.host!, address = try Self.resolve(host)
                guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw Failure.invalidURL }
                let tls = NWProtocolTLS.Options(); sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, host)
                sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, peerTrust, complete in
                    let trust = sec_trust_copy_ref(peerTrust).takeRetainedValue()
                    SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
                    complete(SecTrustEvaluateWithError(trust, nil))
                }, queue)
                let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
                let connection = NWConnection(host: NWEndpoint.Host(address), port: 443, using: parameters); self.connection = connection
                connection.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        let path = (parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath) + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
                        let request = "GET \(path) HTTP/1.1\r\nHost: \(host)\r\nAccept: image/*\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n"
                        connection.send(content: Data(request.utf8), completion: .contentProcessed { [weak self] error in if error != nil { self?.finish(.failure(Failure.network)) } else { self?.receive() } })
                    case .failed: self.finish(.failure(Failure.network))
                    default: break
                    }
                }
                connection.start(queue: queue)
            } catch { finish(.failure(error)) }
        }
    }
    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self, self.completion != nil else { return }
            if let data { self.received.append(data) }
            guard self.received.count <= self.limit + 64 * 1024 else { self.finish(.failure(Failure.tooLarge)); return }
            if error != nil { self.finish(.failure(Failure.network)); return }
            if complete {
                do { self.finish(.success(try Self.parse(self.received, limit: self.limit))) }
                catch { self.finish(.failure(error)) }
            } else { self.receive() }
        }
    }
    static func parse(_ response: Data, limit: Int) throws -> (Data, String) {
        guard let split = response.range(of: Data("\r\n\r\n".utf8)), split.lowerBound <= 32 * 1024,
              let header = String(data: response[..<split.lowerBound], encoding: .isoLatin1) else { throw Failure.response }
        let lines = header.components(separatedBy: "\r\n")
        guard lines.first?.split(separator: " ").dropFirst().first == "200" else { throw Failure.response }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw Failure.response }
            fields[String(line[..<colon]).lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces).lowercased()
        }
        guard fields["content-encoding"] == nil || fields["content-encoding"] == "identity" else { throw Failure.response }
        var body = Data(response[split.upperBound...])
        if fields["transfer-encoding"] == "chunked" { body = try decodeChunked(body, limit: limit) }
        else if let declared = fields["content-length"] { guard let length = Int(declared), length == body.count else { throw Failure.response } }
        guard body.count <= limit, let source = CGImageSourceCreateWithData(body as CFData, nil),
              let type = CGImageSourceGetType(source) as String?, ["public.png", "public.jpeg", "com.compuserve.gif", "org.webmproject.webp"].contains(type) else { throw Failure.unsupported }
        let mime = ["public.png":"image/png", "public.jpeg":"image/jpeg", "com.compuserve.gif":"image/gif", "org.webmproject.webp":"image/webp"][type]!
        return (body, mime)
    }
    private static func decodeChunked(_ data: Data, limit: Int) throws -> Data {
        var cursor = 0, output = Data()
        while cursor < data.count {
            guard let end = data.range(of: Data("\r\n".utf8), in: cursor..<data.count), end.lowerBound - cursor <= 32,
                  let line = String(data: data[cursor..<end.lowerBound], encoding: .ascii),
                  let size = Int(line.split(separator: ";").first ?? "", radix: 16), size >= 0 else { throw Failure.response }
            cursor = end.upperBound
            if size == 0 { return output }
            guard size <= limit - output.count, cursor + size + 2 <= data.count,
                  data[cursor + size] == 13, data[cursor + size + 1] == 10 else { throw Failure.response }
            output.append(data[cursor..<(cursor + size)]); cursor += size + 2
        }
        throw Failure.response
    }
    func cancel() { queue.async { [weak self] in self?.finish(.failure(Failure.network)) } }
    private func finish(_ result: Result<(Data, String), Error>) {
        guard let completion else { return }; self.completion = nil
        deadline?.cancel(); deadline = nil; connection?.cancel(); connection = nil
        DispatchQueue.main.async { completion(result) }
    }
}
