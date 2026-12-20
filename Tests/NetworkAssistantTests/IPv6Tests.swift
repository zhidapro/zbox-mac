import Foundation
import XCTest
@testable import NetworkAssistantCore

final class IPv6Tests: XCTestCase {
    private func engine(_ local: LocalAddress? = nil) -> ProbeEngine {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ExitFixture.self]
        return ProbeEngine(timeout: 3, english: false, configuration: config, readLocalAddress: { local })
    }

    func testLocalAddressIsNeverGeolocatedAndDoesNotConstrainAnExit() async throws {
        let lan = LocalAddress(ip: "192.168.1.28", interface: "en0", kind: "wifi",
                               mask: "255.255.255.0", gateway: "192.168.1.1")
        let engine = engine(lan)
        let local = try await engine.probe(.local)
        XCTAssertEqual(local.local, lan)
        XCTAssertEqual(local.ip, lan.ip)
        XCTAssertNil(local.location)
        XCTAssertNil(local.ms)
        XCTAssertNil(ProbeEndpoint(.local))
        let v6 = try await engine.probe(.website("claude.ai"))
        let otherV6 = try await engine.probe(.website("grok.com"))
        let v4 = try await engine.probe(.website("x.com"))
        XCTAssertEqual(v6.ip, "2606:4700:4700::1111")
        XCTAssertEqual(otherV6.ip, "2606:4700:4700::1001")
        XCTAssertEqual(v4.ip, "1.1.1.1")
        XCTAssertNil(v6.error)
        XCTAssertNil(v6.local)
        XCTAssertNil(v4.local)
    }

    func testMissingLANDoesNotUsePublicIP() async throws {
        let result = try await engine().probe(.local)
        XCTAssertEqual(result.error, "noLocalIP")
        XCTAssertNil(result.local)
        XCTAssertNil(result.ip)
    }

    func testTraceRequiresOneAddressFromOneMatchingHost() throws {
        let endpoint = try XCTUnwrap(ProbeEndpoint(.website("claude.ai")))
        let url = try XCTUnwrap(endpoint.url)
        let http = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        func address(_ body: String) -> String? {
            endpoint.address(in: ProbeReply(http: http, data: Data(body.utf8)))
        }
        let trace = "h=claude.ai\r\nip=2606:4700:4700:0:0:0:0:1111\r\n"
        XCTAssertEqual(address(trace), "2606:4700:4700::1111")
        XCTAssertNil(address(trace + "ip=1.1.1.1\n"))
        XCTAssertNil(address(trace + "h=grok.com\n"))
        XCTAssertNil(address("h=claude.ai\nip=fe80::2\n"))
        XCTAssertNil(address("h=claude.ai\nip=192.168.1.28\n"))
    }
}

private final class ExitFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!, host = url.host!
        let body: String
        switch host {
        case "claude.ai": body = "h=claude.ai\nip=2606:4700:4700::1111\n"
        case "grok.com": body = "h=grok.com\nip=2606:4700:4700::1001\n"
        case "x.com": body = "h=x.com\nip=1.1.1.1\n"
        case "api.ip.sb":
            // Even a failed location lookup cannot replace or drop a valid exit.
            XCTAssertTrue(["/geoip/2606:4700:4700::1111", "/geoip/2606:4700:4700::1001", "/geoip/1.1.1.1"].contains(url.path))
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        default:
            XCTFail("Unexpected network access")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        XCTAssertEqual(url.path, "/cdn-cgi/trace")
        let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
