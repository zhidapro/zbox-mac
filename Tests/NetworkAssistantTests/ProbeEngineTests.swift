import Foundation
import XCTest
@testable import NetworkAssistantCore

final class ProbeEngineTests: XCTestCase {
    private func parse(_ target: ProbeTarget, _ body: String = "", headers: [String: String] = [:]) -> String? {
        guard let endpoint = ProbeEndpoint(target) else { return nil }
        let http = HTTPURLResponse(url: endpoint.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!
        return endpoint.address(in: ProbeReply(http: http, data: Data(body.utf8)))
    }

    func testEchoFormatsAndIPFamilies() {
        XCTAssertEqual(parse(.ip138, #"<a href="https://www.ip138.com/iplookup.php?ip=1.1.1.1&amp;action=2">"#), "1.1.1.1")
        XCTAssertEqual(parse(.ipcn, "IP：8.8.8.8  来自：测试"), "8.8.8.8")
        XCTAssertEqual(parse(.ipinfo, "8.8.8.8\n"), "8.8.8.8")
        XCTAssertEqual(parse(.ipv4, #"{"ip":"8.8.8.8"}"#), "8.8.8.8")
        XCTAssertNil(parse(.ipv4, #"{"ip":"2606:4700:4700::1111"}"#))
        XCTAssertNil(parse(.ip138, "Some other address: 8.8.8.8"))
        XCTAssertNil(parse(.ipcn, "ticket error"))
    }

    func testOnlyTrustEchoesForRequestedHost() {
        let trace = "fl=123\r\nh=x.com\r\nip=1.1.1.1\r\nloc=US\r\n"
        XCTAssertEqual(parse(.website("x.com"), trace), "1.1.1.1")
        XCTAssertNil(parse(.website("discord.com"), trace))
        XCTAssertNil(parse(.website("chatgpt.com"), "Error: ip=1.1.1.1"))
        XCTAssertEqual(parse(.website("api.bilibili.com"), #"{"code":0,"data":{"addr":"1.1.1.1"}}"#), "1.1.1.1")
        XCTAssertEqual(parse(.website("r.inews.qq.com"), #"{"ret":0,"ip":"8.8.8.8"}"#), "8.8.8.8")
        XCTAssertEqual(parse(.website("www.taobao.com"), #"ipCallback({ ip: "1.1.1.1" });"#), "1.1.1.1")
        let headers = ["cdn-user-ip": "1.1.1.1", "cdn-ip": "8.8.8.8"]
        XCTAssertEqual(parse(.website("www.163.com"), headers: headers), "1.1.1.1")
        XCTAssertNil(parse(.website("www.163.com"), headers: ["cdn-ip": "8.8.8.8"]))
        XCTAssertNil(parse(.website("www.youtube.com"), trace, headers: headers))
        XCTAssertNil(parse(.website("r.inews.qq.com"), #"{"ret":-1,"ip":"8.8.8.8"}"#))
    }

    func testRejectPrivateMalformedOrEmbeddedAddresses() {
        for input in ["", "1.1.1.1\0suffix", "8.8.8.8:443", "1.1.1.1/24", "1.1.1.1,8.8.8.8",
                      "192.168.1.4", "10.10.10.10", "172.16.8.4", "127.0.0.1", "100.64.0.5", "169.254.169.254",
                      "198.18.1.1", "192.0.2.1", "198.51.100.8", "203.0.113.42", "224.0.0.4",
                      "255.255.255.255", "::1", "fe80::1", "fc00::2", "::ffff:192.168.1.1", "2001:db8::1", "ff00::1"] {
            XCTAssertNil(publicAddress(input), input)
        }
        for host in ["localhost", "127.0.0.1", "x.com:443", "x.com/anything", "x.com?test", "x.com\n", "foo@x.com"] {
            XCTAssertNil(ProbeEndpoint(.website(host))?.url, host)
        }
    }

    func testDomesticSitesAcceptOnlyDedicatedEchoes() throws {
        for (host, key) in [("www.zhihu.com", "X-Request-IP"), ("www.doubao.com", "x-request-ip"),
                            ("chatglm.cn", "x-request-ip"), ("jimeng.jianying.com", "X-Request-IP"),
                            ("www.kuaishou.com", "X-KSClient-IP"), ("v.qq.com", "x-client-ip"),
                            ("perfops.byte-test.com", "X-Response-Cinfo")] {
            XCTAssertEqual(parse(.website(host), headers: [key: "1.1.1.1"]), "1.1.1.1", host)
            XCTAssertNil(parse(.website(host), headers: [key: "10.0.0.1", "X-Forwarded-For": "8.8.8.8"]))
        }
        XCTAssertEqual(parse(.website("chat.deepseek.com"), #"<meta name="ip" content="1.1.1.1">"#), "1.1.1.1")
        XCTAssertNil(parse(.website("chat.deepseek.com"), #"<meta name="server-ip" content="1.1.1.1">"#))
        XCTAssertEqual(parse(.website("www.sogou.com"), "window.lead_ip = '1.1.1.1';"), "1.1.1.1")
        XCTAssertNil(parse(.website("www.sogou.com"), "window.server_ip = '1.1.1.1';"))
        let ali = ProbeTarget.website("dns-detect.alicdn.com")
        let url = try XCTUnwrap(ProbeEndpoint(ali)?.url)
        XCTAssertTrue(url.host?.hasSuffix(".dns-detect.alicdn.com") == true)
        XCTAssertEqual(url.query, "cb=networkTest")
        XCTAssertEqual(parse(ali, #"networkTest({"retCode":200,"content":{"localIp":"1.1.1.1","ldns":"8.8.8.8"}})"#), "1.1.1.1")
        XCTAssertNil(parse(ali, #"networkTest({"retCode":200,"content":{"ldns":"8.8.8.8"}})"#))
        XCTAssertNil(parse(ali, #"other({"retCode":200,"content":{"localIp":"1.1.1.1"}})"#))
        XCTAssertNil(parse(ali, #"networkTest({"retCode":400,"content":{"localIp":"1.1.1.1"}})"#))
    }

    func testDomesticLargePagePrefixAndSameHostHeaderRetry() async throws {
        let engine = engine()
        let sogou = try await engine.probe(.website("www.sogou.com"))
        XCTAssertEqual(sogou.ip, "1.1.1.1")
        let doubao = try await engine.probe(.website("www.doubao.com"))
        XCTAssertEqual(doubao.ip, "1.1.1.1")
        let zhihu = try await engine.probe(.website("www.zhihu.com"))
        XCTAssertEqual(zhihu.ip, "1.1.1.1")
    }

    func testMetadataMustMatchTheMeasuredExit() {
        let data = Data(#"{"ip":"1.1.1.1","country_code":"AU","city":"Sydney","asn":13335,"isp":"Example"}"#.utf8)
        let locale = Locale(identifier: "en")
        XCTAssertNil(GeoDetails.parse(data, ip: "8.8.8.8", locale: locale))
        let info = GeoDetails.parse(data, ip: "1.1.1.1", locale: locale)
        XCTAssertEqual(info?.asn, "AS13335")
        XCTAssertEqual(info?.isp, "Example")
        XCTAssertEqual(info?.location, "Australia · Sydney")
    }

    private func engine() -> ProbeEngine {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EchoFixture.self]
        return ProbeEngine(timeout: 3, english: true, configuration: config)
    }

    func testSeparateReachabilityFromReportedAddress() async throws {
        let engine = engine()
        let link = try await engine.probe(.connectivity("x.com"))
        XCTAssertNil(link.error)
        XCTAssertNotNil(link.ms)
        XCTAssertNil(link.ip)
        let website = try await engine.probe(.website("www.youtube.com"))
        XCTAssertEqual(website.error, "noIP")
        XCTAssertNotNil(website.ms)
        XCTAssertNil(website.ip)
        let tooLarge = try await engine.probe(.website("discord.com"))
        XCTAssertEqual(tooLarge.error, "noIP")
        XCTAssertNil(tooLarge.ip)
        let invalid = try await engine.probe(.website("x.com/?bad"))
        XCTAssertEqual(invalid.error, "invalid")
    }

    func testOneLocationRequestPerDistinctIPInBatch() async throws {
        let engine = engine()
        EchoFixture.reset()
        async let first = engine.probe(.website("x.com"))
        async let second = engine.probe(.website("chatgpt.com"))
        let pair = try await [first, second]
        XCTAssertEqual(pair.compactMap(\.ip), ["1.1.1.1", "1.1.1.1"])
        XCTAssertEqual(pair.compactMap(\.isp), ["Example", "Example"])
        XCTAssertEqual(EchoFixture.lookupCount(), 1)
        let missing = try await engine.probe(.ipinfo)
        XCTAssertNil(missing.error)
        XCTAssertEqual(missing.ip, "8.8.8.8")
        XCTAssertNil(missing.location)
    }

    func testTransportErrorsAndCancellation() async throws {
        let engine = engine()
        let timeout = try await engine.probe(.connectivity("timeout.example"))
        XCTAssertEqual(timeout.error, "timeout")
        let offline = try await engine.probe(.connectivity("offline.example"))
        XCTAssertEqual(offline.error, "offline")
        let task = Task { try await engine.probe(.connectivity("waiting.example")) }
        try await Task.sleep(for: .milliseconds(40))
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
    }
}

private final class EchoFixture: URLProtocol {
    private static let lock = NSLock()
    private static var count = 0
    static func lookupCount() -> Int { lock.withLock { count } }
    static func reset() { lock.withLock { count = 0 } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        XCTAssertEqual(url.scheme, "https")
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        let text: String
        var headers = [String: String]()
        switch url.host {
        case "waiting.example": return
        case "timeout.example": client?.urlProtocol(self, didFailWithError: URLError(.timedOut)); return
        case "offline.example": client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return
        case "api.ip.sb":
            Self.lock.withLock { Self.count += 1 }
            text = #"{"ip":"1.1.1.1","isp":"Example"}"#
        case "api.ipinfo.io": text = "8.8.8.8"
        case "www.sogou.com":
            XCTAssertEqual(request.httpMethod, "GET")
            text = "window.lead_ip = '1.1.1.1';" + String(repeating: " ", count: 20_000)
            headers["Content-Length"] = String(text.utf8.count)
        case "www.doubao.com":
            XCTAssertEqual(request.httpMethod, "GET")
            text = ""
            headers["X-Request-IP"] = "1.1.1.1"
        case "www.zhihu.com":
            text = ""
            if request.httpMethod == "HEAD" { headers["X-Request-IP"] = "1.1.1.1" }
        case "discord.com":
            text = "h=discord.com\nip=1.1.1.1\n" + String(repeating: "x", count: 20_000)
        case "x.com", "chatgpt.com", "www.youtube.com":
            if url.path == "/" { XCTAssertEqual(request.httpMethod, "HEAD") }
            text = "h=\(url.host!)\nip=1.1.1.1\nloc=US\n"
        default: XCTFail("Unexpected URL"); client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
