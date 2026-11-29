import XCTest
import Network
@testable import ToolboxCore

final class UserModelTests: XCTestCase {
    func model(_ url: String = "https://example.com/v1/chat/completions") -> UserModelEndpoint {
        var value = UserModelEndpoint(); value.name = "My model"; value.url = url; value.model = "test-model"; return value
    }
    func testTemplatesAndDefaultsDoNotPreconfigureModels() throws {
        XCTAssertEqual(UserModelPreset.all.map(\.title), ["自定义接口", "DeepSeek", "GLM", "Kimi", "硅基流动", "百炼平台", "OpenAI", "本机Ollama"])
        XCTAssertEqual(UserModelEndpoint().authentication, "apiKey")
        XCTAssertTrue(try UserModelStore.configuration([:]).models.isEmpty)
        XCTAssertEqual(UserModelStore.translatorChannels([:], models: []), "youdao")
        XCTAssertEqual(UserModelStore.translatorChannels(["channels": ""], models: []), "")
        XCTAssertEqual(UserModelStore.translatorChannels(["channels": "glm47,glm4,spark,hunyuan"], models: []), "")
        XCTAssertEqual(UserModelStore.translatorChannels(["channels": "glm47,bing"], models: []), "bing")
        for preset in UserModelPreset.all.dropFirst() { XCTAssertNoThrow(try model(preset.url).validate()) }
    }
    func testURLsAndBodiesRemainBoundedAndCannotOverrideConfiguration() throws {
        for url in ["http://example.com/v1/chat", "https://name:password@example.com/chat", "https://example.com/chat?key=x", "https://example.com/chat#part", "https://example.com/", "file:///tmp/key", "https://example.com:0/chat", "https://example.com:65536/chat", "https://example.com/chat\r\nInjected: x"] {
            XCTAssertThrowsError(try model(url).validate(), url)
        }
        for url in ["https://example.com:8443/custom/chat", "http://127.0.0.1:11434/v1/chat/completions", "http://[::1]:11434/v1/chat/completions", "http://localhost:11434/v1/chat/completions"] { XCTAssertNoThrow(try model(url).validate()) }
        let value = model(), body = try value.sampleBody()
        XCTAssertNoThrow(try value.validateBody(body))
        var json = try JSONSerialization.jsonObject(with: Data(body.utf8)) as! [String: Any]
        for (key, replacement) in [("model", "another" as Any), ("stream", true), ("stream", 0), ("max_tokens", 5000), ("headers", ["Authorization": "x"]), ("messages", [["role": "tool", "content": "x"]])] {
            var changed = json; changed[key] = replacement
            XCTAssertThrowsError(try value.validateBody(String(data: JSONSerialization.data(withJSONObject: changed), encoding: .utf8)!))
        }
        json["messages"] = [["role": "user", "content": String(repeating: "x", count: 65537)]]
        XCTAssertThrowsError(try value.validateBody(String(data: JSONSerialization.data(withJSONObject: json), encoding: .utf8)!))
    }
    func testDNSPolicyExcludesPrivateMappedAndMetadataAddresses() throws {
        for address in ["127.0.0.1", "10.1.2.3", "172.16.0.1", "192.168.0.1", "169.254.169.254", "100.64.0.1", "0.0.0.0", "224.0.0.1", "::1", "::ffff:127.0.0.1", "fe80::1", "fc00::1", "2001:db8::1", "2002:7f00:1::1"] {
            XCTAssertFalse(UserModelRequest.permittedAddress(address, local: false), address)
        }
        XCTAssertTrue(UserModelRequest.permittedAddress("1.1.1.1", local: false))
        XCTAssertTrue(UserModelRequest.permittedAddress("2606:4700:4700::1111", local: false))
        XCTAssertTrue(UserModelRequest.permittedAddress("::1", local: true))
        XCTAssertFalse(UserModelRequest.permittedAddress("10.0.0.1", local: true))
        XCTAssertThrowsError(try UserModelRequest.resolve(model("https://192.168.1.1/chat").target()))
        let local = try UserModelRequest.resolve(model("http://localhost/chat").target())
        XCTAssertTrue(UserModelRequest.permittedAddress(local.host, local: true))
        XCTAssertNil(local.proxy)
    }
    func testSyntheticDNSUsesLoopbackProxyOnlyForKnownHTTPSProviders() throws {
        let proxy = NWEndpoint.hostPort(host: "127.0.0.1", port: 7890)
        let deepSeek = try model("https://api.deepseek.com/chat/completions").target()
        let synthetic = [(AF_INET, "198.18.0.27")]
        XCTAssertFalse(UserModelRequest.permittedAddress(synthetic[0].1, local: false))
        let route = try UserModelRequest.route(for: deepSeek, addresses: synthetic) { proxy }
        XCTAssertEqual(route.host, "api.deepseek.com")
        XCTAssertEqual(route.proxy, proxy)

        let direct = try UserModelRequest.route(for: deepSeek, addresses: [(AF_INET, "1.1.1.1")]) { proxy }
        XCTAssertEqual(direct.host, "1.1.1.1")
        XCTAssertNil(direct.proxy)

        XCTAssertThrowsError(try UserModelRequest.route(for: deepSeek, addresses: synthetic) { nil })
        XCTAssertThrowsError(try UserModelRequest.route(for: deepSeek, addresses: synthetic + [(AF_INET, "192.168.1.1")]) { proxy })
        for url in ["https://api.deepseek.com.example.com/chat", "https://api.deepseek.com:8443/chat", "https://198.18.0.27/chat", "http://localhost/chat"] {
            let target = try model(url).target()
            XCTAssertThrowsError(try UserModelRequest.route(for: target, addresses: synthetic) { proxy }, url)
        }
    }
    func testStoreTransactionsRevisionsAndCredentialCleanup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var secrets: [String: String] = [:], failWrite = false, failDelete = false
        let store = UserModelStore(plugin: "official.translator", root: root, readKey: { secrets[$0 + ":" + $1] }, saveKey: { secrets[$0 + ":" + $1] = $2 }, deleteKey: {
            if failDelete { throw UserModelError("test_failure") }; secrets.removeValue(forKey: $0 + ":" + $1)
        }, writeFile: { if failWrite { throw UserModelError("test_failure") }; try $0.write(to: $1, options: .atomic) })
        var first = try store.save(model(), secret: "synthetic-only")
        XCTAssertEqual(try store.settings()["channels"], "youdao"); XCTAssertEqual(first.revision, 1)
        XCTAssertEqual(try store.secret(for: first), "synthetic-only"); XCTAssertEqual(secrets.count, 1)
        let page = first.pageValue(keyAvailable: true)
        XCTAssertNil(page["credential"]); XCTAssertFalse(String(describing: page).contains("synthetic-only"))
        XCTAssertFalse(try String(contentsOf: root.appendingPathComponent("settings.json"), encoding: .utf8).contains("synthetic-only"))
        first.name = "Renamed"; first = try store.save(first, secret: nil); XCTAssertEqual(first.revision, 1)
        var changed = first; changed.url = "https://other.example.com/chat"
        XCTAssertThrowsError(try store.save(changed, secret: nil))
        failWrite = true; XCTAssertThrowsError(try store.save(changed, secret: "replacement")); failWrite = false
        XCTAssertEqual(try store.models().first, first); XCTAssertEqual(secrets.count, 1)
        changed = try store.save(changed, secret: "replacement"); XCTAssertEqual(changed.revision, 2)
        XCTAssertThrowsError(try store.resolve(first.id, revision: 1))
        failDelete = true; XCTAssertThrowsError(try store.cleanupCredentials())
        XCTAssertEqual(try store.secret(for: changed), "replacement")
        failDelete = false; try store.cleanupCredentials(); XCTAssertEqual(secrets.count, 1)
        var values = try store.settings(); values["channels"] = changed.id
        try JSONEncoder().encode(values).write(to: root.appendingPathComponent("settings.json"))
        changed = try store.save(changed, secret: nil, removeKey: true)
        XCTAssertNil(changed.credential); XCTAssertEqual(try store.settings()["channels"], "")
        try store.cleanupCredentials(); XCTAssertTrue(secrets.isEmpty)
        try store.delete(changed.id); XCTAssertTrue(try store.models().isEmpty)
        XCTAssertEqual(try store.settings()["channels"], "")
    }
    func testMigrationPreservesPreferencesAndDoesNotReadOrDeleteOldCredentials() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
        let original = ["channels": "glm47,bing", "defaultTarget": "ja", "readClipboardOnOpen": "true"]
        try JSONEncoder().encode(original).write(to: root.appendingPathComponent("settings.json"))
        let store = UserModelStore(plugin: "official.translator", root: root, readKey: { _, _ in XCTFail("Migration must not read credentials"); return nil }, deleteKey: { _, _ in XCTFail("Migration must not delete credentials") })
        try store.migrateTranslator(); try store.migrateTranslator()
        var expected = original; expected["channels"] = "bing"
        XCTAssertEqual(try store.settings(), expected); XCTAssertTrue(try store.models().isEmpty)
    }
    func testMalformedModelConfigurationNeverSilentlyOverwritesData() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("settings.json"), raw = try JSONEncoder().encode(["userModels": "broken"])
        try raw.write(to: path); let store = UserModelStore(plugin: "official.translator", root: root)
        XCTAssertThrowsError(try store.save(model(), secret: nil)); XCTAssertEqual(try Data(contentsOf: path), raw)
    }
    func testFailedKeyWriteAndModelLimitPreserveSavedData() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = UserModelStore(plugin: "test.models", root: root, saveKey: { _, _, _ in throw UserModelError("key_write_failed") })
        XCTAssertThrowsError(try store.save(model(), secret: "synthetic-only"))
        XCTAssertTrue(try store.models().isEmpty)
        for _ in 0..<8 { var value = model(); value.authentication = "none"; try store.save(value, secret: nil) }
        let before = try Data(contentsOf: root.appendingPathComponent("settings.json"))
        var extra = model(); extra.authentication = "none"
        XCTAssertThrowsError(try store.save(extra, secret: nil))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("settings.json")), before)
    }
    @MainActor func testPublicHTTPSHandshakeWhenExplicitlyEnabled() async throws {
        guard ProcessInfo.processInfo.environment["ZBOX_MODEL_HTTPS_SMOKE"] == "1" else { throw XCTSkip("Opt-in public TLS check; no account key is used") }
        var value = model("https://api.deepseek.com/chat/completions"); value.authentication = "none"; value.timeout = 15
        let finished = expectation(description: "Public HTTPS responds"), request = UserModelRequest()
        request.start(model: value, body: try value.sampleBody(), secret: nil) { result in
            do { let response = try result.get(); XCTAssertTrue([401, 403].contains(response.status), "Expected authentication denial, received \(response.status)") }
            catch { XCTFail("Public HTTPS failed: \(error)") }
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 20)
    }
    func testHTTPFramingRejectsTruncationOversizeRedirectsAndStripsErrorProse() throws {
        let body = #"{"choices":[{"message":{"content":"你好"},"finish_reason":"stop"}]}"#
        func wire(_ headers: String, _ body: String) -> Data { Data((headers + "\r\n\r\n" + body).utf8) }
        let fixed = wire("HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)", body)
        XCTAssertEqual(try ModelHTTPResponse.parse(fixed, complete: false)?.translation(), "你好")
        XCTAssertNil(try ModelHTTPResponse.parse(fixed.dropLast(), complete: false))
        XCTAssertThrowsError(try ModelHTTPResponse.parse(fixed.dropLast(), complete: true))
        let chunk = wire("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked", String(body.utf8.count, radix: 16) + "\r\n" + body + "\r\n0\r\n\r\n")
        XCTAssertEqual(try ModelHTTPResponse.parse(chunk, complete: false)?.translation(), "你好")
        for data in [wire("HTTP/1.1 307 Redirect\r\nLocation: https://other.com", ""), wire("HTTP/1.1 200 OK\r\nContent-Length: 9999999", ""), wire("HTTP/1.1 200 OK\r\nContent-Length: 1\r\nContent-Length: 3", "abc"), wire("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked", "1\r\naBAD"), wire("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 0", "0\r\n\r\n")] {
            XCTAssertThrowsError(try ModelHTTPResponse.parse(data, complete: true))
        }
        let reply = try XCTUnwrap(ModelHTTPResponse.parse(wire("HTTP/1.1 403 Forbidden", #"{"error":{"code":"blocked","message":"secret: user input"}}"#), complete: true))
        XCTAssertEqual(reply.status, 403); XCTAssertFalse(reply.text.contains("secret")); XCTAssertTrue(reply.text.contains("blocked"))
    }
    @MainActor func testNativeLoopbackRequestAndCancellation() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters), ready = expectation(description: "listener")
        let queue = DispatchQueue(label: "model-test-server")
        listener.newConnectionHandler = { $0.cancel() }
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
            if case .failed(let error) = state { XCTFail("Listener failed: \(error)"); ready.fulfill() }
        }; listener.start(queue: queue)
        defer { listener.cancel() }
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port).rawValue, received = expectation(description: "request"), done = expectation(description: "translation")
        let body = #"{"choices":[{"message":{"content":"你好"}}]}"#
        final class Peers: @unchecked Sendable { var values: [NWConnection] = [] }
        let peers = Peers()
        listener.newConnectionHandler = { connection in
            peers.values.append(connection); connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let request = String(data: data ?? Data(), encoding: .utf8) ?? ""
                XCTAssertTrue(request.contains("POST /v1/chat/completions HTTP/1.1")); XCTAssertTrue(request.contains("Authorization: Bearer synthetic-only"))
                received.fulfill()
                connection.send(content: Data("HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let value = model("http://127.0.0.1:\(port)/v1/chat/completions"), request = UserModelRequest()
        request.start(model: value, body: try value.sampleBody(), secret: "synthetic-only") { result in
            XCTAssertEqual(try? result.get().translation(), "你好"); done.fulfill()
        }
        await fulfillment(of: [received, done], timeout: 5)
        listener.newConnectionHandler = { connection in peers.values.append(connection); connection.start(queue: queue) }
        let cancelled = expectation(description: "cancelled"), second = UserModelRequest()
        second.start(model: value, body: try value.sampleBody(), secret: "synthetic-only") { result in
            guard case .failure(let error) = result else { XCTFail("Expected cancellation"); cancelled.fulfill(); return }
            XCTAssertEqual((error as? UserModelError)?.code, "cancelled"); cancelled.fulfill()
        }
        second.cancel(); await fulfillment(of: [cancelled], timeout: 5)
        queue.sync { peers.values.forEach { $0.cancel() } }
    }
}
