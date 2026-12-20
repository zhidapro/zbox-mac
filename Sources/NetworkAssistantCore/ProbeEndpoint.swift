import Darwin
import Foundation

struct ProbeReply {
    let http: HTTPURLResponse
    let data: Data

    var text: String { String(decoding: data, as: UTF8.self) }
    var json: [String: Any]? { try? JSONSerialization.jsonObject(with: data) as? [String: Any] }

    func firstCapture(_ pattern: String) -> String? {
        let source = text
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
              let range = Range(match.range(at: 1), in: source) else { return nil }
        return String(source[range])
    }
}

struct ProbeEndpoint {
    enum Format: Equatable {
        case geo, ip138, ipcn, plain, trace, bilibili, tencent, taobao, alibaba, sogou, deepSeek
        case header(String), reachability
    }
    let host: String
    let path: String
    let format: Format
    private let target: ProbeTarget?

    var headersOnly: Bool {
        if case .header = format { return true }
        return format == .reachability
    }
    // These two pages echo the address at the very beginning of a larger document.
    var readsPrefix: Bool { format == .sogou || format == .deepSeek }
    var url: URL? {
        // Callers resolve submitted IDs against the bundled catalog. Never interpolate an
        // authority with credentials, a port or a second path into a diagnostic URL.
        guard host.utf8.count <= 253, host.range(of: #"^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z"#,
                                                options: .regularExpression) != nil else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = path
        if format == .alibaba { parts.queryItems = [URLQueryItem(name: "cb", value: "networkTest")] }
        // Request a fresh trace even when a proxy has cached this diagnostic path.
        if format == .trace { parts.queryItems = [URLQueryItem(name: "zbox", value: UUID().uuidString)] }
        return parts.url
    }

    init(geoIP: String) {
        host = "api.ip.sb"
        path = "/geoip/" + geoIP
        format = .geo
        target = nil
    }

    init?(_ target: ProbeTarget) {
        self.target = target
        switch target {
        case .ipv4: (host, path, format) = ("api-ipv4.ip.sb", "/geoip", .geo)
        case .local: return nil
        case .ip138:
            // ip138 embeds the current year's echo frame on its front page.
            let year = Calendar(identifier: .gregorian).component(.year, from: Date())
            (host, path, format) = ("\(year).ip138.com", "/", .ip138)
        case .ipcn: (host, path, format) = ("my.ip.cn", "/", .ipcn)
        case .ipinfo: (host, path, format) = ("api.ipinfo.io", "/ip", .plain)
        case .cloudflare: (host, path, format) = ("www.cloudflare.com", "/cdn-cgi/trace", .trace)
        case .connectivity(let domain): (host, path, format) = (domain, "/", .reachability)
        case .website(let domain):
            if domain == "dns-detect.alicdn.com" {
                // Each public diagnostic request uses a fresh subdomain to avoid a cached reply.
                host = UUID().uuidString.lowercased() + "." + domain
                (path, format) = ("/api/detect/DescribeDNSLookup", .alibaba)
                return
            }
            host = domain
            switch domain {
            case "api.bilibili.com": (path, format) = ("/x/web-interface/zone", .bilibili)
            case "r.inews.qq.com": (path, format) = ("/api/ip2city", .tencent)
            case "www.taobao.com": (path, format) = ("/help/getip.php", .taobao)
            case "perfops.byte-test.com": (path, format) = ("/500b-bench.jpg", .header("x-request-ip"))
            case "www.sogou.com": (path, format) = ("/", .sogou)
            case "chat.deepseek.com": (path, format) = ("/", .deepSeek)
            case "www.cloudflare.com", "x.com", "discord.com", "medium.com", "www.producthunt.com",
                 "chatgpt.com", "openai.com", "claude.ai", "www.anthropic.com", "sora.com", "grok.com",
                 "www.perplexity.ai", "www.midjourney.com", "poe.com", "gitlab.com",
                 "cdn.jsdelivr.net", "cdnjs.cloudflare.com", "registry.npmjs.org":
                (path, format) = ("/cdn-cgi/trace", .trace)
            case "www.163.com", "music.163.com": (path, format) = ("/", .header("cdn-user-ip"))
            case "www.xiaohongshu.com": (path, format) = ("/", .header("xhs-real-ip"))
            case "www.kuaishou.com": (path, format) = ("/", .header("x-ksclient-ip"))
            case "v.qq.com": (path, format) = ("/", .header("x-client-ip"))
            case "www.douyin.com", "www.doubao.com", "www.zhihu.com", "chatglm.cn", "jimeng.jianying.com":
                (path, format) = ("/", .header("x-request-ip"))
            default: (path, format) = ("/", .reachability)
            }
        }
    }

    func address(in reply: ProbeReply) -> String? {
        let value: String?
        switch format {
        case .geo: value = reply.json?["ip"] as? String
        case .ip138: value = reply.firstCapture(#"iplookup\.php\?ip=([0-9a-fA-F:.]+)(?:&|")"#)
        case .ipcn: value = reply.firstCapture(#"(?i)^\s*IP[：:]\s*([0-9a-f:.]+)(?:\s|$)"#)
        case .plain: value = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .trace:
            // Only accept one unambiguous client address from the requested site's own trace.
            let lines = reply.text.split(whereSeparator: \.isNewline)
            let hosts = lines.filter { $0.hasPrefix("h=") }
            let addresses = lines.filter { $0.hasPrefix("ip=") }
            guard hosts.count == 1, hosts[0].dropFirst(2) == host, addresses.count == 1 else { return nil }
            value = String(addresses[0].dropFirst(3))
        case .bilibili:
            guard let json = reply.json, json["code"] as? Int == 0, let data = json["data"] as? [String: Any] else { return nil }
            value = data["addr"] as? String
        case .tencent:
            guard let json = reply.json, json["ret"] as? Int == 0 else { return nil }
            value = json["ip"] as? String
        case .taobao:
            value = reply.firstCapture(#"^\s*ipCallback\(\s*\{\s*["']?ip["']?\s*:\s*["']([a-fA-F0-9:.]+)["']"#)
        case .alibaba:
            // Decode only the expected JSONP envelope. Never evaluate script or use the resolver's ldns.
            let text = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = "networkTest("
            guard text.hasPrefix(prefix), text.hasSuffix(")") else { return nil }
            let payload = Data(text.dropFirst(prefix.count).dropLast().utf8)
            guard let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                  json["retCode"] as? Int == 200 || json["retCode"] as? String == "200",
                  let content = json["content"] as? [String: Any] else { return nil }
            value = content["localIp"] as? String
        case .sogou:
            value = reply.firstCapture(#"(?m)^\s*window\.lead_ip\s*=\s*['"]([a-fA-F0-9:.]+)['"]"#)
        case .deepSeek:
            value = reply.firstCapture(#"(?i)<meta\s+name=["']ip["']\s+content=["']([a-f0-9:.]+)["']\s*/?>"#)
        case .header(let name):
            // Do not parse CDN edge addresses, DNS answers, arbitrary HTML or generic forwarded headers.
            value = reply.http.value(forHTTPHeaderField: name)
                ?? (host == "perfops.byte-test.com" ? reply.http.value(forHTTPHeaderField: "x-response-cinfo") : nil)
        case .reachability: return nil
        }
        guard let value, let ip = publicAddress(value) else { return nil }
        if target == .ipv4 && ip.contains(":") { return nil }
        return ip
    }

    func country(in reply: ProbeReply, locale: Locale) -> String? {
        guard format == .trace, let code = reply.firstCapture(#"(?m)^loc=([A-Z]{2})\r?$"#) else { return nil }
        return locale.localizedString(forRegionCode: code)
    }
}

// Only canonical public addresses may become GeoIP queries. Reject local networks, test
// ranges, multicast, zoned addresses, IPv4-mapped values and strings with trailing payloads.
func publicAddress(_ value: String) -> String? {
    guard !value.isEmpty, value.utf8.count < INET6_ADDRSTRLEN, !value.utf8.contains(0) else { return nil }
    if value.contains(":") {
        var addr = in6_addr()
        guard inet_pton(AF_INET6, value, &addr) == 1 else { return nil }
        let prefix = withUnsafeBytes(of: addr) { $0.loadUnaligned(as: UInt32.self).bigEndian }
        guard (prefix >> 29) == 1, prefix != 0x20010db8, (prefix >> 16) != 0x2002,
              (prefix >> 12) != 0x3fff0, (prefix >> 9) != (0x20010000 >> 9) else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &addr, &buffer, socklen_t(buffer.count)) != nil else { return nil }
        return String(cString: buffer)
    }
    var addr = in_addr()
    guard inet_pton(AF_INET, value, &addr) == 1 else { return nil }
    switch addr.s_addr.bigEndian {
    case 0x00000000...0x00ffffff, 0x0a000000...0x0affffff, 0x64400000...0x647fffff, 0x7f000000...0x7fffffff,
         0xa9fe0000...0xa9feffff, 0xac100000...0xac1fffff, 0xc0000000...0xc00000ff, 0xc0000200...0xc00002ff,
         0xc0586300...0xc05863ff, 0xc0a80000...0xc0a8ffff, 0xc6120000...0xc613ffff, 0xc6336400...0xc63364ff,
         0xcb007100...0xcb0071ff, 0xe0000000...0xffffffff: return nil
    default: return value
    }
}

struct GeoDetails: Sendable {
    let location, isp, asn: String?

    static func parse(_ data: Data, ip: String, locale: Locale) -> GeoDetails? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let echoed = json["ip"] as? String, publicAddress(echoed) == ip else { return nil }
        func field(_ key: String) -> String? {
            guard let value = json[key] as? String, !value.isEmpty, value.utf8.count <= 256,
                  value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return value
        }
        let country = field("country_code").flatMap { locale.localizedString(forRegionCode: $0) } ?? field("country")
        let location = [country, field("city") ?? field("region")].compactMap { $0 }.joined(separator: " · ")
        let isp = field("isp") ?? field("asn_organization") ?? field("organization")
        let asn = (json["asn"] as? UInt32) ?? field("asn").flatMap(UInt32.init)
        return GeoDetails(location: location.isEmpty ? nil : location, isp: isp, asn: asn.map { "AS\($0)" })
    }
}
