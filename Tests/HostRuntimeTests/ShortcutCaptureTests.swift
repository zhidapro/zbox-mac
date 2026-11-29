import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class ShortcutCaptureTests: XCTestCase {
    @MainActor private func withSettings(_ check: (HostApp, HostWindow) throws -> Void) throws {
        _ = NSApplication.shared
        let menu = NSApp.mainMenu
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { NSApp.mainMenu = menu; try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root)
        host.hotkeys = Hotkeys(); host.preferences.menuBar = false
        host.preferences.language = "zh-CN"
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        window.navigate("general")
        try check(host, window)
    }

    @MainActor private func views(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(views) }

    @MainActor private func controls(_ window: HostWindow, _ id: String) throws -> (ShortcutField, NSButton) {
        let descendants = views(try XCTUnwrap(window.contentView))
        return (try XCTUnwrap(descendants.compactMap { $0 as? ShortcutField }.first { $0.identifier?.rawValue == id }),
                try XCTUnwrap(descendants.compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "shortcut.clear." + id }))
    }

    @MainActor private func startCapture(_ field: ShortcutField) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: field.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        field.mouseDown(with: event)
        XCTAssertTrue(field.capturing)
    }

    @MainActor func testXDuringCapturePreservesExistingShortcutAndRegistration() throws {
        try withSettings { host, window in
            let flags: NSEvent.ModifierFlags = [.command, .control, .option]
            XCTAssertTrue(host.bind("host", code: 90, flags: flags, display: "⌃ ⌥ ⌘ F20"))
            let number = host.shortcutNumber("host")
            let registration = try XCTUnwrap(host.hotkeys.refs[number])
            let before = try Data(contentsOf: host.preferencesURL)
            let (field, clear) = try controls(window, "host")
            try startCapture(field)
            clear.performClick(nil)
            XCTAssertFalse(field.capturing)
            XCTAssertFalse(window.firstResponder === field)
            XCTAssertEqual(host.preferences.shortcuts["host"]?.code, 90, "X while recording must cancel, not delete")
            XCTAssertEqual(host.hotkeys.refs[number], registration)
            XCTAssertNotNil(host.hotkeys.actions[number])
            XCTAssertEqual(try Data(contentsOf: host.preferencesURL), before)
            XCTAssertTrue(try controls(window, "host").0 === field, "Cancellation must not rebuild settings")
        }
    }

    @MainActor func testXCanCancelCaptureWithoutAnExistingShortcut() throws {
        try withSettings { host, window in
            host.clearShortcut("host")
            let (field, clear) = try controls(window, "host")
            XCTAssertFalse(clear.isEnabled)
            try startCapture(field)
            XCTAssertTrue(clear.isEnabled, "The X button must be available while recording an unset shortcut")
            clear.performClick(nil)
            XCTAssertFalse(field.capturing)
            XCTAssertFalse(window.firstResponder === field)
            XCTAssertNil(host.preferences.shortcuts["host"])
            XCTAssertFalse(clear.isEnabled)
        }
    }

    @MainActor func testCancelThenClearAcrossEverySettingsRoute() throws {
        try withSettings { host, window in
            let appKey = "official.switch:com.zbox.synthetic"
            host.preferences.appPaths = [appKey: "/Applications/Synthetic.app"]
            let plugins = HostTools.ids + ["dev.native", "dev.web", "example.imported"]
            var routes = [("general", ["host"])]
            for id in plugins {
                host.runtime.manifests[id] = Manifest(id: id, name: id, runtime: id == "dev.native" ? "native" : "web", entry: "index.html", capabilities: [])
                let keys: [String]
                switch id {
                case "official.input-source": keys = []
                case "official.switch": keys = [appKey]
                case "official.layout": keys = OfficialTools.layouts.map { id + ":" + $0 }
                case "official.recorder": keys = ["recorder.start", "recorder.pause-toggle", "recorder.stop"].map { id + ":" + $0 }
                default: keys = [id]
                }
                routes.append((id, keys))
            }
            for language in ["zh-CN", "en"] {
                host.preferences.language = language
                let cancelTitle = language == "en" ? "Cancel recording" : "取消录入"
                let clearTitle = language == "en" ? "Clear shortcut" : "清除快捷键"
                for enabled in [false, true] {
                    for id in plugins { host.runtime.states[id] = PluginState(installed: true, enabled: enabled) }
                    for (page, keys) in routes {
                        for key in keys { host.preferences.shortcuts[key] = Binding(code: 90, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ F20") }
                        host.savePreferences(); window.navigate(page)
                        let visibleKeys = views(window.contentView!).compactMap { ($0 as? ShortcutField)?.identifier?.rawValue }
                        XCTAssertEqual(visibleKeys.sorted(), keys.sorted(), page)
                        window.selectCategory(page == "general" ? window.t("通用快捷键", "General shortcuts") : window.t("应用快捷键", "App shortcuts"))
                        for key in keys {
                            let (field, clear) = try controls(window, key)
                            let frame = window.frame, root = window.contentView
                            let innerOffset = window.settingsScroll?.contentView.bounds.origin
                            let outerOffset = window.scroll?.contentView.bounds.origin
                            let before = try Data(contentsOf: host.preferencesURL)
                            try startCapture(field)
                            XCTAssertEqual(clear.toolTip, cancelTitle)
                            XCTAssertEqual(clear.accessibilityLabel(), cancelTitle)
                            clear.performClick(nil)
                            XCTAssertFalse(field.capturing, key)
                            XCTAssertTrue(window.contentView === root)
                            XCTAssertEqual(try Data(contentsOf: host.preferencesURL), before, key)
                            XCTAssertEqual(clear.toolTip, clearTitle)
                            XCTAssertTrue(clear.isEnabled)
                            XCTAssertEqual(window.frame, frame)
                            XCTAssertEqual(window.settingsScroll?.contentView.bounds.origin, innerOffset)
                            XCTAssertEqual(window.scroll?.contentView.bounds.origin, outerOffset)

                            clear.performClick(nil)
                            XCTAssertNil(host.preferences.shortcuts[key], "Idle X must still delete: " + key)
                            let (emptyField, emptyClear) = try controls(window, key)
                            XCTAssertFalse(emptyClear.isEnabled)
                            try startCapture(emptyField)
                            XCTAssertTrue(emptyClear.isEnabled)
                            emptyClear.performClick(nil)
                            XCTAssertFalse(emptyField.capturing, key)
                            XCTAssertNil(host.preferences.shortcuts[key])
                            XCTAssertFalse(emptyClear.isEnabled)
                        }
                    }
                }
            }
            XCTAssertEqual(host.preferences.appPaths?[appKey], "/Applications/Synthetic.app")
        }
    }

    @MainActor func testEscapeFocusChangeDeleteAndSuccessfulRecordingStillWork() throws {
        try withSettings { host, window in
            let (field, clear) = try controls(window, "host")
            for cancelWithEscape in [true, false] {
                try startCapture(field)
                if cancelWithEscape {
                    field.keyDown(with: try keyEvent(53, window: window))
                } else { window.makeFirstResponder(nil) }
                XCTAssertFalse(field.capturing)
                XCTAssertEqual(clear.toolTip, "清除快捷键")
                XCTAssertTrue(clear.isEnabled)
                XCTAssertNotNil(host.preferences.shortcuts["host"])
            }
            for code: UInt16 in [51, 117] {
                host.preferences.shortcuts["host"] = Binding(code: 49, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ Space")
                window.render()
                let (recording, _) = try controls(window, "host")
                try startCapture(recording)
                recording.keyDown(with: try keyEvent(code, window: window))
                XCTAssertNil(host.preferences.shortcuts["host"])
            }
            let (empty, _) = try controls(window, "host")
            try startCapture(empty)
            empty.keyDown(with: try keyEvent(90, flags: [.command, .control, .option], window: window))
            XCTAssertEqual(host.preferences.shortcuts["host"]?.code, 90)
            XCTAssertTrue(try controls(window, "host").1.isEnabled)
        }
    }

    @MainActor private func keyEvent(_ code: UInt16, flags: NSEvent.ModifierFlags = [], window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                                      context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
    }
}
