import AppKit
import PromptLibraryCore
import ToolboxCore
import ToolboxUI
import XCTest
@testable import zBox

@MainActor
final class PromptLibraryEntryTests: XCTestCase {
    private let id = "official.prompt-library"

    private func makeHost(executable: Bool = false) throws -> HostApp {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bundled = root.appendingPathComponent("Bundled"), source = bundled.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        var manifest = Manifest(id: id, name: "提示词库", runtime: "native", entry: "PromptLibraryPlugin",
                                capabilities: ["settings.open", "settings.read", "clipboard.writeText"], version: "1.0.0")
        manifest.preparesClose = true
        manifest.actions = [PluginAction(id: "open", title: "打开提示词库")]
        try JSONEncoder().encode(manifest).write(to: source.appendingPathComponent("manifest.json"))
        let destination = source.appendingPathComponent(manifest.entry)
        if executable {
            let binary = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent(manifest.entry)
            try FileManager.default.copyItem(at: binary, to: destination)
        } else {
            try Data().write(to: destination)
        }
        let host = HostApp()
        host.testing = Channel()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: bundled, hostVersionOverride: "1.1.1")
        try host.runtime.install(id)
        XCTAssertTrue(host.runtime.runs.isEmpty)
        return host
    }

    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    func testCatalogAndSharedSettings() throws {
        let host = try makeHost(), window = HostWindow(host: host)
        defer { window.close() }
        XCTAssertEqual(HostTools.entry(id), .window)
        XCTAssertEqual(HostTools.category(id), 1)
        XCTAssertEqual(HostTools.icons[id], "prompt-library")
        XCTAssertNil(host.preferences.shortcuts[id])
        let store = PromptStore(root: host.runtime.businessRoot(id))
        func button(_ key: String) throws -> ActionButton {
            let controls = views(try XCTUnwrap(window.contentView)).compactMap { $0 as? ActionButton }
            return try XCTUnwrap(controls.first { $0.identifier?.rawValue == "prompt-library." + key })
        }

        for (language, search, name) in [("zh-CN", "prompt", "提示词库"), ("en", "提示词", "Prompt Library")] {
            let english = language == "en"
            host.preferences.language = language
            host.runtime.broadcast(host.context)
            window.navigate("home")
            window.homeQuery = search
            window.updateHomeTools()
            let tiles = views(try XCTUnwrap(window.homeResults)).compactMap { $0 as? LauncherTile }
            XCTAssertEqual(tiles.map(\.id), [id])
            XCTAssertEqual(tiles.first?.accessibilityLabel(), name)
            window.marketQuery = search
            window.marketCategory = 1
            window.navigate("discover")
            let labels = views(try XCTUnwrap(window.marketResults)).compactMap { ($0 as? NSTextField)?.stringValue }
            XCTAssertTrue(labels.contains(name))
            window.navigate("details:" + id)
            XCTAssertTrue(views(try XCTUnwrap(window.contentView)).contains { ($0 as? NSTextField)?.stringValue == name })
            window.navigate("my")
            XCTAssertTrue(views(try XCTUnwrap(window.contentView)).contains { $0.accessibilityLabel() == name })

            window.navigate(id)
            let groups = english ? ["Basic settings", "App data", "App shortcuts"] : ["基础设置", "应用数据", "应用快捷键"]
            let body = try XCTUnwrap(window.settingsBody)
            let displayed = body.arrangedSubviews.compactMap { view in window.categories.first { $0.value === view }?.key }
            XCTAssertEqual(displayed, groups)
            XCTAssertTrue(try button("open").isEnabled)
            XCTAssertTrue(try button("export").isEnabled)
            XCTAssertTrue(try button(english ? "start.star" : "start.all").selected)
            if !english {
                XCTAssertEqual(window.promptCount?.stringValue, "已保存 0 条提示词")
                try button("start.star").performClick(nil)
                XCTAssertEqual(host.runtime.settingsValues(id), ["start": "star"])
                window.selectCategory(groups[1])
                let offset = window.settingsScroll?.contentView.bounds.origin
                var library = PromptLibrary()
                try library.upsert(Prompt(title: "标题", text: "{{变量}}"))
                try store.save(library)
                window.refreshPromptLibraryData()
                XCTAssertEqual(window.promptCount?.stringValue, "已保存 1 条提示词")
                XCTAssertEqual(window.settingsScroll?.contentView.bounds.origin, offset)
                XCTAssertEqual(window.categoryButtons.filter { $0.value.selected }.map(\.key), [groups[1]])
            } else {
                XCTAssertEqual(window.promptCount?.stringValue, "1 saved prompt")
            }
            let field = try XCTUnwrap(window.search)
            field.stringValue = "JSON"
            window.searchPage(field)
            XCTAssertEqual(Array(window.categories.keys), [groups[1]])
        }

        XCTAssertTrue(host.runtime.runs.isEmpty)
        host.runtime.setEnabled(id, false) { XCTAssertTrue($0) }
        window.navigate(id)
        XCTAssertFalse(try button("open").isEnabled)
        XCTAssertFalse(try button("export").isEnabled)
        window.navigate("home")
        XCTAssertFalse(views(try XCTUnwrap(window.homeResults)).contains { $0 is LauncherTile })
        host.runtime.uninstall(id) { XCTAssertTrue($0) }
        XCTAssertEqual(host.runtime.states[id]?.installed, false)
        try host.runtime.install(id)
        XCTAssertTrue(host.runtime.runs.isEmpty)
        XCTAssertEqual(try store.load().prompts.first?.text, "{{变量}}")
        XCTAssertEqual(host.runtime.settingsValues(id), ["start": "star"])
    }

    func testHomeAndShortcutReuseOneWindowAndStopOnDisable() async throws {
        let host = try makeHost(executable: true), window = HostWindow(host: host)
        defer {
            window.close()
            if let process = host.runtime.runs[id]?.process, process.isRunning { process.terminate() }
        }
        let tile = try XCTUnwrap(views(try XCTUnwrap(window.homeResults)).compactMap { $0 as? LauncherTile }.first)
        var library = PromptLibrary()
        try library.upsert(Prompt(title: "One", text: "Unstarred"))
        try library.upsert(Prompt(title: "Two", text: "Starred", starred: true))
        try PromptStore(root: host.runtime.businessRoot(id)).save(library)
        try host.runtime.patchSettings(id, changes: ["start": "star"])
        var number: String?
        for attempt in 0..<3 {
            let opened = expectation(description: "Prompt Library opens")
            host.runtime.event = { _, message in
                guard ["opened", "error"].contains(message.action) else { return }
                XCTAssertEqual(message.action, "opened")
                opened.fulfill()
            }
            switch attempt {
            case 0:
                let point = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
                tile.mouseUp(with: event)
            case 1:
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
                tile.keyDown(with: event)
            default: host.performShortcut(id)
            }
            let run = try XCTUnwrap(host.runtime.runs[id])
            await fulfillment(of: [opened], timeout: 10)
            host.runtime.event = nil
            let inspected = expectation(description: "One visible window")
            run.send(Message("inspect")) { response in
                XCTAssertEqual(response.values["windows"], "1")
                XCTAssertEqual(response.values["start"], "star")
                XCTAssertEqual(response.values["count"], "2")
                XCTAssertEqual(response.values["visible"], "1")
                if let number { XCTAssertEqual(response.values["windowNumber"], number) }
                else { number = response.values["windowNumber"]; XCTAssertFalse(number?.isEmpty ?? true) }
                inspected.fulfill()
            }
            await fulfillment(of: [inspected], timeout: 5)
        }
        let stopped = expectation(description: "Disabling stops the process")
        host.runtime.setEnabled(id, false) { ok in XCTAssertTrue(ok); stopped.fulfill() }
        await fulfillment(of: [stopped], timeout: 5)
        host.launchHomeTool(id)
        host.performShortcut(id)
        XCTAssertNil(host.runtime.runs[id])
        XCTAssertEqual(host.runtime.settingsValues(id), ["start": "star"])
    }
}
