import AppKit
import XCTest
import ToolboxCore
import ToolboxUI
@testable import WebContainer

private final class TranslationHTTPFixture: URLProtocol {
    static var observed: ((URLRequest) -> Void)?
    static var hold = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.observed?(request)
        if Self.hold { return }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class TranslationBridgeTests: XCTestCase {
    @MainActor func testCloseReminderUsesSkinAndKeepsEditing() {
        _ = NSApplication.shared
        let previousAppearance = NSApp.appearance
        defer { Style.setSkin("classic"); NSApp.appearance = previousAppearance }
        NSApp.appearance = NSAppearance(named: .aqua)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        for skin in ["classic", "rose-white"] {
            Style.setSkin(skin)
            let app = WebApp()
            app.manifest = Manifest(id: "example.editor", name: "Editor", runtime: "web", entry: "index.html", capabilities: [])
            app.context["language"] = "en"; app.dirty = true
            XCTAssertTrue(app.confirmClose())
            app.receive(Message("settings", ["confirmBeforeClosing": "false"]))
            XCTAssertTrue(app.confirmClose())
            app.receive(Message("settings", ["confirmBeforeClosing": "true"]))
            var checked = false
            DispatchQueue.main.async {
                guard let panel = NSApp.modalWindow, let root = panel.contentView,
                      let keep = descendants(root).compactMap({ $0 as? ActionButton }).first(where: { $0.title == "Keep editing" }),
                      let bitmap = keep.bitmapImageRepForCachingDisplay(in: keep.bounds) else {
                    XCTFail("Close reminder did not appear"); NSApp.stopModal(withCode: .cancel); return
                }
                keep.cacheDisplay(in: keep.bounds, to: bitmap)
                guard let color = bitmap.colorAt(x: bitmap.pixelsWide / 4, y: bitmap.pixelsHigh / 6)?.usingColorSpace(.sRGB) else {
                    XCTFail("Could not inspect close reminder color"); NSApp.stopModal(withCode: .cancel); return
                }
                if skin == "classic" { XCTAssertGreaterThan(color.blueComponent, color.redComponent + 0.3) }
                else { XCTAssertGreaterThan(color.redComponent, color.greenComponent + 0.25) }
                XCTAssertTrue(panel.defaultButtonCell === keep.cell)
                checked = true; keep.performClick(nil)
            }
            XCTAssertFalse(app.confirmClose()); XCTAssertTrue(app.dirty); XCTAssertTrue(checked)
        }
    }
    @MainActor func testExplicitlyDisabledCloseReminderDoesNotBlockClosing() {
        let app = WebApp()
        app.manifest = Manifest(id: "official.translator", name: "Translator", runtime: "web", entry: "index.html", capabilities: [])
        app.manifest?.preparesClose = false; app.dirty = true; app.confirmBeforeClosing = true
        XCTAssertTrue(app.confirmClose(testDecision: "cancel"))
    }
    @MainActor func testClipboardAcceptsOnlyBoundedPlainText() throws {
        let board = NSPasteboard(name: NSPasteboard.Name("zbox-translator-test-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        board.clearContents(); XCTAssertThrowsError(try WebApp.readPlainText(board))
        board.setString("  \n", forType: .string); XCTAssertThrowsError(try WebApp.readPlainText(board))
        board.setString("你好\nHello", forType: .string); XCTAssertEqual(try WebApp.readPlainText(board), "你好\nHello")
        board.setString(String(repeating: "a", count: 3001), forType: .string); XCTAssertThrowsError(try WebApp.readPlainText(board))
        board.clearContents(); board.setString("file caption", forType: .string); board.setString("file:///tmp/example", forType: .fileURL)
        XCTAssertThrowsError(try WebApp.readPlainText(board))
        board.clearContents(); board.setString("image caption", forType: .string); board.setData(Data([0]), forType: .png)
        XCTAssertThrowsError(try WebApp.readPlainText(board))
    }
    func testPersonalKeyRoundTripAndIsolation() throws {
        let plugin = "test.translator." + UUID().uuidString.lowercased(), key = "glm"
        defer { try? PluginCredentials.delete(plugin, key) }
        XCTAssertNil(try PluginCredentials.read(plugin, key))
        try PluginCredentials.save(plugin, key, value: "synthetic-test-value")
        XCTAssertTrue(PluginCredentials.contains(plugin, key))
        XCTAssertEqual(try PluginCredentials.read(plugin, key), "synthetic-test-value")
        XCTAssertNil(try PluginCredentials.read(plugin + ".other", key))
        try PluginCredentials.save(plugin, key, value: "replacement-test-value")
        XCTAssertEqual(try PluginCredentials.read(plugin, key), "replacement-test-value")
        try PluginCredentials.deleteAll(plugin)
        XCTAssertFalse(PluginCredentials.contains(plugin, key))
    }
    @MainActor func testClipboardGrantOnlyForOptedInHumanOpen() throws {
        let app = WebApp()
        app.manifest = Manifest(id: "example.translator", name: "Translator", runtime: "web", entry: "index.html", capabilities: ["clipboard.readText"])
        app.notifyOpen(Message("open", id: "human", ["userInitiated":"true"]))
        XCTAssertNil(app.clipboardGrant)
        app.settings = ["readClipboardOnOpen":"true"]
        app.notifyOpen(Message("open", id: "human", ["userInitiated":"true"]))
        XCTAssertEqual(app.clipboardGrant, "human")
        app.notifyOpen(Message("open", id: "agent", ["userInitiated":"false"]))
        XCTAssertNil(app.clipboardGrant)
        app.notifyOpen(Message("open", id: "unspecified"))
        XCTAssertNil(app.clipboardGrant)
        app.notifyOpen(Message("open", id: "new-human", ["userInitiated":"true"]))
        XCTAssertEqual(app.clipboardGrant, "new-human")
    }
    func endpoint(_ json: String) throws -> WebRequestEndpoint { try JSONDecoder().decode(WebRequestEndpoint.self, from: Data(json.utf8)) }
    func testExactEndpointsBoundedPayloadAndFixedModels() throws {
        let rule = try endpoint(#"{"id":"glm","url":"https://example.com/chat","method":"POST","credential":"glm","jsonModels":["free"],"headers":{"Content-Type":"application/json"}}"#)
        let valid = try rule.request(query: [:], body: #"{"model":"free","stream":false}"#)
        XCTAssertEqual(valid.httpMethod, "POST"); XCTAssertNil(valid.value(forHTTPHeaderField: "Authorization"))
        for body in [#"{"model":"paid"}"#, #"{"model":"free","stream":true}"#, "{}", "not JSON", String(repeating: "x", count: 65_537)] {
            XCTAssertThrowsError(try rule.request(query: [:], body: body))
        }
        XCTAssertThrowsError(try rule.request(query: ["text":"private text"], body: #"{"model":"free"}"#))
        for url in ["http://example.com/chat", "https://name:password@example.com/chat", "https://example.com/chat?key=secret", "https://example.com:8443/chat"] {
            var invalid = rule; invalid.url = url; XCTAssertThrowsError(try invalid.validate())
        }
        for headers in [["Authorization":"Bearer embedded"], ["Cookie":"shared=browser"], ["Origin":"value\r\nInjected: yes"]] {
            var invalid = rule; invalid.headers = headers; XCTAssertThrowsError(try invalid.validate())
        }
        var get = rule; get.method = "GET"; XCTAssertThrowsError(try get.validate())
    }
    func testNewCapabilitiesRequireNewHostAndValidManifest() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("WebTools/translator/manifest.json")
        var manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: source))
        XCTAssertNoThrow(try manifest.validateWebConfiguration())
        XCTAssertNotNil(PluginCompatibility.issue(manifest, hostVersion: "0.7.7"))
        XCTAssertNotNil(PluginCompatibility.issue(manifest, hostVersion: "0.8.6"))
        XCTAssertNil(PluginCompatibility.issue(manifest, hostVersion: "0.9.0"))
        manifest.web?.requestEndpoints = []
        XCTAssertNoThrow(try manifest.validateWebConfiguration())
        var incomplete = Manifest(id: "test.models", name: "Models", runtime: "web", entry: "index.html", capabilities: ["network.request"])
        incomplete.minimumHostVersion = "0.9.0"; incomplete.web = manifest.web
        XCTAssertThrowsError(try incomplete.validateWebConfiguration())
        manifest.web?.userConfiguredModels = false
        XCTAssertThrowsError(try manifest.validateWebConfiguration())
        manifest.web?.userConfiguredModels = true
        manifest.minimumHostVersion = "0.7.7"; XCTAssertThrowsError(try manifest.validateWebConfiguration())
        manifest.minimumHostVersion = "0.8.0"; manifest.web?.requestEndpoints = []; XCTAssertThrowsError(try manifest.validateWebConfiguration())
    }
    @MainActor func testNativeCredentialInjectionAndPostRedirectDenial() async throws {
        let plugin = "test.translator." + UUID().uuidString.lowercased()
        try PluginCredentials.save(plugin, "glm", value: "synthetic-test-value")
        defer { try? PluginCredentials.deleteAll(plugin); TranslationHTTPFixture.observed = nil; TranslationHTTPFixture.hold = false }
        let config = try JSONDecoder().decode(WebConfiguration.self, from: Data(#"{"networkResources":["https://example.com/other"]}"#.utf8))
        let rule = try endpoint(#"{"id":"glm","url":"https://example.com/chat","method":"POST","credential":"glm","jsonModels":["free"]}"#)
        for redirect in [false, true] {
            let received = expectation(description: "native request"), finished = expectation(description: "completed")
            TranslationHTTPFixture.hold = redirect
            TranslationHTTPFixture.observed = { request in
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic-test-value")
                XCTAssertEqual(request.httpMethod, "POST"); XCTAssertEqual(request.url?.absoluteString, rule.url)
                received.fulfill()
            }
            let task = WebNetworkRequest(configuration: config, protocols: [TranslationHTTPFixture.self])
            task.start(endpoint: rule, plugin: plugin, query: [:], body: #"{"model":"free"}"#) { result in
                switch result {
                case .success(let body): XCTAssertFalse(redirect); XCTAssertEqual(body["text"] as? String, "{}")
                case .failure(let error): XCTAssertTrue(redirect); XCTAssertEqual((error as? WebServiceError)?.code, "redirect_denied")
                }
                finished.fulfill()
            }
            await fulfillment(of: [received], timeout: 5)
            if redirect {
                // Even an otherwise permitted GET destination must not receive a model POST redirect.
                let session = URLSession.shared, request = URLRequest(url: URL(string: "https://example.com/other")!)
                let response = HTTPURLResponse(url: URL(string: rule.url)!, statusCode: 307, httpVersion: nil, headerFields: nil)!
                task.urlSession(session, task: session.dataTask(with: request), willPerformHTTPRedirection: response, newRequest: request) { XCTAssertNil($0) }
            }
            await fulfillment(of: [finished], timeout: 5)
        }
    }
}
