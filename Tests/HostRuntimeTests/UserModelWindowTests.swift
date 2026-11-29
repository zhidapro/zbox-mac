import AppKit
import Network
import XCTest
import ToolboxCore
@testable import zBox

@MainActor final class UserModelWindowTests: XCTestCase {
    func send(_ run: PluginRun, _ action: String, _ values: [String: String] = [:]) async -> Message {
        await withCheckedContinuation { continuation in run.send(Message(action, values)) { continuation.resume(returning: $0) } }
    }
    func evaluate(_ run: PluginRun, _ script: String) async -> String {
        let reply = await send(run, "web.evaluate", ["script": script])
        XCTAssertEqual(reply.action, "evaluated", reply.values.description)
        return reply.values["result"] ?? ""
    }
    func waitFor(_ run: PluginRun, _ script: String) async throws {
        for _ in 0..<50 {
            if await evaluate(run, "Boolean(\(script))") == "1" { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("Window condition did not become true: \(script)")
    }
    func testRealTranslatorWindowUsesConfiguredNativeEndpointAndPreservesDraft() async throws {
        _ = NSApplication.shared
        let oldTesting = ProcessInfo.processInfo.environment["TOOLBOX_TESTING"]
        setenv("TOOLBOX_TESTING", "1", 1)
        defer { if let oldTesting { setenv("TOOLBOX_TESTING", oldTesting, 1) } else { unsetenv("TOOLBOX_TESTING") } }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice)
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.9.0")
        let id = "official.translator", package = host.runtime.package("official.translator")
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("WebTools")
        try FileManager.default.createDirectory(at: package.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sources.appendingPathComponent("translator"), to: package)
        try FileManager.default.copyItem(at: sources.appendingPathComponent("shared/skin.css"), to: package.appendingPathComponent("skin.css"))
        host.runtime.manifests[id] = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: package.appendingPathComponent("manifest.json")))
        host.runtime.states[id] = PluginState(installed: true, enabled: true)
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("WebContainer")
        let run = try PluginRun(entry: executable, directory: root, windowStateDirectory: host.runtime.businessRoot(id).appendingPathComponent("window-state"))
        defer { if run.process.isRunning { run.process.terminate() }; host.runtime.runs[id] = nil }
        host.runtime.runs[id] = run
        _ = await send(run, "settings", host.runtime.settingsValues(id))
        run.send(Message("context", ["skin":"classic", "theme":"light", "language":"zh-CN"]))
        let opened = expectation(description: "Home opens translator")
        run.onEvent = { message in if message.action == "opened" { opened.fulfill() } }
        host.launchHomeTool(id); await fulfillment(of: [opened], timeout: 15); run.onEvent = nil
        let defaults = await evaluate(run, "document.getElementById('services').textContent")
        XCTAssertTrue(defaults.contains("有道")); XCTAssertFalse(defaults.contains("Bing")); XCTAssertFalse(defaults.contains("GLM"))

        let listener = try NWListener(using: .tcp, on: .any), queue = DispatchQueue(label: "model-window-fixture")
        let ready = expectation(description: "Local model ready"), received = expectation(description: "Real web-to-native request")
        listener.newConnectionHandler = { peer in
            peer.start(queue: queue)
            final class Buffer: @unchecked Sendable { var data = Data() }
            let buffer = Buffer()
            @Sendable func read() {
                peer.receive(minimumIncompleteLength: 1, maximumLength: 65536) { bytes, _, ended, error in
                    if let bytes { buffer.data.append(bytes) }
                    guard let separator = buffer.data.range(of: Data("\r\n\r\n".utf8)) else { if !ended && error == nil { read() }; return }
                    let header = String(decoding: buffer.data[..<separator.lowerBound], as: UTF8.self)
                    let length = header.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }.flatMap { Int($0.split(separator: ":").last!.trimmingCharacters(in: .whitespaces)) } ?? 0
                    guard buffer.data.count - separator.upperBound >= length else { if !ended && error == nil { read() }; return }
                    XCTAssertTrue(header.contains("POST /v1/chat/completions HTTP/1.1")); XCTAssertFalse(header.contains("Authorization:"))
                    let body = try? JSONSerialization.jsonObject(with: buffer.data[separator.upperBound...]) as? [String: Any]
                    XCTAssertEqual(body?["model"] as? String, "fixture-model")
                    XCTAssertTrue(String(decoding: buffer.data, as: UTF8.self).contains("Hello local model")); received.fulfill()
                    let reply = #"{"choices":[{"message":{"content":"你好，本机模型。"},"finish_reason":"stop"}]}"#
                    peer.send(content: Data("HTTP/1.1 200 OK\r\nContent-Length: \(reply.utf8.count)\r\n\r\n\(reply)".utf8), completion: .contentProcessed { _ in peer.cancel() })
                }
            }
            read()
        }
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }; listener.start(queue: queue)
        defer { listener.cancel() }; await fulfillment(of: [ready], timeout: 5)
        let store = UserModelStore(plugin: id, root: host.runtime.businessRoot(id))
        var model = UserModelEndpoint(); model.name = "本机测试模型"; model.model = "fixture-model"; model.authentication = "none"
        model.url = "http://127.0.0.1:\(try XCTUnwrap(listener.port).rawValue)/v1/chat/completions"
        model = try store.save(model, secret: nil)
        var settings = try store.settings(); settings["channels"] = model.id
        try JSONEncoder().encode(settings).write(to: store.root.appendingPathComponent("settings.json"))
        _ = await send(run, "settings", host.runtime.settingsValues(id))
        _ = await evaluate(run, "document.getElementById('input').value='Hello local model'; document.getElementById('input').dispatchEvent(new Event('input')); document.getElementById('translate').click(); null")
        await fulfillment(of: [received], timeout: 10)
        try await waitFor(run, "document.getElementById('results').textContent.includes('你好，本机模型。')")
        let originalWindow = await send(run, "inspect")
        for (skin,theme,language) in [("classic","light","zh-CN"),("classic","dark","en"),("clear-sky","light","zh-CN"),("clear-sky","dark","en")] {
            run.send(Message("context", ["skin":skin,"theme":theme,"language":language]))
            _ = await send(run, "web.window", ["width":"800","height":"840"])
            try await waitFor(run, "document.documentElement.dataset.theme === '\(theme)'")
            let draft = await evaluate(run, "document.getElementById('input').value")
            XCTAssertEqual(draft, "Hello local model")
            if let path = ProcessInfo.processInfo.environment["ZBOX_MODEL_REVIEW_DIR"] {
                let shot = await send(run, "web.screenshot", ["path":URL(fileURLWithPath: path).appendingPathComponent("translator-\(skin)-\(theme).png").path])
                XCTAssertEqual(shot.action, "exported")
            }
        }
        let reopened = expectation(description: "Shortcut reuses translator")
        run.onEvent = { if $0.action == "opened" { reopened.fulfill() } }
        host.performShortcut(id); await fulfillment(of: [reopened], timeout: 5); run.onEvent = nil
        let reused = await send(run, "inspect"); XCTAssertEqual(reused.values["windowNumber"], originalWindow.values["windowNumber"])
        try store.delete(model.id); _ = await send(run, "settings", host.runtime.settingsValues(id))
        try await waitFor(run, "document.getElementById('translate').disabled")
        let empty = await evaluate(run, "document.getElementById('services').textContent")
        XCTAssertTrue(empty.contains("No services selected")); XCTAssertFalse(empty.contains("Youdao"))
        let stopped = expectation(description: "Container stops")
        run.stop { stopped.fulfill() }; await fulfillment(of: [stopped], timeout: 5)
        host.runtime.runs[id] = nil; host.runtime.states[id]?.enabled = false; host.launchHomeTool(id); host.performShortcut(id)
        XCTAssertNil(host.runtime.runs[id]); XCTAssertEqual(host.runtime.states[id]?.enabled, false)
    }
}
