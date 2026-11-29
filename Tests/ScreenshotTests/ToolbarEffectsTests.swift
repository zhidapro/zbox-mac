import AppKit
import ScreenshotSupport
import ToolboxCore
import ToolboxUI
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class ToolbarEffectsTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func editor(_ state: CaptureEffectsState = CaptureEffectsState()) throws -> CaptureEditor {
        _ = NSApplication.shared
        let context = try XCTUnwrap(CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        let editor = CaptureEditor(display: CapturedDisplay(screen: try XCTUnwrap(NSScreen.main), image: try XCTUnwrap(context.makeImage()), windows: []), effects: state, stylesURL: nil)
        editor.frame.size = CGSize(width: 1000, height: 800); editor.selection = CGRect(x: 150, y: 300, width: 600, height: 400)
        state.changed = { [weak editor] in editor?.refreshEffects() }
        editor.layoutSubtreeIfNeeded(); return editor
    }
    private func control<T: NSView>(_ editor: CaptureEditor, _ key: String, as type: T.Type = T.self) throws -> T {
        try XCTUnwrap(descendants(editor).first { $0.identifier?.rawValue == key } as? T)
    }
    private func rect(_ editor: CaptureEditor, _ key: String) throws -> CGRect {
        let data = Data(try XCTUnwrap(editor.testingState()[key]).utf8)
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [CGFloat])
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
    private func escape() -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    }
    func testGroupDragKeepsHintsAndOptionsTogetherAndInsideScreen() throws {
        let editor = try editor(); editor.chooseTool("rectangle"); editor.layoutSubtreeIfNeeded()
        let before = try rect(editor, "toolbarFrame"), hint = try rect(editor, "hintFrame"), properties = try rect(editor, "propertiesFrame")
        let grip = try control(editor, "capture.toolbar-grip", as: CaptureToolbarGrip.self)
        let selection = editor.selection
        grip.onBegin?(); grip.onDrag?(CGPoint(x: 45, y: 90)); grip.onEnd?()
        XCTAssertEqual(try rect(editor, "toolbarFrame").origin, CGPoint(x: before.minX + 45, y: before.minY + 90))
        XCTAssertEqual(try rect(editor, "hintFrame").minY, hint.minY + 90)
        XCTAssertEqual(try rect(editor, "propertiesFrame").minY, properties.minY + 90)
        XCTAssertEqual(editor.selection, selection)
        let manual = try rect(editor, "toolbarFrame")
        editor.chooseTool("select"); editor.layoutSubtreeIfNeeded(); XCTAssertEqual(try rect(editor, "toolbarFrame"), manual)
        grip.onBegin?(); grip.onDrag?(CGPoint(x: -5000, y: -5000)); grip.onEnd?()
        for key in ["toolbarFrame", "hintFrame"] { XCTAssertTrue(editor.bounds.insetBy(dx: 7, dy: 7).contains(try rect(editor, key))) }
        let restored = try rect(editor, "toolbarFrame")
        grip.onBegin?(); grip.onDrag?(CGPoint(x: 20, y: 120)); editor.keyDown(with: escape()); editor.layoutSubtreeIfNeeded()
        XCTAssertEqual(try rect(editor, "toolbarFrame"), restored)
    }
    func testEffectsAreCompactIconOnlyAndEscapeRestoresAnnotationOptions() throws {
        let editor = try editor(); editor.chooseTool("rectangle"); editor.layoutSubtreeIfNeeded()
        let toolbar = try control(editor, "capture-toolbar", as: NSStackView.self)
        XCTAssertTrue(toolbar.arrangedSubviews.compactMap { $0 as? ActionButton }.allSatisfy(\.iconOnly))
        let effects = try control(editor, "capture.effects", as: ActionButton.self)
        effects.performClick(nil); editor.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.testingState()["effectsVisible"], "true")
        XCTAssertTrue(try XCTUnwrap(editor.subviews.first { $0 is ToolProperties }).isHidden)
        XCTAssertEqual(try rect(editor, "propertiesFrame").height, 48)
        var cancelled = false; editor.onCancel = { cancelled = true }; editor.keyDown(with: escape()); editor.layoutSubtreeIfNeeded()
        XCTAssertFalse(cancelled); XCTAssertEqual(editor.tool, "rectangle")
        XCTAssertFalse(try XCTUnwrap(editor.subviews.first { $0 is ToolProperties }).isHidden)
    }
    func testHintDefaultsOnCloseAndSettingsUpdatePreserveCapture() throws {
        let editor = try editor(), selection = editor.selection
        XCTAssertTrue(ScreenshotSettings().showToolbarHint)
        editor.onHideHint = { editor.effects.settings.showToolbarHint = false; editor.refreshEffects() }
        try control(editor, "capture.hide-hint", as: NSButton.self).performClick(nil); editor.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.testingState()["hintVisible"], "false"); XCTAssertEqual(editor.selection, selection)
        try editor.effects.updateSettings(ScreenshotSettings(["showToolbarHint": "true"]))
        editor.layoutSubtreeIfNeeded(); XCTAssertEqual(editor.testingState()["hintVisible"], "true")
        editor.pinOnSelection = true; editor.effects.settings.showToolbarHint = false; editor.needsLayout = true; editor.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.testingState()["hintVisible"], "true")
        XCTAssertTrue(try control(editor, "capture.hide-hint", as: NSButton.self).isHidden)
    }
    func testRadiusSliderPersistsZeroAndRestoresDefaultAcrossProcesses() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("preferences.json")
        let state = CaptureEffectsState(preferencesURL: file)
        try state.updateSettings(ScreenshotSettings(["cornerRadius": "12"]))
        let editor = try editor(state), slider = try control(editor, "capture.radius-slider", as: NSSlider.self)
        let pixels = try control(editor, "capture.radius-value", as: NSTextField.self)
        XCTAssertFalse(pixels.isEditable); XCTAssertEqual(pixels.stringValue, "12 px")
        slider.doubleValue = 37; slider.sendAction(slider.action, to: slider.target)
        XCTAssertEqual(CaptureEffectsState(preferencesURL: file).radiusOverride, 37)
        XCTAssertEqual(pixels.stringValue, "37 px")
        slider.doubleValue = 0; slider.sendAction(slider.action, to: slider.target)
        try state.updateSettings(ScreenshotSettings(["cornerRadius": "24"]))
        let reopened = CaptureEffectsState(preferencesURL: file)
        try reopened.updateSettings(ScreenshotSettings(["cornerRadius": "24"]))
        XCTAssertEqual(reopened.effectiveSettings.cornerRadius, 0)
        try control(editor, "capture.radius-default", as: ActionButton.self).performClick(nil)
        XCTAssertEqual(pixels.stringValue, "24 px")
        XCTAssertNil(CaptureEffectsState(preferencesURL: file).radiusOverride)
    }
    func testOldBackgroundPreferenceMigratesWithoutInventingRadius() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("preferences.json")
        try Data(#"{"composeBackground":true,"backgroundFile":"existing.png"}"#.utf8).write(to: file)
        let state = CaptureEffectsState(preferencesURL: file)
        XCTAssertTrue(state.composeBackground); XCTAssertNil(state.radiusOverride)
        try state.setRadius(18)
        let reopened = CaptureEffectsState(preferencesURL: file)
        XCTAssertTrue(reopened.composeBackground); XCTAssertEqual(reopened.radiusOverride, 18)
        try reopened.setBackground(false)
        XCTAssertEqual(CaptureEffectsState(preferencesURL: file).radiusOverride, 18)
    }
    func testBackgroundPersistsAcrossSessionsAndMissingBackgroundStaysOff() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("preferences.json"), store = ScreenshotBackgroundStore(directory: folder)
        let state = CaptureEffectsState(preferencesURL: file)
        XCTAssertThrowsError(try state.setBackground(true, store: store)); XCTAssertFalse(state.composeBackground)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        try pngData(XCTUnwrap(context.makeImage()))!.write(to: folder.appendingPathComponent("11111111-1111-1111-1111-111111111111.png"))
        let settings = ScreenshotSettings(["backgroundFile": "11111111-1111-1111-1111-111111111111.png", "paddingLeft": "19"])
        try state.updateSettings(settings); try state.setBackground(true, store: store)
        let reopened = CaptureEffectsState(preferencesURL: file); try reopened.updateSettings(settings)
        XCTAssertTrue(reopened.composeBackground); XCTAssertEqual(reopened.effectiveSettings.backgroundFile, "11111111-1111-1111-1111-111111111111.png")
        try reopened.setBackground(false, store: store)
        XCTAssertNil(reopened.effectiveSettings.backgroundFile); XCTAssertEqual(reopened.settings.backgroundFile, "11111111-1111-1111-1111-111111111111.png")
        XCTAssertFalse(CaptureEffectsState(preferencesURL: file).composeBackground)
        try reopened.setBackground(true, store: store); try reopened.updateSettings(ScreenshotSettings())
        XCTAssertFalse(CaptureEffectsState(preferencesURL: file).composeBackground)
        try state.setBackground(true, store: store)
        let replaced = CaptureEffectsState(preferencesURL: file)
        try replaced.updateSettings(ScreenshotSettings(["backgroundFile": "new-background.png"]))
        XCTAssertFalse(replaced.composeBackground, "A newly imported background must not re-enable an old choice")
    }
    func testFailedPreferenceWriteDoesNotClaimToRememberBackground() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: folder); defer { try? FileManager.default.removeItem(at: folder) }
        let state = CaptureEffectsState(preferencesURL: folder.appendingPathComponent("preferences.json"))
        XCTAssertThrowsError(try state.setBackground(false)); XCTAssertFalse(state.composeBackground)
        XCTAssertThrowsError(try state.setRadius(28)); XCTAssertNil(state.radiusOverride)
    }
    func testLineAndArrowEndpointsCrossClampAndKeepOppositeEnd() {
        for tool in ["line", "arrow"] {
            let mark = Annotation(tool: tool, start: CGPoint(x: 20, y: 30), end: CGPoint(x: 80, y: 70))
            let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
            XCTAssertEqual(mark.resizeHandles, [mark.start, mark.end])
            let resized = mark.resized(handle: 0, to: CGPoint(x: 120, y: -10), in: bounds)
            XCTAssertEqual(resized.start, CGPoint(x: 100, y: 0)); XCTAssertEqual(resized.end, mark.end)
            let crossed = mark.resized(handle: 1, to: CGPoint(x: 5, y: 10), in: bounds)
            XCTAssertEqual(crossed.start, mark.start); XCTAssertEqual(crossed.end, CGPoint(x: 5, y: 10))
            XCTAssertEqual(mark.resized(handle: 1, to: mark.start, in: bounds).end, mark.end)
        }
    }
}
