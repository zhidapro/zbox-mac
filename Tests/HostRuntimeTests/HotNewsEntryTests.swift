import AppKit
import HotNewsCore
import ToolboxCore
import XCTest
@testable import zBox

@MainActor
final class HotNewsEntryTests: XCTestCase {
    private let id = "official.hot-news"

    private func makeHost(withExecutable: Bool = false) throws -> HostApp {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let seeds = root.appendingPathComponent("Bundled"), source = seeds.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let manifest = Manifest(id: id, name: "热点新闻", runtime: "native", entry: "HotNewsPlugin", capabilities: [], version: "1.2.0")
        try JSONEncoder().encode(manifest).write(to: source.appendingPathComponent("manifest.json"))
        let entry = source.appendingPathComponent(manifest.entry)
        if withExecutable {
            let binary = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent(manifest.entry)
            try FileManager.default.copyItem(at: binary, to: entry)
        } else {
            try Data().write(to: entry)
        }
        let host = HostApp()
        host.testing = Channel()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: seeds, hostVersionOverride: "1.1.1")
        try host.runtime.install(id)
        XCTAssertTrue(host.runtime.runs.isEmpty)
        return host
    }

    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    func testLocalizedHomeAndSharedSettings() throws {
        let host = try makeHost(), window = HostWindow(host: host)
        defer { window.close() }
        XCTAssertEqual(HostTools.entry(id), .window)
        XCTAssertEqual(HostTools.category(id), 4)
        XCTAssertNil(host.preferences.shortcuts[id])
        func button(_ key: String) throws -> NSButton {
            let controls = views(try XCTUnwrap(window.contentView)).compactMap { $0 as? NSButton }
            return try XCTUnwrap(controls.first { $0.identifier?.rawValue == "hot-news." + key })
        }
        for (language, search, name) in [("zh-CN", "Trending", "热点新闻"), ("en", "热榜", "Trending News")] {
            host.preferences.language = language
            host.runtime.broadcast(host.context)
            window.navigate("home")
            window.homeQuery = search
            window.updateHomeTools()
            let tiles = views(try XCTUnwrap(window.homeResults)).compactMap { $0 as? LauncherTile }
            XCTAssertEqual(tiles.map(\.id), [id])
            XCTAssertEqual(tiles.first?.accessibilityLabel(), name)
            window.navigate(id)
            let groups = language == "en" ? ["Basic settings", "App data", "App shortcuts"] : ["基础设置", "应用数据", "应用快捷键"]
            let body = try XCTUnwrap(window.settingsBody)
            let displayed = body.arrangedSubviews.compactMap { view in window.categories.first { $0.value === view }?.key }
            XCTAssertEqual(displayed, groups)
            window.selectCategory(groups[1])
            XCTAssertEqual(window.categoryButtons.filter { $0.value.selected }.map(\.key), [groups[1]])
            XCTAssertFalse(try button("clear-cache").isEnabled)
            let enabled = FeedID.enabled(in: host.runtime.settingsValues(id))
            for feed in FeedID.allCases {
                let toggle = try button(feed.settingKey)
                XCTAssertEqual(toggle.state, enabled.contains(feed) ? .on : .off)
                XCTAssertEqual(toggle.accessibilityLabel(), feed.name(english: language == "en"))
            }
            if language == "zh-CN" {
                XCTAssertEqual(enabled, [.weibo, .zhihu, .baidu, .github, .ai, .douyin, .red, .kuaishou, .x])
                try button("feed.weibo").performClick(nil)
                try button("feed.sina").performClick(nil)
            } else {
                XCTAssertEqual(enabled, [.zhihu, .baidu, .github, .ai, .douyin, .red, .kuaishou, .x, .sina])
            }
            let field = try XCTUnwrap(window.search)
            field.stringValue = "weibo"
            window.searchPage(field)
            let matches = views(try XCTUnwrap(window.settingsBody)).compactMap { $0.identifier?.rawValue }
            XCTAssertEqual(matches.filter { $0.hasPrefix("hot-news.feed.") }, ["hot-news.feed.weibo"])
        }
        XCTAssertTrue(host.runtime.runs.isEmpty)
        host.runtime.setEnabled(id, false) { XCTAssertTrue($0) }
        window.navigate(id)
        XCTAssertFalse(try button("open").isEnabled)
        window.navigate("home")
        XCTAssertFalse(views(try XCTUnwrap(window.homeResults)).contains { $0 is LauncherTile })
    }

    func testReorderDragCancelKeyboardFilterAndReset() throws {
        let host = try makeHost(), window = HostWindow(host: host)
        defer { window.close() }
        host.preferences.language = "zh-CN"
        host.runtime.broadcast(host.context)
        window.setContentSize(NSSize(width: 1180, height: 880))
        window.navigate(id)
        func element(_ name: String) -> NSView? {
            window.contentView.flatMap { views($0).first { $0.identifier?.rawValue == "hot-news." + name } }
        }
        func handle(_ feed: FeedID) throws -> HotNewsHandle {
            try XCTUnwrap(element("handle." + feed.rawValue) as? HotNewsHandle)
        }
        func reset() throws -> NSButton { try XCTUnwrap(element("reset-order") as? NSButton) }
        func order() -> [FeedID] { FeedID.ordered(in: host.runtime.settingsValues(id)) }
        func key(_ code: UInt16, on source: NSView) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            source.keyDown(with: event)
        }
        func drag(_ from: FeedID, to: FeedID, cancel: Bool = false) throws {
            window.contentView?.layoutSubtreeIfNeeded()
            let source = try handle(from), target = try handle(to)
            func event(_ type: NSEvent.EventType, at view: NSView) throws -> NSEvent {
                let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            }
            let before = host.runtime.settingsValues(id)
            source.mouseDown(with: try event(.leftMouseDown, at: source))
            source.mouseDragged(with: try event(.leftMouseDragged, at: target))
            let grid = try XCTUnwrap(views(try XCTUnwrap(window.settingsBody)).compactMap { $0 as? HotNewsOrderPanel }.first)
            XCTAssertEqual(grid.target, target.index)
            XCTAssertNotNil(element("drag-preview"))
            XCTAssertEqual(host.runtime.settingsValues(id), before)
            if cancel { try key(53, on: source) }
            source.mouseUp(with: try event(.leftMouseUp, at: target))
            XCTAssertNil(grid.target)
            XCTAssertNil(element("drag-preview"))
            if cancel { XCTAssertEqual(host.runtime.settingsValues(id), before) }
        }

        XCTAssertFalse(try reset().isEnabled)
        try drag(.kuaishou, to: .weibo, cancel: true)
        try drag(.github, to: .weibo)
        XCTAssertEqual(Array(order().prefix(4)), [.github, .weibo, .zhihu, .baidu])
        XCTAssertTrue(try reset().isEnabled)
        XCTAssertTrue(window.firstResponder === (try handle(.github)))
        try key(125, on: handle(.github))
        XCTAssertEqual(Array(order().prefix(4)), [.weibo, .zhihu, .github, .baidu])
        try key(123, on: handle(.github))
        XCTAssertEqual(Array(order().prefix(4)), [.weibo, .github, .zhihu, .baidu])
        XCTAssertTrue(window.firstResponder === (try handle(.github)))
        try XCTUnwrap(element("feed.zhihu") as? NSButton).performClick(nil)
        XCTAssertFalse(FeedID.enabled(in: host.runtime.settingsValues(id)).contains(.zhihu))

        let search = try XCTUnwrap(window.search)
        search.stringValue = "热搜"
        window.searchPage(search)
        XCTAssertNil(element("handle.github"))
        XCTAssertFalse(try reset().isEnabled)
        try drag(.baidu, to: .weibo)
        XCTAssertEqual(Array(order().prefix(4)), [.baidu, .github, .zhihu, .weibo])
        window.navigate("home")
        window.navigate(id)
        XCTAssertEqual(try handle(.baidu).index, 0)
        XCTAssertEqual(try handle(.github).index, 1)
        try reset().performClick(nil)
        XCTAssertEqual(order(), FeedID.allCases)
        XCTAssertFalse(try reset().isEnabled)
        XCTAssertEqual(host.runtime.settingsValues(id)[FeedID.zhihu.settingKey], "false")
        XCTAssertEqual(try XCTUnwrap(element("feed.zhihu") as? NSButton).state, .off)
        XCTAssertTrue(host.runtime.runs.isEmpty)
    }

    func testWindowReuseAndDisableWithoutFetchingFeeds() async throws {
        let host = try makeHost(withExecutable: true)
        let disabled = Dictionary(uniqueKeysWithValues: FeedID.allCases.map { ($0.settingKey, "false") })
        try host.runtime.patchSettings(id, changes: disabled)
        defer { if let process = host.runtime.runs[id]?.process, process.isRunning { process.terminate() } }
        var number: String?
        for attempt in 0..<2 {
            let opened = expectation(description: "Open Trending News")
            host.runtime.event = { _, message in
                guard ["opened", "error"].contains(message.action) else { return }
                XCTAssertEqual(message.action, "opened")
                opened.fulfill()
            }
            if attempt == 0 { host.launchHomeTool(id) } else { host.performShortcut(id) }
            let run = try XCTUnwrap(host.runtime.runs[id])
            await fulfillment(of: [opened], timeout: 10)
            host.runtime.event = nil
            let inspected = expectation(description: "Single window with no selected sources")
            run.send(Message("inspect")) { message in
                XCTAssertEqual(message.values["windows"], "1")
                XCTAssertEqual(message.values["feeds"], "")
                XCTAssertEqual(message.values["loading"], "false")
                XCTAssertEqual(message.values["count"], "0")
                if let number { XCTAssertEqual(number, message.values["windowNumber"]) }
                else { number = message.values["windowNumber"]; XCTAssertFalse(number?.isEmpty ?? true) }
                inspected.fulfill()
            }
            await fulfillment(of: [inspected], timeout: 5)
        }
        let stopped = expectation(description: "Disabling the app stops the process")
        host.runtime.setEnabled(id, false) { ok in XCTAssertTrue(ok); stopped.fulfill() }
        await fulfillment(of: [stopped], timeout: 5)
        host.launchHomeTool(id)
        host.performShortcut(id)
        XCTAssertNil(host.runtime.runs[id])
        XCTAssertEqual(host.runtime.settingsValues(id), disabled)
        host.runtime.uninstall(id) { XCTAssertTrue($0) }
        XCTAssertEqual(host.runtime.states[id]?.installed, false)
        XCTAssertEqual(host.runtime.settingsValues(id), disabled)
    }
}
