import AppKit
import XCTest
@testable import ToolboxUI

final class ReminderDialogTests: XCTestCase {
    @MainActor func testReminderPrimaryButtonFollowsSkinAndKeepsSafeAction() throws {
        _ = NSApplication.shared
        let previousAppearance = NSApp.appearance
        defer { Style.setSkin("classic"); NSApp.appearance = previousAppearance }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        for (skin, dark) in [("classic", false), ("clear-sky", false), ("warm-workbench", false), ("rose-white", false), ("rose-white", true), ("lavender", false), ("lavender", true)] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            Style.setSkin(skin)
            var checked = false
            DispatchQueue.main.async {
                guard let panel = NSApp.modalWindow, let root = panel.contentView,
                      let keep = descendants(root).compactMap({ $0 as? ActionButton }).first(where: { $0.title == "Keep" }),
                      let bitmap = keep.bitmapImageRepForCachingDisplay(in: keep.bounds) else {
                    XCTFail("Reminder button did not appear"); NSApp.stopModal(withCode: .cancel); return
                }
                keep.cacheDisplay(in: keep.bounds, to: bitmap)
                guard let actual = bitmap.colorAt(x: bitmap.pixelsWide / 4, y: bitmap.pixelsHigh / 6)?.usingColorSpace(.sRGB) else {
                    XCTFail("Could not inspect button color"); NSApp.stopModal(withCode: .cancel); return
                }
                if dark || skin == "classic" || skin == "clear-sky" { XCTAssertGreaterThan(actual.blueComponent, actual.redComponent + 0.3) }
                else if skin == "warm-workbench" { XCTAssertGreaterThan(actual.redComponent, actual.blueComponent + 0.1); XCTAssertGreaterThan(actual.greenComponent, actual.blueComponent + 0.05) }
                else if skin == "lavender" { XCTAssertGreaterThan(actual.blueComponent, actual.greenComponent + 0.5) }
                else { XCTAssertGreaterThan(actual.redComponent, actual.greenComponent + 0.25) }
                XCTAssertTrue(panel.defaultButtonCell === keep.cell)
                checked = true; keep.performClick(nil)
            }
            XCTAssertFalse(presentReminder(title: "Confirm", message: "Keep the current data?", primary: "Keep", secondary: "Discard"))
            XCTAssertTrue(checked)
        }
    }

    @MainActor func testReminderCentersAtUpperThirdOfVisibleMainWindow() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 83, y: 117, width: 720, height: 540), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil); window.makeMain()
        defer { window.orderOut(nil) }
        var checked = false
        DispatchQueue.main.async {
            defer { NSApp.stopModal(withCode: .cancel) }
            guard let panel = NSApp.modalWindow else { return XCTFail("Reminder did not appear") }
            XCTAssertEqual(panel.frame.midX, window.frame.midX, accuracy: 1)
            XCTAssertEqual(window.frame.maxY - panel.frame.midY, window.frame.height / 3, accuracy: 1)
            checked = true
        }
        XCTAssertFalse(presentReminder(title: "居中提醒", message: "太棒啦，所有轻应用均已是最新版了！", primary: "知道了"))
        XCTAssertTrue(checked)
    }

    @MainActor func testDialogUsesCurrentWindowAndDialogSizes() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 100, y: 120, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; panel.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.orderOut(nil); panel.orderOut(nil) }
        for frame in [CGRect(x: 100, y: 120, width: 800, height: 600), CGRect(x: -700, y: 40, width: 600, height: 450)] {
            window.setFrame(frame, display: false)
            for height in [180.0, 320.0] {
                panel.setContentSize(NSSize(width: 400, height: height))
                centerDialog(panel, relativeTo: window)
                XCTAssertEqual(panel.frame.midX, window.frame.midX, accuracy: 1)
                XCTAssertEqual(window.frame.maxY - panel.frame.midY, window.frame.height / 3, accuracy: 1)
            }
        }
    }

    @MainActor func testHiddenMainWindowFallsBackToScreenCentering() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: -700, y: 40, width: 600, height: 450), styleMask: [.titled], backing: .buffered, defer: false)
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; panel.isReleasedWhenClosed = false
        window.orderOut(nil)
        panel.center()
        let expected = panel.frame
        panel.setFrameOrigin(.zero)
        centerDialog(panel, relativeTo: window)
        XCTAssertEqual(panel.frame, expected)
    }

    @MainActor func testDuplicateReminderDoesNotOpenAnotherModal() {
        _ = NSApplication.shared
        var checked = false
        DispatchQueue.main.async {
            // These also let a regressed nested modal return, so the test reports a failure rather than hanging.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { NSApp.stopModal(withCode: .cancel) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSApp.stopModal(withCode: .cancel) }
            let existing = NSApp.modalWindow
            XCTAssertFalse(presentReminder(title: "Permission test", message: "Synthetic permission message", primary: "Back"))
            XCTAssertTrue(NSApp.modalWindow === existing)
            XCTAssertEqual(NSApp.windows.filter { $0.isVisible && $0.title == "Permission test" }.count, 1)
            checked = true; NSApp.stopModal(withCode: .cancel)
        }
        XCTAssertFalse(presentReminder(title: "Permission test", message: "Synthetic permission message", primary: "Back"))
        XCTAssertTrue(checked)
    }
}
