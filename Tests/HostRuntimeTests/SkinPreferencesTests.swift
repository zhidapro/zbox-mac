import XCTest
import AppKit
import ToolboxCore
import ToolboxUI
@testable import zBox

final class SkinPreferencesTests: XCTestCase {
    @MainActor func testDiscoverAndDetailsStatusBadgesFollowSkin() throws {
        _ = NSApplication.shared
        let originalSkin = Style.skin, originalAppearance = NSApp.appearance
        defer { Style.setSkin(originalSkin); NSApp.appearance = originalAppearance }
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
        func labels(in view: NSView) -> [NSTextField] {
            if let label = view as? NSTextField { return [label] }
            return view.subviews.flatMap(labels)
        }
        for skin in ["classic", "clear-sky", "warm-workbench", "rose-white", "lavender", "minimal"] {
            for theme in ["light", "dark"] {
                host.preferences.skin = skin; host.preferences.theme = theme; applyContext(host.context)
                for (page, statuses) in [("discover", ["Enabled", "Disabled"]), ("details:official.screenshot", ["Enabled"]), ("details:example.imported", ["Disabled"])] {
                    window.navigate(page)
                    let fields = labels(in: try XCTUnwrap(window.contentView))
                    for status in statuses {
                        let field = try XCTUnwrap(fields.first { $0.stringValue == status })
                        let surface = try XCTUnwrap(field.superview as? Surface)
                        let foreground = status == "Enabled" ? Style.link : Style.secondary
                        let background = status == "Enabled" ? Style.soft : Style.canvas
                        window.effectiveAppearance.performAsCurrentDrawingAppearance {
                            XCTAssertEqual(field.textColor?.usingColorSpace(.sRGB), foreground.usingColorSpace(.sRGB))
                            XCTAssertEqual(surface.color.usingColorSpace(.sRGB), background.usingColorSpace(.sRGB))
                        }
                    }
                }
            }
        }
    }

    @MainActor func testSettingsNavigationIconsAcrossSkinsAndLanguages() throws {
        _ = NSApplication.shared
        let originalAppearance = NSApp.appearance
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root); Style.setSkin(nil); NSApp.appearance = originalAppearance }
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
        for skin in ["clear-sky", "warm-workbench", "rose-white", "lavender", "minimal", "classic"] {
            for language in ["zh-CN", "en"] {
                host.preferences.skin = skin; host.preferences.language = language
                for theme in ["light", "dark"] {
                    host.preferences.theme = theme; applyContext(host.context)
                    var seen: Set<String> = []
                    for page in ["general", "official.screenshot", "official.clipboard", "example.imported"] {
                        window.navigate(page); window.contentView?.layoutSubtreeIfNeeded()
                        XCTAssertEqual(window.categoryButtons.count, window.categories.count)
                        for (title, button) in window.categoryButtons {
                            let group = try XCTUnwrap(groups.first { (language == "en" ? $0.1 : $0.0) == title })
                            XCTAssertEqual(button.glyph, "settings-groups/" + group.2, "\(skin)/\(theme)/\(page)/\(title)")
                            let tint = try XCTUnwrap(button.glyphTint)
                            var resolved = tint
                            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance { resolved = tint.usingColorSpace(.sRGB)! }
                            if theme == "dark" { XCTAssertEqual(resolved, Style.color(skin == "minimal" ? 0xB4B4B4 : 0xA9B5C6)) }
                            let width = button.bounds.width - 49
                            let height = (title as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: [.font: button.font!]).height
                            XCTAssertLessThanOrEqual(ceil(height), button.bounds.height, title)
                            seen.insert(group.2)
                        }
                        for button in window.categoryList!.arrangedSubviews.compactMap({ $0 as? ActionButton }) {
                            button.performClick(nil)
                            XCTAssertEqual(window.selectedSection, button.title)
                            XCTAssertEqual(window.categoryButtons.values.filter(\.selected).count, 1)
                        }
                    }
                    XCTAssertEqual(seen, Set(groups.map { $0.2 }))
                    XCTAssertTrue(host.runtime.runs.isEmpty)
                }
            }
        }
    }
    @MainActor func testWarmSkinSelectorSavesAndRendersMainPages() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root); applyContext(["skin": "classic", "theme": "system"]) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice)
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.11.34")
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        window.navigate("general")
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        for skin in ["warm-workbench", "rose-white", "lavender", "minimal"] {
            window.navigate("general")
            let selector = try XCTUnwrap(descendants(try XCTUnwrap(window.contentView)).first { $0.identifier?.rawValue == "general.skin" } as? Popup)
            let index = try XCTUnwrap(selector.choices.firstIndex { $0.1 == skin })
            selector.selectItem(at: index); selector.changed()
            XCTAssertEqual(host.preferences.skin, skin)
            XCTAssertEqual(host.context["skin"], skin)
            for page in ["home", "discover", "statistics", "my", "general"] {
                window.navigate(page); window.contentView?.layoutSubtreeIfNeeded()
                XCTAssertEqual(window.page, page)
                XCTAssertEqual(Style.skin, skin)
            }
        }
        for (language, title, sky) in [("zh-CN", "暖白色", "晴空蓝"), ("en", "Warm White", "Sky Blue")] {
            host.preferences.language = language; window.navigate("general")
            let selector = try XCTUnwrap(descendants(try XCTUnwrap(window.contentView)).first { $0.identifier?.rawValue == "general.skin" } as? Popup)
            XCTAssertEqual(selector.choices.first { $0.1 == "warm-workbench" }?.0, title)
            XCTAssertEqual(selector.choices.first { $0.1 == "clear-sky" }?.0, sky)
            XCTAssertEqual(selector.choices.first { $0.1 == "lavender" }?.0, language == "en" ? "Lavender" : "薰衣草")
        }
    }
    func testWarmSkinIsSentToLightAppsAndUnknownSkinsFallBack() {
        let host = HostApp()
        host.preferences.skin = "warm-workbench"
        XCTAssertEqual(host.context["skin"], "warm-workbench")
        host.preferences.skin = "unknown"
        XCTAssertEqual(host.context["skin"], "classic")
    }
    func testNewInstallDefaultsToClearSkyButLegacyPreferencesKeepClassic() throws {
        XCTAssertEqual(Preferences().skin, "clear-sky")
        var saved = Preferences(); saved.theme = "dark"; saved.language = "en"
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        legacy.removeValue(forKey: "skin")
        let decoded = try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(decoded.skin)
        XCTAssertEqual(decoded.theme, "dark")
        XCTAssertEqual(decoded.language, "en")
        XCTAssertEqual(decoded.shortcuts["host"]?.display, saved.shortcuts["host"]?.display)
        for skin in ["clear-sky", "warm-workbench", "rose-white", "lavender", "classic"] {
            saved.skin = skin
            let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(saved))
            XCTAssertEqual(restored.skin, skin)
            XCTAssertEqual(restored.theme, "dark")
        }
    }
}
