import AppKit
import XCTest
@testable import ToolboxUI

final class AppearanceTests: XCTestCase {
    @MainActor func testTextContrastInBothAppearances() throws {
        func luminance(_ color: NSColor) throws -> Double {
            let rgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
            let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { component -> Double in
                let value = Double(component)
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return components[0] * 0.2126 + components[1] * 0.7152 + components[2] * 0.0722
        }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                for (foreground, background) in [(Style.ink, Style.canvas), (Style.secondary, Style.surface),
                                                 (Style.link, Style.surface), (Style.primaryInk, Style.accentPressed)] {
                    do {
                        let a = try luminance(foreground), b = try luminance(background)
                        XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5, name.rawValue)
                    } catch { XCTFail(String(describing: error)) }
                }
            }
        }
    }

    @MainActor func testAppearanceChangesPreserveBrandColorAndLiveEditor() {
        _ = NSApplication.shared
        let original = NSApp.appearance
        defer { NSApp.appearance = original }
        let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = NSTextView()
        editor.string = "Unsaved text"
        window.contentView = editor
        let selection = NSRange(location: 2, length: 3)
        editor.setSelectedRange(selection)
        let frame = window.frame
        for theme in ["dark", "light", "system"] {
            applyContext(["theme": theme])
            if theme == "system" {
                XCTAssertNil(NSApp.appearance)
            } else {
                let expected: NSAppearance.Name = theme == "dark" ? .darkAqua : .aqua
                XCTAssertEqual(NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), expected)
            }
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                XCTAssertEqual(Style.accent.usingColorSpace(.sRGB), Style.color(0x3B7BF8))
                let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                XCTAssertEqual(Style.surface.usingColorSpace(.sRGB), Style.color(dark ? 0x1E2733 : 0xFFFFFF))
            }
            XCTAssertEqual(editor.string, "Unsaved text")
            XCTAssertEqual(editor.selectedRange(), selection)
            XCTAssertEqual(window.frame, frame)
        }
    }
}
