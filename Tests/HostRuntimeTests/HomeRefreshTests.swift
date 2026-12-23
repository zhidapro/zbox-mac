import AppKit
import XCTest
import ToolboxCore
@testable import zBox

@MainActor
final class HomeRefreshTests: XCTestCase {
    private func tiles(_ view: NSView) -> [LauncherTile] {
        if let tile = view as? LauncherTile { return [tile] }
        return ((view as? NSStackView)?.arrangedSubviews ?? view.subviews).flatMap(tiles)
    }

    func testHomeKeepsFourColumnsAndLeftAlignsTheLastRow() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        let ids = Array(HostTools.defaultOrder.prefix(7))
        host.preferences.language = "en"
        host.preferences.order = ids
        for id in ids { host.runtime.states[id] = PluginState(installed: true, enabled: true) }
        let window = HostWindow(host: host)
        defer { window.close() }
        let grid = try XCTUnwrap(window.homeResults)
        let cards = tiles(grid)
        guard cards.map(\.id) == ids else { return XCTFail("Expected seven cards in the saved order") }
        func fields(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField { return [field] }
            return view.subviews.flatMap(fields)
        }
        for width in [1040, window.minSize.width, 1201] {
            window.setContentSize(NSSize(width: width, height: 700))
            window.contentView?.layoutSubtreeIfNeeded()
            let frames = cards.map { $0.convert($0.bounds, to: nil) }
            let bounds = grid.convert(grid.bounds, to: nil)
            XCTAssertEqual(frames[0].minX, bounds.minX, accuracy: 1)
            XCTAssertEqual(frames[3].maxX, bounds.maxX, accuracy: 1)
            for index in 1...3 {
                XCTAssertEqual(frames[index].midY, frames[0].midY, accuracy: 1)
                XCTAssertGreaterThan(frames[index].minX, frames[index - 1].maxX)
                XCTAssertEqual(frames[index].width, frames[0].width, accuracy: 1)
            }
            XCTAssertLessThan(frames[4].maxY, frames[0].minY)
            for index in 4...6 {
                XCTAssertEqual(frames[index].minX, frames[index - 4].minX, accuracy: 1)
                XCTAssertEqual(frames[index].width, frames[index - 4].width, accuracy: 1)
            }
            for card in cards {
                let labels = fields(card)
                let name = try XCTUnwrap(labels.first { $0.stringValue == card.accessibilityLabel() })
                let keys = try XCTUnwrap(labels.first { $0.identifier?.rawValue == "launcher.shortcut." + card.id })
                XCTAssertGreaterThanOrEqual(name.bounds.width, name.intrinsicContentSize.width, name.stringValue)
                XCTAssertGreaterThan(name.convert(name.bounds, to: nil).minY, keys.convert(keys.bounds, to: nil).maxY)
            }
        }

        let target = cards[6].convert(cards[6].bounds, to: nil)
        let empty = NSPoint(x: cards[3].convert(cards[3].bounds, to: nil).midX, y: target.midY)
        XCTAssertTrue(window.previewHomeDrag(cards[0], at: NSPoint(x: target.midX, y: target.midY)))
        XCTAssertEqual(tiles(grid).map(\.id), Array(ids.dropFirst()) + [ids[0]])
        XCTAssertFalse(window.previewHomeDrag(cards[0], at: empty))
        XCTAssertEqual(tiles(grid).map(\.id), ids)
        XCTAssertEqual(host.preferences.order, ids)
    }

    func testMouseReleaseRestoresTileBackgroundWhileItStillHasFocus() throws {
        _ = NSApplication.shared
        let tile = LauncherTile(id: "test", name: "Test", icon: "box", imageForState: { _ in nil },
                                shortcut: ("", false, ""), shortcutUnavailable: false, showsShortcut: false)
        let window = NSWindow(contentRect: tile.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = tile
        func background() throws -> NSColor {
            let bitmap = try XCTUnwrap(tile.bitmapImageRepForCachingDisplay(in: tile.bounds))
            tile.cacheDisplay(in: tile.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 8))
        }
        func event(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            let location = tile.convert(NSPoint(x: x, y: tile.bounds.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                    eventNumber: 0, clickCount: 1, pressure: 0))
        }

        let normal = try background()
        var opens = 0
        tile.open = {
            opens += 1
            XCTAssertEqual(try? background(), normal)
        }
        defer { tile.open = nil }
        tile.setHovered(true)
        tile.mouseDown(with: try event(.leftMouseDown, x: tile.bounds.midX))
        XCTAssertNotEqual(try background(), normal)
        tile.mouseUp(with: try event(.leftMouseUp, x: tile.bounds.midX))
        XCTAssertEqual(opens, 1)
        XCTAssertTrue(window.firstResponder === tile)

        tile.mouseDown(with: try event(.leftMouseDown, x: tile.bounds.midX))
        tile.mouseUp(with: try event(.leftMouseUp, x: tile.bounds.maxX + 10))
        XCTAssertEqual(opens, 1)
        XCTAssertEqual(try background(), normal)
    }

    func testSettingsEntriesRouteFromSearchWithMouseAndKeyboardWhenDisabled() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        let ids = ["official.switch", "official.layout", "official.clipboard", "official.reply", "official.capture-pin", "official.input-source"]
        XCTAssertEqual(Set(HostTools.catalog.filter { $0.entry == .settings }.map(\.id)), Set(ids))
        host.preferences.order = ids
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        window.orderFront(nil)
        for enabled in [false, true] {
            for id in ids {
                host.runtime.states[id] = PluginState(installed: true, enabled: enabled)
                for key: UInt16 in [0, 36, 49] {
                    window.navigate("home")
                    window.homeQuery = try XCTUnwrap(host.runtime.names[id]); window.updateHomeTools()
                    let results = tiles(try XCTUnwrap(window.homeResults))
                    XCTAssertEqual(results.map(\.id), [id])
                    let tile = try XCTUnwrap(results.first)
                    window.contentView?.layoutSubtreeIfNeeded()
                    if key == 0 {
                        let point = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
                        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
                        tile.mouseUp(with: event)
                    } else {
                        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key))
                        tile.keyDown(with: event)
                    }
                    XCTAssertEqual(window.page, id); XCTAssertTrue(host.runtime.runs.isEmpty)
                    XCTAssertEqual(host.runtime.states[id]?.enabled, enabled)
                }
            }
        }
    }

    func testSearchReusesCardsAndIconsAndLoadsHoverOnDemand() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root, hostVersionOverride: "0.11.53")
        let ids = (1...19).map { "test.app-\($0)" }
        host.preferences.order = ids
        for id in ids {
            var manifest = Manifest(id: id, name: id, runtime: "web", entry: "index.html", capabilities: [], version: "1.0.0")
            manifest.icon = "icon.png"; manifest.hoverIcon = "hover.png"
            host.runtime.states[id] = PluginState(installed: true, enabled: true, packagePath: id)
            host.runtime.manifests[id] = manifest
        }
        var loaded: [URL] = []
        let window = HostWindow(host: host) { url in
            loaded.append(url); return NSImage(size: NSSize(width: 40, height: 40))
        }
        defer { window.close() }
        let initial = tiles(try XCTUnwrap(window.homeResults))
        XCTAssertEqual(initial.map(\.id), ids)
        XCTAssertEqual(loaded.count, 19)
        XCTAssertTrue(loaded.allSatisfy { $0.lastPathComponent == "icon.png" })
        for query in ["app-1", "app-18", "no match", "app-9", ""] {
            window.homeQuery = query; window.updateHomeTools()
            let results = tiles(try XCTUnwrap(window.homeResults))
            XCTAssertEqual(results.map(\.id), ids.filter { query.isEmpty || $0.contains(query) })
            for tile in results { XCTAssertTrue(initial.contains { $0 === tile }) }
        }
        XCTAssertEqual(loaded.count, 19)
        initial[0].setHovered(true); initial[0].setHovered(false); initial[0].setHovered(true)
        XCTAssertEqual(loaded.count, 20)
        XCTAssertEqual(loaded.last?.lastPathComponent, "hover.png")
        initial[0].setHovered(false)
        window.orderFront(nil)
        let field = try XCTUnwrap(window.search)
        window.makeFirstResponder(field)
        var elapsed: [Double] = []
        for i in 0..<53 {
            field.stringValue = i.isMultiple(of: 2) ? "app-18" : ""
            let start = ProcessInfo.processInfo.systemUptime
            window.searchHome(field)
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            if i >= 3 { elapsed.append((ProcessInfo.processInfo.systemUptime - start) * 1000) }
            XCTAssertEqual(tiles(try XCTUnwrap(window.homeResults)).count, i.isMultiple(of: 2) ? 1 : 19)
        }
        elapsed.sort()
        print("Home search to AppKit display, 50 samples: p50=\(elapsed[24]) ms, p95=\(elapsed[47]) ms")
        XCTAssertEqual(loaded.count, 20)

        // Reused cards must keep their drop action and persist the resulting order.
        field.stringValue = ""; window.searchHome(field)
        let destination = initial[0], source = ids[18]
        window.contentView?.layoutSubtreeIfNeeded()
        let point = destination.convert(NSPoint(x: destination.bounds.midX, y: destination.bounds.midY), to: nil)
        XCTAssertTrue(window.previewHomeDrag(initial[18], at: point))
        XCTAssertEqual(tiles(try XCTUnwrap(window.homeResults)).first?.id, source)
        XCTAssertEqual(host.preferences.order, ids)
        XCTAssertTrue(window.finishHomeDrag(commit: false))
        XCTAssertEqual(tiles(try XCTUnwrap(window.homeResults)).map(\.id), ids)
        XCTAssertTrue(window.previewHomeDrag(initial[18], at: point))
        XCTAssertTrue(window.finishHomeDrag(commit: true))
        let reordered = [source] + ids.dropLast()
        XCTAssertEqual(tiles(try XCTUnwrap(window.homeResults)).map(\.id), reordered)
        let saved = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: host.preferencesURL))
        XCTAssertEqual(saved.order, reordered)
    }

    func testProcessLifecycleDoesNotRebuildMinimizedHome() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        let runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root, hostVersionOverride: "0.11.53")
        host.runtime = runtime
        let id = "dev.fast-exit"
        let package = runtime.package(id)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let manifest = Manifest(id: id, name: "Test", runtime: "native", entry: "probe", capabilities: [])
        try JSONEncoder().encode(manifest).write(to: package.appendingPathComponent("manifest.json"))
        let probe = package.appendingPathComponent("probe")
        let script = #"""
        #!/bin/sh
        printf '%s\n' '{"version":1,"id":"probe","action":"ready","values":{}}'
        IFS= read -r context
        """#
        try script.write(to: probe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: probe.path)
        runtime.states[id] = PluginState(installed: true, enabled: true)
        runtime.manifests[id] = manifest
        host.preferences.order = [id]
        let window = HostWindow(host: host); host.window = window; window.delegate = host
        defer { host.window = nil; window.close() }
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.regular)
        defer { NSApp.setActivationPolicy(previousPolicy) }
        window.makeKeyAndOrderFront(nil)
        window.miniaturize(nil)
        for _ in 0..<100 where !window.isMiniaturized { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(window.isMiniaturized)
        let content = try XCTUnwrap(window.contentView)
        var notifications = 0
        runtime.processChanged = { [weak host] id in
            notifications += 1
            host?.refresh(processID: id)
            XCTAssertTrue(window.contentView === content)
        }
        defer { runtime.processChanged = nil }
        for _ in 0..<20 {
            _ = try runtime.start(id)
            for _ in 0..<200 where runtime.runs[id] != nil { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            XCTAssertNil(runtime.runs[id])
        }
        XCTAssertEqual(notifications, 40)
        runtime.states[id]?.enabled = false
        host.refresh()
        XCTAssertTrue(window.contentView === content)
        host.showWindow()
        XCTAssertFalse(window.contentView === content)
        XCTAssertFalse(window.pendingRuntimeRender)
    }
}
