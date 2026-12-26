import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class UninstallTests: XCTestCase {
    func fixture(fresh: Bool = false) throws -> PluginRuntime {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let bundled = root.appendingPathComponent("seeds"), id = "official.calendar"
        if !fresh { try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json")) }
        for app in fresh ? HostTools.ids : [id] { try seed(app, in: bundled) }
        let runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: bundled, hostVersionOverride: fresh ? "0.11.58" : "0.6.4")
        for app in fresh ? HostTools.ids : [id] { try runtime.install(app) }
        return runtime
    }

    private func seed(_ id: String, in bundled: URL) throws {
        let source = bundled.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        var manifest = Manifest(id: id, name: id == "official.calendar" ? "Uninstall Test App" : id, runtime: "native", entry: "app", capabilities: [], version: "1.0.0")
        if id == "official.input-source" {
            manifest.minimumHostVersion = "0.10.0"
            manifest.background = NativeBackground(action: "input-source.start", enabledSetting: "automaticSwitching")
            manifest.actions = [PluginAction(id: "open", title: "Open"), PluginAction(id: "input-source.start", title: "Start", requiresUI: false)]
        }
        try JSONEncoder().encode(manifest).write(to: source.appendingPathComponent("manifest.json"))
        try Data("fixture".utf8).write(to: source.appendingPathComponent("app"))
    }

    func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap { views(in: $0) } }

    @MainActor func testDiscoverCategoriesAndFilters() throws {
        _ = NSApplication.shared
        let host = HostApp(); host.runtime = try fixture(fresh: true)
        XCTAssertEqual(Set(host.runtime.manifests.keys), Set(HostTools.ids))
        XCTAssertEqual(Set(host.runtime.states.filter { $0.value.enabled }.keys), Set(HostTools.ids))
        let restarted = try PluginRuntime(dataRootOverride: host.runtime.dataRoot, bundledRoot: host.runtime.defaults, hostVersionOverride: host.runtime.hostVersion)
        host.runtime = restarted
        XCTAssertEqual(restarted.settingsValues("official.input-source")["automaticSwitching"], "false")
        XCTAssertFalse(restarted.clipboardCollectionApproved)
        host.synchronizeClipboard(); restarted.restoreBackgroundApps()
        XCTAssertTrue(restarted.runs.isEmpty)
        XCTAssertTrue(host.lastStatus.isEmpty)
        let window = HostWindow(host: host)
        defer { window.close() }
        let expected: [[String]] = [
            ["official.diff", "official.json", "official.sql", "official.timestamp", "official.network-assistant", "official.computer-info", "official.colorpicker", "official.image-workbench"],
            ["official.wechat-editor"],
            ["official.calendar", "official.daily-reminder", "official.hot-news"]
        ]
        func categories() throws -> NSView {
            let root = try XCTUnwrap(window.contentView)
            root.layoutSubtreeIfNeeded()
            return try XCTUnwrap(views(in: root).first { $0.identifier?.rawValue == "market.categories" })
        }
        for (language, width) in [("zh-CN", 1014.0), ("en", 900.0)] {
            host.preferences.language = language
            window.setContentSize(NSSize(width: width, height: 722))
            window.marketCategory = 0; window.navigate("discover")
            let names = language == "en" ? ["All 25", "Productivity 13", "Development 8", "Content Creation 1", "Everyday 3"] : ["全部 25", "办公效率 13", "研发设计 8", "内容创作 1", "生活日常 3"]
            let all = try categories()
            XCTAssertEqual(views(in: all).compactMap { ($0 as? NSButton)?.title }, names)
            let allWidth = all.bounds.width
            for index in [1, 2, 3, 4, 0] {
                let button = try XCTUnwrap(views(in: categories()).first { $0.identifier?.rawValue == "market.category.\(index)" } as? NSButton)
                button.performClick(nil)
                XCTAssertEqual(window.marketCategory, index)
                let group = try categories()
                XCTAssertFalse(group.hasAmbiguousLayout)
                XCTAssertEqual(group.bounds.width, allWidth, accuracy: 0.5)
                let last = try XCTUnwrap(views(in: group).compactMap { $0 as? NSButton }.last)
                XCTAssertEqual(group.bounds.maxX - last.convert(last.bounds, to: group).maxX, 3, accuracy: 0.5)

                guard index >= 2 else { continue }
                let offset = index - 2, ids = expected[offset]
                let detailIDs = views(in: window.marketResults!).compactMap { ($0 as? NSButton)?.identifier?.rawValue }.filter { $0.hasPrefix("details.") }.map { String($0.dropFirst("details.".count)) }
                XCTAssertEqual(Set(detailIDs), Set(ids))
                let category = language == "en" ? ["Development", "Content Creation", "Everyday"][offset] : ["研发设计", "内容创作", "生活日常"][offset]
                XCTAssertEqual(views(in: window.marketResults!).compactMap { ($0 as? NSTextField)?.stringValue }.filter { $0 == category }.count, ids.count)
            }
        }
    }

    @MainActor func testComputerInfoSettingsAndHomeVisibility() throws {
        _ = NSApplication.shared
        let host = HostApp(), id = "official.computer-info"
        host.runtime = try fixture(fresh: true)
        XCTAssertEqual(HostTools.entry(id), .window)
        XCTAssertNil(host.preferences.shortcuts[id])
        let window = HostWindow(host: host)
        defer { window.close() }
        func control(_ key: String) throws -> NSView {
            try XCTUnwrap(views(in: try XCTUnwrap(window.contentView)).first {
                $0.identifier?.rawValue == "computer-info." + key
            })
        }
        for (language, title, query) in [("zh-CN", "电脑信息", "CPU"), ("en", "Computer Info", "计算机名")] {
            host.preferences.language = language
            host.runtime.broadcast(host.context)
            window.navigate("home")
            window.homeQuery = query
            window.updateHomeTools()
            let tiles = views(in: try XCTUnwrap(window.homeResults)).compactMap { $0 as? LauncherTile }
            XCTAssertEqual(tiles.map(\.id), [id])
            XCTAssertEqual(tiles.first?.accessibilityLabel(), title)
            window.navigate(id)
            XCTAssertEqual(Set(window.categories.keys), language == "en" ? ["Basic settings", "App shortcuts"] : ["基础设置", "应用快捷键"])
            XCTAssertTrue(try XCTUnwrap(control("open") as? NSButton).isEnabled)
            let hide = try XCTUnwrap(control("hideSensitive") as? Toggle)
            XCTAssertEqual(hide.state, language == "en" ? .on : .off)
            if language == "zh-CN" { hide.callback(true) }
        }
        host.runtime.setEnabled(id, false) { XCTAssertTrue($0) }
        window.navigate(id)
        XCTAssertFalse(try XCTUnwrap(control("open") as? NSButton).isEnabled)
        window.navigate("home")
        XCTAssertFalse(views(in: try XCTUnwrap(window.homeResults)).contains { ($0 as? LauncherTile)?.id == id })
        XCTAssertTrue(host.runtime.runs.isEmpty)
        XCTAssertEqual(host.runtime.settingsValues(id), ["hideSensitive": "true"])
    }

    @MainActor func testNetworkAssistantSettingsAndHomeVisibility() throws {
        _ = NSApplication.shared
        let host = HostApp(), id = "official.network-assistant"
        host.runtime = try fixture(fresh: true)
        XCTAssertEqual(HostTools.entry(id), .window)
        XCTAssertNil(host.preferences.shortcuts[id])
        let window = HostWindow(host: host)
        defer { window.close() }
        func control<T: NSView>(_ key: String, as type: T.Type) throws -> T {
            try XCTUnwrap(views(in: try XCTUnwrap(window.contentView)).first {
                $0.identifier?.rawValue == "network-assistant." + key
            } as? T)
        }
        for (language, title, query) in [("zh-CN", "网络助手", "Network Assistant"), ("en", "Network Assistant", "网站分流")] {
            host.preferences.language = language
            host.runtime.broadcast(host.context)
            window.navigate("home")
            window.homeQuery = query
            window.updateHomeTools()
            let tiles = views(in: try XCTUnwrap(window.homeResults)).compactMap { $0 as? LauncherTile }
            XCTAssertEqual(tiles.map(\.id), [id])
            XCTAssertEqual(tiles.first?.accessibilityLabel(), title)
            window.navigate(id)
            XCTAssertEqual(Set(window.categories.keys), language == "en" ? ["Basic settings", "App shortcuts"] : ["基础设置", "应用快捷键"])
            for key in ["autoCheck", "hideIP"] {
                let toggle = try control(key, as: Toggle.self)
                XCTAssertEqual(toggle.state, language == "en" ? .on : .off)
                if language == "zh-CN" { toggle.callback(true) }
            }
            let timeout = try control("timeout", as: Popup.self)
            XCTAssertEqual(timeout.choices.map { $0.1 }, ["3", "5", "10", "15"])
            XCTAssertEqual(timeout.choices[timeout.indexOfSelectedItem].1, language == "en" ? "10" : "5")
            if language == "zh-CN" {
                timeout.selectItem(at: 2)
                timeout.changed()
            }
        }
        host.runtime.setEnabled(id, false) { XCTAssertTrue($0) }
        window.navigate("home")
        XCTAssertFalse(views(in: try XCTUnwrap(window.homeResults)).contains { ($0 as? LauncherTile)?.id == id })
        XCTAssertTrue(host.runtime.runs.isEmpty)
        XCTAssertEqual(host.runtime.settingsValues(id), ["autoCheck": "true", "hideIP": "true", "timeout": "10"])
    }

    @MainActor func testUninstallRefreshesBothListsAndReinstallRestoresThem() throws {
        _ = NSApplication.shared
        let host = HostApp(), runtime = try fixture(), id = "official.calendar"
        host.runtime = runtime; host.preferences.language = "en"
        let window = HostWindow(host: host)
        defer { window.close() }
        runtime.changed = { [weak window] in window?.render() }
        func assertLists(contain expected: Bool, file: StaticString = #filePath, line: UInt = #line) {
            window.navigate("my")
            XCTAssertEqual(views(in: window.contentView!).contains { $0.accessibilityLabel() == "Uninstall Test App" }, expected, file: file, line: line)
            window.navigate("home")
            XCTAssertEqual(views(in: window.contentView!).contains { ($0 as? LauncherTile)?.id == id }, expected, file: file, line: line)
            window.homeQuery = "Uninstall Test App"; window.updateHomeTools()
            XCTAssertEqual(views(in: window.contentView!).contains { ($0 as? LauncherTile)?.id == id }, expected, file: file, line: line)
        }
        assertLists(contain: true)
        let business = runtime.businessRoot(id).appendingPathComponent("sentinel")
        try FileManager.default.createDirectory(at: business.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: business)
        var completed = false
        runtime.uninstall(id) { completed = $0 }
        XCTAssertTrue(completed)
        XCTAssertFalse(views(in: window.contentView!).contains { ($0 as? LauncherTile)?.id == id }, "The visible home page must refresh immediately")
        assertLists(contain: false)
        XCTAssertNil(runtime.manifests[id])
        XCTAssertEqual(runtime.states[id]?.installed, false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: runtime.package(id).path))
        XCTAssertEqual(try String(contentsOf: business, encoding: .utf8), "keep")
        let restarted = try PluginRuntime(dataRootOverride: runtime.dataRoot, bundledRoot: runtime.defaults, hostVersionOverride: "0.6.4")
        XCTAssertEqual(restarted.states[id]?.installed, false)
        XCTAssertNil(restarted.manifests[id])
        try runtime.install(id)
        assertLists(contain: true)
        window.navigate("my")
        runtime.uninstall(id) { XCTAssertTrue($0) }
        XCTAssertFalse(views(in: window.contentView!).contains { $0.accessibilityLabel() == "Uninstall Test App" }, "The visible installed list must refresh immediately")
    }

    func testMissingPackageCanStillBeUninstalled() throws {
        let runtime = try fixture(), id = "official.calendar"
        try FileManager.default.removeItem(at: runtime.package(id))
        var completed = false
        runtime.uninstall(id) { completed = $0 }
        XCTAssertTrue(completed)
        XCTAssertEqual(runtime.states[id]?.installed, false)
        XCTAssertNil(runtime.manifests[id])
        let restarted = try PluginRuntime(dataRootOverride: runtime.dataRoot, bundledRoot: runtime.defaults, hostVersionOverride: "0.6.4")
        XCTAssertEqual(restarted.states[id]?.installed, false)
        XCTAssertNil(restarted.manifests[id])
    }

    @MainActor func testDiscoverAndDetailsRefreshEnabledStatusImmediately() throws {
        _ = NSApplication.shared
        let host = HostApp(), runtime = try fixture(), id = "official.calendar"
        host.runtime = runtime
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        window.orderFront(nil)
        runtime.changed = { [weak host] in host?.refresh() }
        for language in ["zh-CN", "en"] {
            host.preferences.language = language
            let english = language == "en"
            let enabled = english ? "Enabled" : "已启用", disabled = english ? "Disabled" : "已停用"
            for page in ["discover", "details:" + id] {
                runtime.setEnabled(id, true) { XCTAssertTrue($0) }
                window.marketCategory = 4; window.marketQuery = "中华日历"
                window.navigate(page)
                XCTAssertTrue(views(in: window.contentView!).contains { ($0 as? NSTextField)?.stringValue == enabled })
                if page == "discover" { runtime.setEnabled(id, false) { XCTAssertTrue($0) } }
                else {
                    let disable = try XCTUnwrap(views(in: window.contentView!).compactMap { $0 as? NSButton }.first { $0.title == (english ? "Disable light app" : "停用轻应用") })
                    disable.performClick(nil)
                }
                XCTAssertEqual(window.page, page)
                XCTAssertEqual(window.marketQuery, "中华日历")
                XCTAssertEqual(window.marketCategory, 4)
                let visible = views(in: window.contentView!)
                let labels = visible.compactMap { ($0 as? NSTextField)?.stringValue }
                let buttons = visible.compactMap { $0 as? NSButton }
                XCTAssertTrue(labels.contains(disabled))
                XCTAssertFalse(labels.contains(enabled))
                XCTAssertFalse(visible.contains { $0.identifier?.rawValue == "market.install." + id })
                XCTAssertFalse(buttons.map(\.title).contains { $0.hasPrefix(english ? "Install" : "安装") })
                guard page.hasPrefix("details:") else { continue }
                let enable = try XCTUnwrap(buttons.first { $0.title == (english ? "Enable light app" : "启用轻应用") })
                enable.performClick(nil)
                XCTAssertEqual(window.page, page)
                XCTAssertTrue(views(in: window.contentView!).contains { ($0 as? NSTextField)?.stringValue == enabled })
                XCTAssertEqual(runtime.states[id]?.enabled, true)
                XCTAssertEqual(runtime.states[id]?.installed, true)
                XCTAssertTrue(runtime.runs.isEmpty)
            }
            window.navigate("my")
            XCTAssertTrue(views(in: window.contentView!).contains { $0.accessibilityLabel() == "Uninstall Test App" })
            func filter(_ index: Int) throws -> NSButton {
                let group = try XCTUnwrap(views(in: window.contentView!).first { $0.identifier?.rawValue == "market.filters" })
                return try XCTUnwrap(views(in: group).first { $0.identifier?.rawValue == "market.filter.\(index)" } as? NSButton)
            }
            XCTAssertEqual(try filter(0).title, english ? "Installed 1" : "已安装 1")
            XCTAssertEqual(try filter(2).title, english ? "Disabled 0" : "已停用 0")
            runtime.setEnabled(id, false) { XCTAssertTrue($0) }
            XCTAssertTrue(views(in: window.contentView!).contains { $0.accessibilityLabel() == "Uninstall Test App" })
            XCTAssertEqual(try filter(0).title, english ? "Installed 1" : "已安装 1")
            XCTAssertEqual(try filter(2).title, english ? "Disabled 1" : "已停用 1")
            try filter(2).performClick(nil)
            XCTAssertEqual(window.marketView.filter, .disabled)
            XCTAssertTrue(views(in: window.contentView!).contains { $0.identifier?.rawValue == "market.enable." + id })
            runtime.setEnabled(id, true) { XCTAssertTrue($0) }
            XCTAssertFalse(views(in: window.contentView!).contains { $0.identifier?.rawValue == "market.enable." + id })
        }
    }

    @MainActor func testPreviouslyRemovedAppRemainsInDiscover() throws {
        _ = NSApplication.shared
        let host = HostApp(), runtime = try fixture(), id = "official.calendar"
        host.runtime = runtime; host.preferences.language = "en"
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        window.orderFront(nil)
        runtime.changed = { [weak host] in host?.refresh() }
        window.navigate("details:" + id)
        runtime.uninstall(id) { XCTAssertTrue($0) }
        XCTAssertTrue(views(in: window.contentView!).contains { $0.identifier?.rawValue == "market.install." + id })
        XCTAssertFalse(views(in: window.contentView!).contains { ["Enable light app", "Disable light app"].contains(($0 as? NSButton)?.title ?? "") })
        window.navigate("discover")
        XCTAssertTrue(views(in: window.marketResults!).contains { $0.identifier?.rawValue == "details." + id })
    }

    @MainActor func testSkipWelcomeAndSearchOnEmptyHomeWithoutCatalog() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let host = HostApp()
        let runtime = try PluginRuntime(dataRootOverride: root)
        host.runtime = runtime
        host.market = LightAppMarket(runtime: runtime, resources: nil)
        let window = HostWindow(host: host)
        defer { window.close() }
        func button(_ key: String) throws -> NSButton {
            try XCTUnwrap(views(in: window.contentView!).first { $0.identifier?.rawValue == key } as? NSButton)
        }
        XCTAssertEqual(window.page, "welcome")
        XCTAssertFalse(try button("welcome.install").isEnabled)
        try button("welcome.all").performClick(nil)
        XCTAssertEqual(views(in: window.contentView!).filter { $0.identifier?.rawValue.hasPrefix("welcome.pick.") == true }.count, HostTools.ids.count)
        try button("welcome.skip").performClick(nil)
        XCTAssertTrue(runtime.manifests.isEmpty)
        XCTAssertTrue(host.market.progress.isEmpty)
        XCTAssertEqual(window.page, "home")
        XCTAssertNotNil(try button("market.empty.discover"))
        window.orderFront(nil)
        let field = try XCTUnwrap(window.search)
        window.makeFirstResponder(field)
        field.stringValue = "JSON"
        window.searchHome(field)
        XCTAssertFalse(try button("market.install.official.json").isEnabled)
        XCTAssertNotNil(try button("details.official.json"))
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: window.windowNumber, context: nil, characters: "\r",
                                                   charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        window.sendEvent(event)
        XCTAssertEqual(window.page, "details:official.json")
        try button("market.back").performClick(nil)
        XCTAssertEqual(window.page, "home")
        XCTAssertEqual(window.homeQuery, "JSON")
        let restarted = try PluginRuntime(dataRootOverride: root)
        XCTAssertFalse(restarted.needsWelcome)
        XCTAssertTrue(restarted.manifests.isEmpty)
    }

    @MainActor func testSaveLocationsMatchThePathsSentToInstalledLightApps() throws {
        _ = NSApplication.shared
        let host = HostApp()
        host.runtime = try fixture(fresh: true)
        let window = HostWindow(host: host)
        defer { window.close() }
        let home = FileManager.default.homeDirectoryForCurrentUser
        func check(_ id: String, _ path: String) throws {
            window.navigate(id)
            let labels = views(in: try XCTUnwrap(window.contentView)).compactMap { ($0 as? NSTextField)?.stringValue }
            XCTAssertTrue(labels.contains(path), id)
            XCTAssertEqual(host.runtime.settingsValues(id)["saveDirectory"], path)
            if id == "official.screenshot" {
                XCTAssertTrue(labels.contains(home.appendingPathComponent("ZBox/backgrounds/official.screenshot").path))
            }
        }
        for (id, folder) in [("official.recording", "video"), ("official.recorder", "audio"), ("official.screenshot", "image")] {
            try check(id, home.appendingPathComponent("ZBox/" + folder).path)
            if id == "official.recording" {
                try host.runtime.patchSettings(id, changes: ["format": "gif"])
                try check(id, home.appendingPathComponent("ZBox/image").path)
            }
            XCTAssertNil(window.readToolSettings(id)["saveDirectory"])
            try host.runtime.patchSettings(id, changes: ["saveDirectory": "/tmp/zBox/自选目录"])
            try check(id, "/tmp/zBox/自选目录")
        }
        XCTAssertTrue(host.runtime.runs.isEmpty)
    }

    @MainActor func testPermissionsAreScopedAndDoNotStartLightApps() throws {
        _ = NSApplication.shared
        let host = HostApp()
        host.runtime = try fixture(fresh: true)
        let window = HostWindow(host: host)
        defer { window.close() }
        let expected: [String: Set<SystemPermission>] = [
            "general": Set(SystemPermission.allCases),
            "official.clipboard": [.accessibility],
            "official.screenshot": [.screenCapture, .accessibility],
            "official.recording": [.accessibility, .inputMonitoring, .screenCapture, .microphone, .camera],
            "official.recorder": [.screenCapture, .microphone],
            "official.notes-export": [.notesAutomation, .notesData],
            "official.json": []
        ]
        for (page, permissions) in expected {
            window.navigate(page)
            let controls = views(in: try XCTUnwrap(window.contentView))
            XCTAssertEqual(Set(window.permissionButtons.keys), permissions, page)
            XCTAssertFalse(controls.contains { $0.identifier?.rawValue.hasPrefix("permission.status.") == true })
            for permission in permissions {
                let button = try XCTUnwrap(window.permissionButtons[permission])
                let key = "permission.settings." + permission.rawValue
                XCTAssertEqual(controls.filter { $0.identifier?.rawValue == key }, [button])
                let access = permission.hostAccess(host)
                XCTAssertEqual(access == nil, permission == .notesAutomation || permission == .notesData)
                XCTAssertEqual(button.isEnabled, access != true)
                XCTAssertEqual(button.title, access == true ? window.t("已授权", "Granted") : window.t("系统设置", "System Settings"))
            }
        }
        XCTAssertTrue(host.runtime.runs.isEmpty)
        XCTAssertFalse(host.runtime.clipboardCollectionApproved)
    }

    @MainActor func testRecordingPermissionButtonsReflectGrantsAndRevocations() throws {
        _ = NSApplication.shared
        let host = HostApp()
        host.runtime = try fixture(fresh: true)
        let window = HostWindow(host: host)
        defer { window.close() }
        for (language, width) in [("zh-CN", 1014.0), ("en", 900.0)] {
            host.preferences.language = language
            window.setContentSize(NSSize(width: width, height: 722))
            window.navigate("official.recording")
            window.selectCategory(window.t("系统权限", "System permissions"))
            let root = try XCTUnwrap(window.contentView)
            XCTAssertEqual(window.permissionButtons.count, 5)
            for granted: Set<SystemPermission> in [[], [.accessibility, .microphone], Set(window.permissionButtons.keys), []] {
                window.updatePermissionButtons { granted.contains($0) }
                root.layoutSubtreeIfNeeded()
                for (permission, button) in window.permissionButtons {
                    let allowed = granted.contains(permission)
                    XCTAssertEqual(button.title, allowed ? window.t("已授权", "Granted") : window.t("系统设置", "System Settings"))
                    XCTAssertEqual(button.accessibilityLabel(), button.title)
                    XCTAssertEqual(button.isEnabled, !allowed)
                    XCTAssertEqual(button.glyph, allowed ? nil : "external")
                    XCTAssertGreaterThanOrEqual(button.bounds.width + 0.5, button.intrinsicContentSize.width)
                }
            }
            window.updatePermissionButtons { $0.hostAccess(host) != true }
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            for (permission, button) in window.permissionButtons {
                XCTAssertEqual(button.isEnabled, permission.hostAccess(host) != true)
            }
        }
        XCTAssertTrue(host.runtime.runs.isEmpty)
    }

    func testStartupPreservesStatesAndDoesNotInstallNewSeeds() throws {
        let runtime = try fixture()
        let removed = "official.layout", new = "official.daily-reminder", existing = "official.calendar"
        try seed(removed, in: runtime.defaults)
        try runtime.install(removed)
        runtime.uninstall(removed) { XCTAssertTrue($0) }
        runtime.setEnabled(existing, false) { XCTAssertTrue($0) }
        try seed(new, in: runtime.defaults)
        for _ in 0..<2 {
            let restarted = try PluginRuntime(dataRootOverride: runtime.dataRoot, bundledRoot: runtime.defaults, hostVersionOverride: "0.6.4")
            XCTAssertEqual(restarted.states[existing]?.enabled, false)
            XCTAssertEqual(restarted.states[removed]?.installed, false)
            XCTAssertNil(restarted.manifests[removed])
            XCTAssertNil(restarted.states[new])
            XCTAssertNil(restarted.manifests[new])
            XCTAssertTrue(restarted.runs.isEmpty)
        }
    }

    func testRegistryFailureIsReportedAndUninstallCanBeRetried() throws {
        let runtime = try fixture(), id = "official.calendar"
        let registry = runtime.dataRoot.appendingPathComponent("registry.json")
        try FileManager.default.removeItem(at: registry)
        try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: false)
        runtime.uninstall(id) { XCTAssertFalse($0) }
        XCTAssertEqual(runtime.states[id]?.installed, true)
        XCTAssertNotNil(runtime.manifests[id])
        XCTAssertNotNil(runtime.failures[id])
        try FileManager.default.removeItem(at: registry)
        try runtime.persist()
        runtime.uninstall(id) { XCTAssertTrue($0) }
        XCTAssertEqual(runtime.states[id]?.installed, false)
        XCTAssertNil(runtime.manifests[id])
        XCTAssertNil(runtime.failures[id])
    }

    @MainActor func testCancelledCloseKeepsAppInstalledAndEnabled() async throws {
        let runtime = try fixture(), id = "official.calendar"
        let entry = runtime.dataRoot.appendingPathComponent("veto.sh")
        try #"""
        #!/bin/sh
        printf '%s\n' '{"version":1,"id":"ready","action":"ready","values":{}}'
        IFS= read -r request
        request_id=$(printf '%s' "$request" | sed -E 's/.*"id":"([^"]+)".*/\1/')
        printf '{"version":1,"id":"%s","action":"close.prepared","values":{"allowed":"false"}}\n' "$request_id"
        IFS= read -r stop
        """#.write(to: entry, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: entry.path)
        runtime.manifests[id]?.preparesClose = true
        let run = try PluginRun(entry: entry, directory: runtime.sessionRoot, windowStateDirectory: runtime.dataRoot)
        defer { if run.process.isRunning { run.process.terminate() } }
        runtime.runs[id] = run
        let cancelled = expectation(description: "Close veto cancels uninstall")
        runtime.uninstall(id) { XCTAssertFalse($0); cancelled.fulfill() }
        await fulfillment(of: [cancelled], timeout: 5)
        XCTAssertEqual(runtime.states[id]?.installed, true)
        XCTAssertEqual(runtime.states[id]?.enabled, true)
        XCTAssertNotNil(runtime.manifests[id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: runtime.package(id).path))
        XCTAssertTrue(run.process.isRunning)
    }
}
