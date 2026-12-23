import XCTest
import AppKit
import ToolboxCore
import ToolboxUI
@testable import zBox

@MainActor
final class AppearancePreferencesTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    func testHomeAndDiscoverNamesFitAtMinimumWidth() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        host.preferences.order = HostTools.defaultOrder
        for id in host.preferences.order { host.runtime.states[id] = PluginState(installed: true, enabled: true) }
        let window = HostWindow(host: host)
        defer { window.close() }
        window.setContentSize(window.minSize)
        for language in ["zh-CN", "en"] {
            host.preferences.language = language
            window.navigate("home")
            window.contentView?.layoutSubtreeIfNeeded()
            let cards = try XCTUnwrap(window.homeResults).subviews.compactMap { $0 as? LauncherTile }
            XCTAssertEqual(cards.count, HostTools.catalog.count)
            for card in cards {
                let fields = descendants(card).compactMap { $0 as? NSTextField }
                let name = try XCTUnwrap(fields.first { $0.stringValue == card.accessibilityLabel() })
                let hint = try XCTUnwrap(fields.first { $0 is ShortcutLabel })
                XCTAssertGreaterThan(try XCTUnwrap(name.font).pointSize, try XCTUnwrap(hint.font).pointSize)
                for field in [name, hint] {
                    XCTAssertGreaterThanOrEqual(field.bounds.width, field.intrinsicContentSize.width, field.stringValue)
                    XCTAssertTrue(card.bounds.contains(field.convert(field.bounds, to: card)), field.stringValue)
                }
            }
            window.navigate("discover")
            let view = try XCTUnwrap(window.contentView)
            view.layoutSubtreeIfNeeded()
            let labels = descendants(view).compactMap { $0 as? NSTextField }
            for app in HostTools.catalog {
                let title = language == "en" ? app.english : app.name
                let name = try XCTUnwrap(labels.first { $0.stringValue == title }, title)
                XCTAssertGreaterThanOrEqual(name.bounds.width, name.intrinsicContentSize.width, title)
            }
        }
    }

    func testDiscoverAndDetailsStatusFollowAppearance() throws {
        _ = NSApplication.shared
        let originalAppearance = NSApp.appearance
        defer { NSApp.appearance = originalAppearance }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        for (id, enabled) in [("official.screenshot", true), ("example.imported", false)] {
            host.runtime.states[id] = PluginState(installed: true, enabled: enabled)
            host.runtime.manifests[id] = Manifest(id: id, name: id, runtime: "web", entry: "index.html", capabilities: [])
        }
        host.preferences.language = "en"
        let window = HostWindow(host: host)
        defer { window.close() }
        let statuses = [("official.screenshot", "Enabled"), ("example.imported", "Disabled")]
        for theme in ["light", "dark"] {
            host.preferences.theme = theme; applyContext(host.context)
            window.navigate("discover")
            let fields = descendants(try XCTUnwrap(window.contentView)).compactMap { $0 as? NSTextField }
            for (id, status) in statuses {
                let field = try XCTUnwrap(fields.first { $0.identifier?.rawValue == "market.status." + id })
                XCTAssertEqual(field.stringValue, status)
                window.effectiveAppearance.performAsCurrentDrawingAppearance {
                    XCTAssertEqual(field.textColor?.usingColorSpace(.sRGB), Style.muted.usingColorSpace(.sRGB))
                }

                window.navigate("details:" + id)
                let labels = descendants(try XCTUnwrap(window.contentView)).compactMap { $0 as? NSTextField }
                let badge = try XCTUnwrap(labels.first { $0.stringValue == status })
                let surface = try XCTUnwrap(badge.superview as? Surface)
                let foreground = status == "Enabled" ? Style.link : Style.secondary
                let background = status == "Enabled" ? Style.soft : Style.canvas
                window.effectiveAppearance.performAsCurrentDrawingAppearance {
                    XCTAssertEqual(badge.textColor?.usingColorSpace(.sRGB), foreground.usingColorSpace(.sRGB))
                    XCTAssertEqual(surface.color.usingColorSpace(.sRGB), background.usingColorSpace(.sRGB))
                }
            }
        }
    }

    func testSettingsNavigationIconsAcrossThemesAndLanguages() throws {
        _ = NSApplication.shared
        let originalAppearance = NSApp.appearance
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root); NSApp.appearance = originalAppearance }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice)
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.11.42")
        for id in ["official.screenshot", "official.clipboard", "example.imported"] {
            host.runtime.states[id] = PluginState(installed: true, enabled: false)
            host.runtime.manifests[id] = Manifest(id: id, name: id, runtime: id == "example.imported" ? "web" : "native", entry: "app", capabilities: [])
        }
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        let groups = [
            ("启动与后台", "Startup & background", "startup"), ("通用快捷键", "General shortcuts", "keyboard"),
            ("桌面浮窗", "Desktop launcher", "launcher"), ("外观与语言", "Appearance & language", "palette"),
            ("基础设置", "Basic settings", "basic"), ("应用提醒", "App reminders", "reminders"),
            ("系统权限", "System permissions", "permissions"), ("外观界面", "Appearance", "appearance"),
            ("应用数据", "App data", "data"), ("应用快捷键", "App shortcuts", "keyboard")
        ]
        for language in ["zh-CN", "en"] {
            host.preferences.language = language
            for theme in ["light", "dark"] {
                host.preferences.theme = theme; applyContext(host.context)
                var seen: Set<String> = []
                for page in ["general", "official.screenshot", "official.clipboard", "example.imported"] {
                    window.navigate(page); window.contentView?.layoutSubtreeIfNeeded()
                    XCTAssertEqual(window.categoryButtons.count, window.categories.count)
                    for (title, button) in window.categoryButtons {
                        let group = try XCTUnwrap(groups.first { (language == "en" ? $0.1 : $0.0) == title })
                        XCTAssertEqual(button.glyph, "settings-groups/" + group.2, "\(theme)/\(page)/\(title)")
                        XCTAssertNil(button.glyphTint, "Navigation icons inherit the selected or unselected text color.")
                        let width = button.bounds.width - 49
                        let height = (title as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: [.font: button.font!]).height
                        XCTAssertLessThanOrEqual(ceil(height), button.bounds.height, title)
                        seen.insert(group.2)
                    }
                    let links = try XCTUnwrap(window.categoryList)
                    for button in links.arrangedSubviews.compactMap({ $0 as? ActionButton }) {
                        button.performClick(nil)
                        let selectedWidth = (button.title as NSString).size(withAttributes: [.font: try XCTUnwrap(button.font)]).width
                        XCTAssertLessThanOrEqual(ceil(selectedWidth), button.bounds.width - 49, button.title)
                        XCTAssertEqual(window.selectedSection, button.title)
                        XCTAssertTrue(button.selected)
                        XCTAssertEqual(window.categoryButtons.values.filter(\.selected).count, 1)
                    }
                }
                XCTAssertEqual(seen, Set(groups.map { $0.2 }))
                XCTAssertTrue(host.runtime.runs.isEmpty)
            }
        }
    }

    func testThemeSelectorSavesAndRendersMainPages() throws {
        _ = NSApplication.shared
        let menu = NSApp.mainMenu, appearance = NSApp.appearance
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { NSApp.mainMenu = menu; NSApp.appearance = appearance; try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice)
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.11.34")
        host.preferences.menuBar = false
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        for language in ["zh-CN", "en"] {
            host.preferences.language = language
            for theme in ["light", "dark", "system"] {
                window.navigate("general")
                let controls = descendants(try XCTUnwrap(window.contentView))
                XCTAssertFalse(controls.contains { $0.identifier?.rawValue == "general.skin" })
                let selector = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "general.theme" } as? Popup)
                XCTAssertEqual(selector.choices.map(\.0), language == "en" ? ["System", "Light", "Dark"] : ["跟随系统", "浅色", "深色"])
                let index = try XCTUnwrap(selector.choices.firstIndex { $0.1 == theme })
                selector.selectItem(at: index); selector.changed()
                let saved = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: host.preferencesURL))
                XCTAssertEqual(saved.theme, theme)
                XCTAssertEqual(host.context["theme"], theme)
                XCTAssertEqual(host.context["skin"], "classic")
                for page in ["home", "discover", "statistics", "my", "general"] {
                    window.navigate(page)
                    let view = try XCTUnwrap(window.contentView)
                    view.layoutSubtreeIfNeeded()
                    XCTAssertEqual(window.page, page)
                    let active = descendants(view).compactMap { $0 as? ActionButton }.filter { $0.tone == .navigation && $0.selected }
                    XCTAssertEqual(active.compactMap { $0.identifier?.rawValue }, page == "general" ? [] : ["host." + page])
                    if theme == "system" {
                        XCTAssertNil(NSApp.appearance)
                    } else {
                        XCTAssertEqual(window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), theme == "dark" ? .darkAqua : .aqua)
                    }
                }
            }
        }
    }

    func testLegacySkinDoesNotOverrideThemeLanguageOrShortcuts() throws {
        let host = HostApp()
        XCTAssertEqual(host.preferences.theme, "system")
        XCTAssertEqual(host.context["skin"], "classic")
        var saved = Preferences(); saved.theme = "dark"; saved.language = "en"
        let bytes = try JSONEncoder().encode(saved)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertNil(legacy["skin"])
        legacy["skin"] = "warm-workbench"
        host.preferences = try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(host.context["skin"], "classic")
        XCTAssertEqual(host.context["theme"], "dark")
        XCTAssertEqual(host.context["language"], "en")
        XCTAssertEqual(host.preferences.shortcuts["host"]?.display, saved.shortcuts["host"]?.display)
        let resaved = try JSONEncoder().encode(host.preferences)
        XCTAssertNil((try JSONSerialization.jsonObject(with: resaved) as? [String: Any])?["skin"])
    }
}
