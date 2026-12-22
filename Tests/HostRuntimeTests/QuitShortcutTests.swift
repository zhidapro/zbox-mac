import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class QuitShortcutTests: XCTestCase {
    @MainActor func testPluginCloseVetoCancelsQuitWithoutStoppingPlugin() async throws {
        try await verifyCloseVeto(forUpdate: false)
    }

    @MainActor func testOfficialEditorVetoCancelsHostUpdate() async throws {
        try await verifyCloseVeto(forUpdate: true)
    }

    @MainActor private func verifyCloseVeto(forUpdate: Bool) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let entry = root.appendingPathComponent("veto.sh")
        let script = #"""
        #!/bin/sh
        printf '%s\n' '{"version":1,"id":"ready","action":"ready","values":{}}'
        IFS= read -r request
        request_id=$(printf '%s' "$request" | sed -E 's/.*"id":"([^"]+)".*/\1/')
        printf '{"version":1,"id":"%s","action":"close.prepared","values":{"allowed":"false"}}\n' "$request_id"
        IFS= read -r stop
        """#
        try script.write(to: entry, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: entry.path)
        let host = HostApp()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        var manifest = Manifest(id: forUpdate ? "official.json" : "dev.veto", name: "Unsaved editor", runtime: "native", entry: "veto.sh", capabilities: [])
        manifest.preparesClose = true
        let run = try PluginRun(entry: entry, directory: root, windowStateDirectory: root)
        defer { if run.process.isRunning { run.process.terminate() } }
        host.runtime.manifests[manifest.id] = manifest; host.runtime.runs[manifest.id] = run
        let cancelled = expectation(description: "Quit cancelled by unsaved editor")
        host.quit(forUpdate: forUpdate, cancelled: { cancelled.fulfill() })
        await fulfillment(of: [cancelled], timeout: 5)
        XCTAssertFalse(host.quitting); XCTAssertFalse(host.exitApproved)
        XCTAssertFalse(host.runtime.stoppingForExit)
        XCTAssertTrue(run.process.isRunning)
        XCTAssertTrue(host.runtime.runs[manifest.id] === run)
    }

    @MainActor func testPreferencesRefreshKeepsTheSameStatusItemUntilDisabled() throws {
        _ = NSApplication.shared
        let previous = NSApp.mainMenu
        let host = HostApp()
        defer {
            if let status = host.status { NSStatusBar.system.removeStatusItem(status) }
            NSApp.mainMenu = previous
        }
        host.preferences.language = "zh-CN"
        host.setupMenu()
        let original = try XCTUnwrap(host.status)
        XCTAssertEqual(original.menu?.items.last?.title, "退出ZBox")

        host.preferences.language = "en"
        host.setupMenu()
        XCTAssertTrue(host.status === original)
        XCTAssertEqual(host.status?.menu?.items.last?.title, "Quit ZBox")

        host.preferences.menuBar = false
        host.setupMenu()
        XCTAssertNil(host.status)
        host.preferences.menuBar = true
        host.setupMenu()
        XCTAssertNotNil(host.status?.menu)
    }

    @MainActor func testCommandQUsesNormalQuitWithOrWithoutStatusIcon() throws {
        _ = NSApplication.shared
        let previous = NSApp.mainMenu
        defer { NSApp.mainMenu = previous }
        let host = HostApp()
        defer { if let status = host.status { NSStatusBar.system.removeStatusItem(status) } }
        for visible in [false, true] {
            NSApp.mainMenu = nil
            host.preferences.menuBar = visible
            host.setupMenu()
            let items = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] } ?? []
            let quit = try XCTUnwrap(items.first { $0.keyEquivalent == "q" })
            XCTAssertEqual(quit.keyEquivalentModifierMask, .command)
            XCTAssertEqual(quit.action, #selector(HostApp.quitMenu))
            XCTAssertTrue(quit.target === host)
        }
    }
}
