import XCTest
@testable import ToolboxCore

final class RecordingTests: XCTestCase {
    func testDefaultsAndInvalidPersistedValues() {
        let defaults = RecordingSettings()
        XCTAssertFalse(defaults.confirmBeforeClosing)
        XCTAssertTrue(RecordingSettings(["confirmBeforeClosing": "true"]).confirmBeforeClosing)
        XCTAssertFalse(RecordingSettings(["confirmBeforeClosing": "false"]).confirmBeforeClosing)
        XCTAssertEqual(defaults.countdown, 3); XCTAssertEqual(defaults.fps, 25)
        XCTAssertTrue(defaults.cursor); XCTAssertTrue(defaults.clicks)
        XCTAssertFalse(defaults.systemAudio); XCTAssertFalse(defaults.keys)
        XCTAssertEqual(defaults.microphone, "none"); XCTAssertEqual(defaults.camera, "none")
        for invalid in ["nan", "inf", "-1", "1441", "not a number"] {
            XCTAssertEqual(RecordingSettings(["durationMinutes": invalid]).durationMinutes, 0)
        }
        let invalid = RecordingSettings(["fps": "500", "countdown": "-1", "quality": "unknown", "format": "exe"])
        XCTAssertEqual(invalid.fps, 25); XCTAssertEqual(invalid.countdown, 3)
        XCTAssertEqual(invalid.format, "mp4"); XCTAssertEqual(invalid.quality, "high")
    }
    func testRetinaOutputIsEvenAndCappedWithoutUpscaling() {
        let high = RecordingSettings()
        XCTAssertEqual(high.outputSize(points: CGSize(width: 800, height: 450), scale: 2), CGSize(width: 1600, height: 900))
        XCTAssertEqual(high.outputSize(points: CGSize(width: 2560, height: 1440), scale: 2), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(high.outputSize(points: CGSize(width: 333, height: 221), scale: 1), CGSize(width: 332, height: 220))
        XCTAssertEqual(RecordingSettings(["quality": "ultra"]).outputSize(points: CGSize(width: 4000, height: 2000), scale: 2), CGSize(width: 3840, height: 1920))
    }
    func testSelectionConversionUsesDisplayLocalCoordinates() {
        XCTAssertEqual(RecordingSettings.sourceRect(CGRect(x: 100, y: 300, width: 640, height: 360), screenHeight: 900), CGRect(x: 100, y: 240, width: 640, height: 360))
        XCTAssertEqual(RecordingSettings.sourceRect(CGRect(x: 0, y: 0, width: 1920, height: 1080), screenHeight: 1080), CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }
    func testDeclaredRecordingActionsRejectUndeclaredArguments() throws {
        var manifest = Manifest(id: "official.recording", name: "任意录屏", runtime: "native", entry: "RecordingPlugin", capabilities: ["screen.capture"], version: "1.0.0")
        manifest.actions = [PluginAction(id: "open", title: "圈选范围"), PluginAction(id: "recording.stop", title: "停止并保存")]
        try PluginInvocation(pluginID: manifest.id, action: "open").validate(manifest: manifest, forAgent: false)
        try PluginInvocation(pluginID: manifest.id, action: "recording.stop").validate(manifest: manifest, forAgent: false)
        XCTAssertThrowsError(try PluginInvocation(pluginID: manifest.id, action: "open", arguments: ["path": "/tmp/test"]).validate(manifest: manifest, forAgent: false))
        XCTAssertThrowsError(try PluginInvocation(pluginID: manifest.id, action: "open").validate(manifest: manifest, forAgent: true))
        XCTAssertEqual(OfficialTools.names["official.recording"], "任意录屏")
    }
}
