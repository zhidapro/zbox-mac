import XCTest
import ToolboxCore
@testable import WebContainer

final class WebServiceTests: XCTestCase {
    func config() throws -> WebConfiguration {
        try JSONDecoder().decode(WebConfiguration.self, from: Data("""
        {"networkResources":["https://example.org/holidays/{year}.json"],"storageDirectories":["calendar-data"]}
        """.utf8))
    }
    func testNetworkPathsAndCapabilityValidation() throws {
        let config = try config()
        XCTAssertTrue(config.allows(URL(string: "https://example.org/holidays/2026.json")!))
        for url in ["http://example.org/holidays/2026.json", "https://example.org.evil/holidays/2026.json", "https://example.org/holidays/2026.json?x=1", "https://example.org/holidays/26.json", "https://example.org/holidays/2026.json/x", "https://name:secret@example.org/holidays/2026.json"] {
            XCTAssertFalse(config.allows(URL(string: url)!))
        }
        var manifest = Manifest(id: "example.calendar", name: "Calendar", runtime: "web", entry: "index.html", capabilities: ["network.fetch", "storage.readText"])
        XCTAssertThrowsError(try manifest.validateWebConfiguration())
        manifest.web = config; manifest.minimumHostVersion = "0.7.0"
        XCTAssertNoThrow(try manifest.validateWebConfiguration())
        manifest.minimumHostVersion = "0.6.5"
        XCTAssertThrowsError(try manifest.validateWebConfiguration())
        var invalid = config; invalid.storageDirectories = ["../other"]
        manifest.minimumHostVersion = "0.7.0"; manifest.web = invalid
        XCTAssertThrowsError(try manifest.validateWebConfiguration())
        var archive = Manifest(id: "example.archive", name: "Archive", runtime: "web", entry: "index.html", capabilities: ["archive.manage", "clipboard.writeRichText"])
        archive.minimumHostVersion = "0.11.18"
        XCTAssertThrowsError(try archive.validateWebConfiguration())
        archive.minimumHostVersion = "0.11.19"
        XCTAssertNoThrow(try archive.validateWebConfiguration())
        var exporter = Manifest(id: "example.exporter", name: "Export", runtime: "web", entry: "index.html", capabilities: ["file.export"])
        exporter.minimumHostVersion = "0.11.36"
        XCTAssertThrowsError(try exporter.validateWebConfiguration())
        exporter.minimumHostVersion = "0.11.37"
        XCTAssertNoThrow(try exporter.validateWebConfiguration())
        let legacy = Manifest(id: "example.echo", name: "Echo", runtime: "web", entry: "index.html", capabilities: ["clipboard.writeText"])
        XCTAssertNoThrow(try legacy.validateWebConfiguration())
    }
    func testScreenRelativeWindowSizeRequiresCompatibleHostAndValidFraction() throws {
        var manifest = Manifest(id: "example.window", name: "Window", runtime: "web", entry: "index.html", capabilities: [])
        manifest.web = try JSONDecoder().decode(WebConfiguration.self, from: Data("""
        {"window":{"width":1360,"height":820,"minimumWidth":760,"minimumHeight":620,"initialHeightFraction":0.8}}
        """.utf8))
        manifest.minimumHostVersion = "0.11.23"
        XCTAssertThrowsError(try manifest.validateWebConfiguration())
        manifest.minimumHostVersion = "0.11.24"
        XCTAssertNoThrow(try manifest.validateWebConfiguration())
        for value in [0.0, 0.249, 1.01, Double.infinity] {
            manifest.web?.window?.initialHeightFraction = value
            XCTAssertThrowsError(try manifest.validateWebConfiguration())
        }
        manifest.web?.window?.initialHeightFraction = nil
        manifest.minimumHostVersion = "0.7.0"
        XCTAssertNoThrow(try manifest.validateWebConfiguration())
    }
    func testStorageIsolationBoundedReadWriteAndSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = try config(), a = WebStorage(root: root.appendingPathComponent("a"), configuration: config), b = WebStorage(root: root.appendingPathComponent("b"), configuration: config)
        XCTAssertNil(try a.read("calendar-data/2026.json"))
        try a.write("calendar-data/2026.json", text: "旧缓存")
        XCTAssertEqual(try a.read("calendar-data/2026.json"), "旧缓存")
        XCTAssertNil(try b.read("calendar-data/2026.json"))
        for key in ["/etc/passwd", "../a/calendar-data/2026.json", "calendar-data/../../a", "window-state/main.json", "calendar-data\\a", "calendar-data//a"] {
            XCTAssertThrowsError(try a.read(key)); XCTAssertThrowsError(try a.write(key, text: "bad"))
        }
        XCTAssertThrowsError(try a.write("calendar-data/2026.json", text: String(repeating: "x", count: 131073)))
        XCTAssertEqual(try a.read("calendar-data/2026.json"), "旧缓存")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("a/calendar-data/link"), withDestinationURL: root)
        XCTAssertThrowsError(try a.read("calendar-data/link/a/calendar-data/2026.json"))
        XCTAssertThrowsError(try a.write("calendar-data/link/escape", text: "bad"))
    }
}

private final class WebHTTPFixture: URLProtocol {
    static var responseStatus = 200
    static var responseData = Data("{}".utf8)
    static var failure: Error?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if let error = Self.failure { client?.urlProtocol(self, didFailWithError: error); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.responseStatus, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseData)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension WebServiceTests {
    @MainActor func testBoundedNetworkResponseFailureAndPermissionDenial() async throws {
        for scenario in ["success", "404", "large", "failure", "denied"] {
            WebHTTPFixture.responseStatus = scenario == "404" ? 404 : 200
            WebHTTPFixture.responseData = scenario == "large" ? Data(repeating: 32, count: 131073) : Data("{}".utf8)
            WebHTTPFixture.failure = scenario == "failure" ? URLError(.notConnectedToInternet) : nil
            let done = expectation(description: scenario)
            let request = WebNetworkRequest(configuration: try config(), protocols: [WebHTTPFixture.self])
            request.start(URL(string: scenario == "denied" ? "https://example.org/other.json" : "https://example.org/holidays/2026.json")!) { result in
                switch result {
                case .success(let body):
                    XCTAssertTrue(["success", "404"].contains(scenario)); XCTAssertEqual(body["status"] as? Int, WebHTTPFixture.responseStatus)
                    XCTAssertEqual(body["text"] as? String, "{}")
                case .failure: XCTAssertTrue(["large", "failure", "denied"].contains(scenario))
                }
                done.fulfill()
            }
            await fulfillment(of: [done], timeout: 5)
        }
    }
}
