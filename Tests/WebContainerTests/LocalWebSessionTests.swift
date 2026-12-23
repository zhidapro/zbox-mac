import XCTest
import WebKit
import ToolboxCore
@testable import WebContainer

final class LocalWebSessionTests: XCTestCase {
    private func fixture() throws -> LocalWebPolicy {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = temp.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: temp) }
        let manifest = """
        {
          "id":"example.demo", "schemaVersion":3, "name":"Example", "version":"1.0.0",
          "publisher":{"name":"Test"}, "hostProtocol":1, "minimumHostVersion":"2.0.5",
          "runtime":"web", "entry":"index.html", "platforms":["macos"],
          "icon":"main.png", "hoverIcon":"hover.png",
          "web":{"bridgeVersion":1,"storageDirectories":["drafts"]},
          "capabilities":["clipboard.writeText","settings.read","settings.open","storage.writeText","file.export"],
          "purposes":{"clipboard.writeText":"Copy", "settings.read":"Preferences", "settings.open":"Configure",
                      "storage.writeText":"Drafts", "file.export":"Save"},
          "integration":{"settings":[
              {"key":"trim","title":"Trim","type":"boolean","default":true,"group":"basic"},
              {"key":"width","title":"Width","type":"integer","default":3,"minimum":1,"maximum":8,"group":"basic"}
          ]}
        }
        """
        try Data(manifest.utf8).write(to: root.appendingPathComponent("manifest.json"))
        try Data("<!doctype html><script src=\"main.js\"></script>".utf8).write(to: root.appendingPathComponent("index.html"))
        try Data("window.loaded = true".utf8).write(to: root.appendingPathComponent("main.js"))
        return try LocalWebPolicy(pluginID: "example.demo", root: root, businessRoot: temp.appendingPathComponent("data"),
                                  indexDigest: LocalWebIndex(root: root).digest,
                                  granted: ["settings.read", "settings.open", "clipboard.writeText", "file.export"])
    }

    @MainActor func testLocalPageRequiresMatchingPolicyAndIndexedBytes() throws {
        let policy = try fixture()
        let app = WebApp()
        XCTAssertThrowsError(try app.open(Message("open", ["root": policy.root.path])))
        XCTAssertNil(app.web)
        let session = try LocalWebSession(LocalWebPolicy(values: policy.values()))
        let handler = try LocalWebResources(session: session)
        let html = try handler.response(for: URLRequest(url: handler.entry))
        let response = try XCTUnwrap(html.0 as? HTTPURLResponse)
        XCTAssertEqual(response.mimeType, "text/html")
        XCTAssertEqual(response.value(forHTTPHeaderField: "X-DNS-Prefetch-Control"), "off")
        let csp = try XCTUnwrap(response.value(forHTTPHeaderField: "Content-Security-Policy"))
        for clause in ["default-src 'none'", "connect-src 'none'", "frame-src 'none'", "worker-src 'none'"] {
            XCTAssertTrue(csp.contains(clause))
        }
        let script = URLRequest(url: handler.entry.deletingLastPathComponent().appendingPathComponent("main.js"))
        XCTAssertEqual(try handler.response(for: script).0.mimeType, "text/javascript")
        for value in ["https://app/index.html", "file:///tmp/index.html", "zbox-local://another/index.html",
                      "zbox-local://app/other.html", "zbox-local://app/missing.js"] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertThrowsError(try handler.response(for: URLRequest(url: url)))
        }
        try Data("window.loaded = null".utf8).write(to: policy.root.appendingPathComponent("main.js"))
        XCTAssertThrowsError(try handler.response(for: script))
        XCTAssertThrowsError(try LocalWebSession(policy))
        session.revoke()
        XCTAssertThrowsError(try handler.response(for: URLRequest(url: handler.entry)))
    }

    func testTypedAndFilteredSettingsAndSessionRenewal() throws {
        var policy = try fixture()
        let session = try LocalWebSession(policy)
        let settings = session.publicSettings(["trim": "false", "width": "5", "credential.model": "secret", "hidden": "old"])
        XCTAssertEqual(Set(settings.keys), ["trim", "width"])
        XCTAssertEqual(settings["trim"] as? Bool, false)
        XCTAssertEqual(settings["width"] as? Int, 5)
        XCTAssertEqual(session.publicSettings(["width": "99"])["width"] as? Int, 3)
        let other = try fixture()
        XCTAssertThrowsError(try session.update(other))
        policy.expires = policy.expires.addingTimeInterval(60)
        XCTAssertFalse(try session.update(policy))
        policy.granted.remove("settings.read")
        XCTAssertThrowsError(try session.update(policy))
        policy.revision += 1
        XCTAssertTrue(try session.update(policy))
        XCTAssertTrue(session.publicSettings(["trim": "true"]).isEmpty)
        policy.revision -= 1
        XCTAssertThrowsError(try session.update(policy))
        policy.revision += 2
        policy.granted.insert("network.request")
        XCTAssertThrowsError(try session.update(policy))
        XCTAssertThrowsError(try LocalWebSession(policy))
    }

    func testGrantsRequireForegroundRecentSingleUseGestureAndCurrentRevision() throws {
        var policy = try fixture()
        let file = policy.root.deletingLastPathComponent().appendingPathComponent("authorization")
        policy.authorizationFile = file
        try policy.authorizationStamp.write(to: file)
        let session = try LocalWebSession(policy)
        for name in ["settings.open", "clipboard.writeText", "file.save"] {
            XCTAssertThrowsError(try session.authorize(name, foreground: true, now: 1))
            session.recordGesture(now: 2)
            XCTAssertThrowsError(try session.authorize(name, foreground: false, now: 2))
            session.recordGesture(now: 3)
            XCTAssertThrowsError(try session.authorize(name, foreground: true, now: 10))
            session.recordGesture(now: 12)
            XCTAssertNoThrow(try session.authorize(name, foreground: true, now: 12))
            XCTAssertThrowsError(try session.authorize(name, foreground: true, now: 12))
        }
        for name in ["storage.writeText", "clipboard.readText", "network.fetch", "network.request", "file.choose",
                     "transfer.chunk", "archive.save", "clipboard.writeRichText", "network.image"] {
            XCTAssertThrowsError(try session.authorize(name, foreground: true))
        }
        try session.authorize("settings.read", foreground: false)
        policy.revision += 1
        try policy.authorizationStamp.write(to: file)
        XCTAssertFalse(session.active)
        XCTAssertThrowsError(try session.authorize("settings.read", foreground: true))
        XCTAssertTrue(try session.update(policy))
        XCTAssertTrue(session.active)
        session.revoke()
        XCTAssertThrowsError(try session.update(policy))
    }

    func testLocalSaveNamesAndReservedStoragePaths() throws {
        XCTAssertTrue(FileExport.validLocalExport("draft.txt"))
        XCTAssertTrue(FileExport.validLocalExport("图片.PNG"))
        for name in ["../test.txt", "test", "code.app", "test.pkg", "test.command", ".hidden.txt", "test.html"] {
            XCTAssertFalse(FileExport.validLocalExport(name))
        }
        let settings = try JSONDecoder().decode(WebConfiguration.self, from: Data(#"{"storageDirectories":["Window-State","Settings.json","drafts"]}"#.utf8))
        let policy = try fixture()
        let storage = WebStorage(root: policy.businessRoot, configuration: settings, local: true)
        for key in ["Window-State/session.json", "Settings.json/text"] {
            XCTAssertThrowsError(try storage.write(key, text: "forbidden"))
        }
        try storage.write("drafts/text", text: "old")
        XCTAssertThrowsError(try storage.write("drafts/text", text: "revoked") { false })
        XCTAssertEqual(try storage.read("drafts/text"), "old")
        try storage.write("drafts/text", text: "new")
        XCTAssertEqual(try storage.read("drafts/text"), "new")
        let other = policy.businessRoot.deletingLastPathComponent().appendingPathComponent("other")
        try FileManager.default.linkItem(at: policy.businessRoot.appendingPathComponent("drafts/text"), to: other)
        XCTAssertThrowsError(try storage.read("drafts/text"))
        XCTAssertThrowsError(try storage.write("drafts/text", text: "changed"))
    }
}
