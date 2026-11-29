import AppKit
import XCTest
import ToolboxCore
@testable import ToolboxUI

final class SkinTests: XCTestCase {
    @MainActor func testMinimalArtworkUsesBothAppearancesAndLegacyFallback() throws {
        var manifest = Manifest(id: "test.icon", name: "Icon", runtime: "web", entry: "index.html", capabilities: [])
        manifest.icon = "original.png"; manifest.hoverIcon = "original-hover.png"
        manifest.appearanceIcons = ["minimal": .init(icon: "light.png", hoverIcon: "light-hover.png"), "minimal-dark": .init(icon: "dark.png", hoverIcon: "dark-hover.png")]
        XCTAssertEqual(manifest.iconPath(skin: "minimal", dark: false), "light.png")
        XCTAssertEqual(manifest.iconPath(skin: "minimal", dark: true, hovered: true), "dark-hover.png")
        manifest.appearanceIcons = nil
        XCTAssertEqual(manifest.iconPath(skin: "minimal", dark: true), "original.png")
    }
    @MainActor func testMinimalContrastAndLiveEditorState() throws {
        _ = NSApplication.shared
        let original = NSApp.appearance
        defer { Style.setSkin(nil); NSApp.appearance = original }
        let editor = NSTextView(); editor.string = "Draft"; editor.setSelectedRange(NSRange(location: 1, length: 2))
        func luminance(_ color: NSColor) -> Double {
            var rgb = color
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance { rgb = color.usingColorSpace(.sRGB)! }
            let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { c -> Double in
                let v = Double(c); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return components[0] * 0.2126 + components[1] * 0.7152 + components[2] * 0.0722
        }
        for theme in ["light", "dark", "system"] {
            applyContext(["skin": "minimal", "theme": theme])
            XCTAssertEqual(Style.skin, "minimal")
            for (foreground, background) in [(Style.ink, Style.canvas), (Style.secondary, Style.surface), (Style.primaryInk, Style.accent), (Style.primaryInk, Style.accentPressed)] {
                let a = luminance(foreground), b = luminance(background)
                XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5)
            }
            XCTAssertEqual(editor.string, "Draft")
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 2))
        }
    }
    @MainActor func testSwitchingSkinPreservesEditorAndDarkPalette() throws {
        _ = NSApplication.shared
        let original = NSApp.appearance
        defer { Style.setSkin(nil); NSApp.appearance = original }
        let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = NSTextView(); editor.string = "Unsaved text"; editor.setSelectedRange(NSRange(location: 2, length: 3))
        window.contentView = editor
        let frame = window.frame
        func resolved(_ color: NSColor) -> NSColor {
            var result = color
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance { result = color.usingColorSpace(.sRGB)! }
            return result
        }
        applyContext(["theme": "dark", "skin": "classic"])
        let dark = [Style.ink, Style.canvas, Style.sidebar, Style.secondary].map(resolved)
        applyContext(["theme": "dark", "skin": "clear-sky"])
        XCTAssertEqual(dark, [Style.ink, Style.canvas, Style.sidebar, Style.secondary].map(resolved))
        XCTAssertFalse(Style.clearSky)
        applyContext(["theme": "dark", "skin": "warm-workbench"])
        XCTAssertEqual(dark, [Style.ink, Style.canvas, Style.sidebar, Style.secondary].map(resolved))
        XCTAssertFalse(Style.colorIcons)
        applyContext(["theme": "dark", "skin": "rose-white"])
        XCTAssertEqual(dark, [Style.ink, Style.canvas, Style.sidebar, Style.secondary].map(resolved))
        XCTAssertFalse(Style.colorIcons)
        applyContext(["theme": "dark", "skin": "lavender"])
        XCTAssertEqual(dark, [Style.ink, Style.canvas, Style.sidebar, Style.secondary].map(resolved))
        XCTAssertFalse(Style.colorIcons)
        applyContext(["theme": "light", "skin": "lavender"])
        XCTAssertEqual(Style.skin, "lavender")
        XCTAssertTrue(Style.colorIcons)
        XCTAssertEqual(resolved(Style.canvas), Style.color(0xF4F1FF))
        XCTAssertEqual(resolved(Style.sidebar), Style.color(0xECE8FF))
        XCTAssertEqual(resolved(Style.accent), Style.color(0x6828FF))
        XCTAssertEqual(resolved(Style.selection), Style.color(0xE0D5FF))
        XCTAssertEqual(editor.string, "Unsaved text")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 3))
        XCTAssertEqual(window.frame, frame)
        applyContext(["theme": "light", "skin": "rose-white"])
        XCTAssertEqual(Style.skin, "rose-white")
        XCTAssertTrue(Style.colorIcons)
        XCTAssertEqual(resolved(Style.canvas), Style.color(0xF8F5F5))
        XCTAssertEqual(resolved(Style.sidebar), Style.color(0xF0E7E8))
        XCTAssertEqual(resolved(Style.accent), Style.color(0xA8103D))
        XCTAssertEqual(editor.string, "Unsaved text")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 3))
        XCTAssertEqual(window.frame, frame)
        applyContext(["theme": "light", "skin": "warm-workbench"])
        XCTAssertEqual(Style.skin, "warm-workbench")
        XCTAssertTrue(Style.colorIcons)
        XCTAssertEqual(resolved(Style.canvas), Style.color(0xF6F4EF))
        XCTAssertEqual(resolved(Style.sidebar), Style.color(0xEBE8E0))
        XCTAssertEqual(resolved(Style.accent), Style.color(0x927658))
        XCTAssertEqual(editor.string, "Unsaved text")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 3))
        applyContext(["theme": "light", "skin": "clear-sky"])
        XCTAssertTrue(Style.clearSky)
        XCTAssertEqual(resolved(Style.canvas), Style.color(0xF7F8FA))
        XCTAssertEqual(editor.string, "Unsaved text")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 3))
        XCTAssertEqual(window.frame, frame)
        applyContext(["theme": "light"])
        XCTAssertFalse(Style.clearSky)
        XCTAssertEqual(resolved(Style.canvas), Style.color(0xF7F9FC))
    }
}
