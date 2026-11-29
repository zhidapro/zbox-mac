import AppKit
import XCTest
@testable import zBox

final class ShortcutTests: XCTestCase {
    func testHomeShortcutDisplayMigratesLegacyPreferencesAndPreservesOptOut() throws {
        XCTAssertEqual(Preferences().showHomeShortcuts, true)
        var saved = Preferences(); saved.theme = "dark"
        saved.shortcuts["official.translator"] = Binding(code: 16, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ Y")
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        legacy.removeValue(forKey: "showHomeShortcuts")
        var decoded = try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNotEqual(decoded.showHomeShortcuts, false, "Missing legacy setting defaults to visible")
        XCTAssertEqual(decoded.theme, "dark")
        XCTAssertEqual(decoded.shortcuts["official.translator"]?.displayTitle, "⌥ Y")
        for visible in [false, true] {
            decoded.showHomeShortcuts = visible
            decoded = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(decoded))
            XCTAssertEqual(decoded.showHomeShortcuts, visible)
            XCTAssertEqual(decoded.shortcuts["official.translator"]?.displayTitle, "⌥ Y")
        }
    }
    func testTranslatorDefaultsMigrateOnceAndPreserveCustomOrClearedBindings() throws {
        let option = NSEvent.ModifierFlags.option.rawValue
        XCTAssertEqual(Preferences().shortcuts["official.translator"]?.code, 17)
        XCTAssertEqual(Preferences().shortcuts["official.diff"]?.code, 2)
        var legacy = Preferences(); legacy.translatorShortcutDefaultsApplied = nil
        legacy.shortcuts["official.translator"] = nil
        legacy.shortcuts["official.diff"] = Binding(code: 17, flags: option, display: "⌥ T")
        var saved = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(legacy))
        saved.applyTranslatorShortcutDefaults()
        XCTAssertEqual(saved.shortcuts["official.translator"]?.displayTitle, "⌥ T")
        XCTAssertEqual(saved.shortcuts["official.diff"]?.displayTitle, "⌥ D")
        saved.shortcuts["official.translator"] = nil; saved.applyTranslatorShortcutDefaults()
        XCTAssertNil(saved.shortcuts["official.translator"], "Do not restore a user-cleared shortcut")
        var customized = legacy
        customized.shortcuts["official.diff"] = Binding(code: 3, flags: option, display: "⌥ F")
        customized.shortcuts["official.translator"] = Binding(code: 16, flags: option, display: "⌥ Y")
        customized.applyTranslatorShortcutDefaults()
        XCTAssertEqual(customized.shortcuts["official.diff"]?.code, 3)
        XCTAssertEqual(customized.shortcuts["official.translator"]?.code, 16)
        var occupied = legacy
        occupied.shortcuts["custom.action"] = Binding(code: 2, flags: option, display: "⌥ D")
        occupied.applyTranslatorShortcutDefaults()
        XCTAssertEqual(occupied.shortcuts["custom.action"]?.code, 2)
        XCTAssertNil(occupied.shortcuts["official.translator"], "Never introduce a duplicate binding")
        var cleared = legacy; cleared.shortcuts["official.diff"] = nil; cleared.applyTranslatorShortcutDefaults()
        XCTAssertNil(cleared.shortcuts["official.diff"])
        XCTAssertEqual(cleared.shortcuts["official.translator"]?.code, 17)
    }
    func testLegacyFunctionKeyLabelsAreRebuiltFromKeyCodes() throws {
        for (code, name) in ShortcutField.keyNames {
            let binding = Binding(code: code, flags: NSEvent.ModifierFlags([.control, .command]).rawValue, display: "⌃ ⌘ ?")
            let decoded = try JSONDecoder().decode(Binding.self, from: JSONEncoder().encode(binding))
            XCTAssertEqual(decoded.displayTitle, "⌃ ⌘ " + name)
        }
    }

    @MainActor func testSpecialKeysUsePrintableNames() throws {
        _ = NSApplication.shared
        let field = ShortcutField("")
        for (code, characters, expected) in [(122, "\u{F704}", "F1"), (120, "\u{F705}", "F2"), (90, "\u{F717}", "F20"), (126, "\u{F700}", "↑"), (123, "\u{F702}", "←"), (115, "\u{F729}", "Home")] {
            var recorded: String?
            field.saved = { _, _, name in recorded = name; return true }
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code)))
            field.keyDown(with: event)
            XCTAssertEqual(recorded, expected)
        }
    }
}
