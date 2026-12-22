import AppKit
import CryptoKit
import Foundation
import ToolboxCore
import XCTest
@testable import zBox

/// Exercise the public market path with a real signed directory and small Web archives.
private struct TestMarket {
    let root: URL
    var resources: URL { root.appendingPathComponent("Resources") }
    var mirror: URL { root.appendingPathComponent("apps/macos") }
    private let signer = Curve25519.Signing.PrivateKey()
    private let fm = FileManager.default

    init(_ test: XCTestCase) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        self.root = root
        test.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for directory in [resources.appendingPathComponent("Components/WebContainer.app"),
                          resources.appendingPathComponent("Market"), mirror] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try signer.publicKey.rawRepresentation.write(to: resources.appendingPathComponent("Market/public.key"))
    }

    func runtime() throws -> PluginRuntime {
        try PluginRuntime(dataRootOverride: root.appendingPathComponent("local"),
                          bundledRoot: resources.appendingPathComponent("Bundled"), hostVersionOverride: "1.1.2")
    }

    func package(_ id: String, _ version: String) -> URL {
        mirror.appendingPathComponent("packages/\(id)/\(version).zbox")
    }

    @MainActor func publish(_ versions: [String: String], for runtime: PluginRuntime) throws -> LightAppMarket {
        var releases = [[String: Any]]()
        for (index, id) in versions.keys.sorted().enumerated() {
            let version = try XCTUnwrap(versions[id])
            let path = package(id, version)
            let source = path.deletingLastPathComponent()
            try fm.createDirectory(at: source, withIntermediateDirectories: true)
            var manifest = Manifest(id: id, name: id, runtime: "web", entry: "index.html", capabilities: [], version: version)
            manifest.hostProtocol = 1
            manifest.platforms = ["macos"]
            let data = try JSONEncoder().encode(manifest)
            try data.write(to: source.appendingPathComponent("manifest.json"))
            try Data(version.utf8).write(to: source.appendingPathComponent("index.html"))
            let zip = Process()
            zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            zip.currentDirectoryURL = source
            zip.arguments = ["-q", path.path, "manifest.json", "index.html"]
            try zip.run()
            zip.waitUntilExit()
            XCTAssertEqual(zip.terminationStatus, 0)
            let archive = try Data(contentsOf: path)
            releases.append([
                "manifest": try JSONSerialization.jsonObject(with: data),
                "downloadURL": "https://zbox-app-1311786908.cos.ap-guangzhou.myqcloud.com/apps/macos/packages/\(id)/\(version).zbox",
                "bytes": archive.count,
                "sha256": SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined(),
                "recommended": true, "preselected": index == 0, "order": index, "notes": "", "screenshots": []
            ])
        }
        let now = Int(Date().timeIntervalSince1970)
        let content = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1, "serial": now, "publishedAt": now - 120, "expiresAt": now + 600, "releases": releases
        ])
        let signed = try JSONSerialization.data(withJSONObject: [
            "payload": content.base64EncodedString(), "signature": signer.signature(for: content).base64EncodedString()
        ])
        try signed.write(to: resources.appendingPathComponent("Market/catalog.json"))
        return LightAppMarket(runtime: runtime, resources: resources, download: MarketDownload(mirror: mirror))
    }
}

final class LightAppMarketTests: XCTestCase {
    @MainActor func testSelectionIsExplicitEvenWithALegacySeedAndRestarts() throws {
        let fixture = try TestMarket(self)
        let id = "official.diff"
        let runtime = try fixture.runtime()
        let market = try fixture.publish([id: "1.0.0"], for: runtime)
        try FileManager.default.copyItem(at: fixture.mirror.appendingPathComponent("packages"), to: runtime.defaults)
        let restarted = try fixture.runtime()
        XCTAssertTrue(restarted.needsWelcome)
        XCTAssertEqual(market.preselected, [id])
        XCTAssertTrue(restarted.states.isEmpty)
        XCTAssertTrue(market.progress.isEmpty)
        try restarted.finishWelcome()
        let skipped = try fixture.runtime()
        XCTAssertFalse(skipped.needsWelcome)
        XCTAssertTrue(skipped.states.isEmpty)
    }

    @MainActor func testBatchFailureDoesNotReinstallOrDowngradeOtherApps() async throws {
        let fixture = try TestMarket(self), runtime = try fixture.runtime()
        let a = "official.diff", b = "official.json", c = "official.sql", d = "official.timestamp"
        let old = try fixture.publish([a: "1.0.0", b: "1.0.0", c: "3.0.0"], for: runtime)
        let ready = expectation(description: "Initial Web apps")
        old.installAll([a, b, c]) { results in
            for result in results.values { if case .failure(let error) = result { XCTFail(error.localizedDescription) } }
            ready.fulfill()
        }
        await fulfillment(of: [ready], timeout: 10)
        runtime.setEnabled(b, false) { XCTAssertTrue($0) }
        let market = try fixture.publish([a: "2.0.0", b: "2.0.0", c: "1.0.0", d: "1.0.0"], for: runtime)
        XCTAssertEqual(market.updateIDs, [a, b])
        try FileManager.default.removeItem(at: fixture.package(a, "2.0.0"))
        let done = expectation(description: "Batch finished")
        market.installAll(market.updateIDs + [b]) { results in
            XCTAssertEqual(results.count, 2)
            if case .failure = results[a] {} else { XCTFail("Missing archive should fail") }
            if case .success = results[b] {} else { XCTFail("Other app should still update") }
            done.fulfill()
        }
        market.install(b) { if case .success = $0 { XCTFail("Duplicate request") } }
        await fulfillment(of: [done], timeout: 10)
        XCTAssertEqual(market.updateIDs, [a])
        XCTAssertEqual(runtime.states[a]?.version, "1.0.0")
        XCTAssertEqual(runtime.states[b]?.enabled, false)
        XCTAssertEqual(runtime.states[b]?.version, "2.0.0")
        XCTAssertEqual(runtime.states[c]?.version, "3.0.0")
        XCTAssertNil(runtime.states[d])
        XCTAssertTrue(runtime.runs.isEmpty)
    }

    @MainActor func testCancelAndEmptyBatchLeaveNoPayload() async throws {
        let fixture = try TestMarket(self), runtime = try fixture.runtime()
        let id = "official.diff", market = try fixture.publish([id: "1.0.0"], for: runtime)
        let done = expectation(description: "Cancelled transfer")
        market.installAll([]) { XCTAssertTrue($0.isEmpty) }
        market.install(id) { result in
            if case .failure(let error) = result { XCTAssertTrue(error is CancellationError) }
            else { XCTFail("Cancelled install completed") }
            done.fulfill()
        }
        market.cancel(id)
        await fulfillment(of: [done], timeout: 5)
        XCTAssertTrue(market.progress.isEmpty && market.failures.isEmpty)
        XCTAssertTrue(runtime.states.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: runtime.package(id).path))
    }

    @MainActor func testCloseRefusalKeepsRunningAppAndCurrentVersion() async throws {
        let fixture = try TestMarket(self), runtime = try fixture.runtime()
        let id = "official.json"
        let initial = try fixture.publish([id: "1.0.0"], for: runtime)
        let installed = expectation(description: "Initial install")
        initial.install(id) { _ in installed.fulfill() }
        await fulfillment(of: [installed], timeout: 5)
        XCTAssertEqual(runtime.states[id]?.version, "1.0.0")
        let update = try fixture.publish([id: "2.0.0"], for: runtime)
        // This pipe echoes prepareClose without granting permission.
        let run = try PluginRun(entry: URL(fileURLWithPath: "/bin/cat"), directory: fixture.root, windowStateDirectory: fixture.root)
        runtime.runs[id] = run
        run.ready = true
        let finished = expectation(description: "Close not approved")
        update.install(id) { result in
            if case .success = result { XCTFail("Unexpected overwrite") }
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertTrue(run.process.isRunning)
        XCTAssertFalse(run.stopping)
        XCTAssertTrue(runtime.changingPackages.isEmpty)
        XCTAssertEqual(runtime.states[id]?.version, "1.0.0")
        XCTAssertEqual(try String(contentsOf: runtime.package(id).appendingPathComponent("index.html"), encoding: .utf8), "1.0.0")
        let stopped = expectation(description: "Clean up test process")
        run.stop(forUpdate: true) { stopped.fulfill() }
        await fulfillment(of: [stopped], timeout: 5)
    }

    @MainActor func testCancelWhileWaitingForEditorCannotCommitOnLateReply() async throws {
        let fixture = try TestMarket(self), runtime = try fixture.runtime()
        let id = "official.diff"
        let initial = try fixture.publish([id: "1.0.0"], for: runtime)
        let installed = expectation(description: "Install prior version")
        initial.install(id) { _ in installed.fulfill() }
        await fulfillment(of: [installed], timeout: 5)
        let update = try fixture.publish([id: "2.0.0"], for: runtime)
        // Hold the request before delivery, equivalent to an editor still awaiting user input.
        let run = try PluginRun(entry: URL(fileURLWithPath: "/bin/cat"), directory: fixture.root, windowStateDirectory: fixture.root)
        defer { if run.process.isRunning { run.process.terminate() } }
        runtime.runs[id] = run
        let cancelled = expectation(description: "Stop waiting without terminating the editor")
        update.install(id) { result in
            if case .failure(let error) = result { XCTAssertTrue(error is CancellationError) }
            else { XCTFail("Unexpected commit") }
            cancelled.fulfill()
        }
        for _ in 0..<300 {
            if !run.queued.isEmpty { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let pending = try XCTUnwrap(run.queued.first)
        XCTAssertEqual(pending.action, "prepareClose")
        update.cancel(id)
        await fulfillment(of: [cancelled], timeout: 3)
        XCTAssertTrue(run.queued.isEmpty && run.replies.isEmpty)
        run.received(Message("close.prepared", id: pending.id, ["allowed": "true"]))
        XCTAssertTrue(run.process.isRunning && !run.stopping)
        XCTAssertTrue(update.progress.isEmpty && update.failures.isEmpty)
        XCTAssertTrue(runtime.changingPackages.isEmpty)
        XCTAssertEqual(runtime.states[id]?.version, "1.0.0")
    }

    @MainActor func testTransferStaysVisibleAcrossPagesAndSearchUsesSameTermsAfterInstall() async throws {
        _ = NSApplication.shared
        let fixture = try TestMarket(self), runtime = try fixture.runtime()
        let id = "official.json", host = HostApp()
        let market = try fixture.publish([id: "1.0.0"], for: runtime)
        try market.finishWelcome()
        host.runtime = runtime
        host.market = market
        let window = HostWindow(host: host)
        defer { window.close() }
        window.orderFront(nil)
        runtime.changed = { [weak window] in window?.render() }
        market.changed = { [weak window] in window?.marketChanged() }
        func views(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(views) }
        func button(_ action: String) throws -> NSButton {
            try XCTUnwrap(views(window.contentView!).first { $0.identifier?.rawValue == "market." + action + "." + id } as? NSButton)
        }

        let cancelled = expectation(description: "Cancel from My")
        market.install(id) { result in
            if case .failure(let error) = result { XCTAssertTrue(error is CancellationError) }
            else { XCTFail("The initial download should have been cancelled") }
            cancelled.fulfill()
        }
        XCTAssertNotNil(try button("cancel"))
        window.navigate("my")
        let cancel = try button("cancel")
        cancel.sendAction(cancel.action, to: cancel.target)
        await fulfillment(of: [cancelled], timeout: 5)
        XCTAssertNil(runtime.states[id])
        XCTAssertTrue(market.failures.isEmpty)

        window.navigate("home")
        window.homeQuery = "保留数字精度"
        window.updateHomeTools()
        let installed = expectation(description: "Install from a description match")
        market.changed = { [weak window, weak market] in
            window?.marketChanged()
            if market?.progress[id] == nil { installed.fulfill() }
        }
        let install = try button("install")
        install.sendAction(install.action, to: install.target)
        await fulfillment(of: [installed], timeout: 5)
        XCTAssertEqual(views(try XCTUnwrap(window.homeResults)).compactMap { ($0 as? LauncherTile)?.id }, [id])
        XCTAssertTrue(market.failures.isEmpty)
        XCTAssertTrue(runtime.runs.isEmpty)
    }
}
