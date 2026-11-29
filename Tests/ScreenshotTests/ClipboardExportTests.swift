import AppKit
import ImageIO
import XCTest
import ToolboxCore
@testable import ScreenshotPlugin

@MainActor
final class ClipboardExportTests: XCTestCase {
    private final class TerminationObserver: NSObject, NSApplicationDelegate {
        var onTerminate: (() -> Void)?
        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            onTerminate?()
            return .terminateCancel
        }
    }

    private func snapshot(_ pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
    }

    func testCopySurvivesProducerExit() async throws {
        if ProcessInfo.processInfo.environment["ZBOX_COPY_EXIT_PROBE"] == "1" {
            let application = NSApplication.shared
            application.setActivationPolicy(.accessory)
            let app = ScreenshotApp()
            application.delegate = app
            defer { withExtendedLifetime(app) {} }
            app.request = Message("capture"); app.started = monotonicMS()
            let context = try XCTUnwrap(CGContext(data: nil, width: 48, height: 32, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(NSColor.systemBlue.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
            app.output(try XCTUnwrap(context.makeImage()), action: "copy")
            try await Task.sleep(for: .seconds(8))
            XCTFail("Copy did not terminate its producer")
            return
        }
        let pasteboard = NSPasteboard.general
        let previous = snapshot(pasteboard)
        defer { pasteboard.clearContents(); pasteboard.writeObjects(previous) }
        pasteboard.clearContents(); pasteboard.setString("before capture", forType: .string)
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xctest", "-XCTest", "ScreenshotTests.ClipboardExportTests/testCopySurvivesProducerExit",
            Bundle(for: Self.self).bundleURL.path]
        process.environment = ProcessInfo.processInfo.environment.merging(["ZBOX_COPY_EXIT_PROBE": "1"]) { _, new in new }
        process.standardOutput = output; process.standardError = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let deadline = Date().addingTimeInterval(10)
        while process.isRunning, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        guard !process.isRunning else { XCTFail("Copy process did not finish"); return }
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertTrue(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).contains("completed"))
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            let data = try XCTUnwrap(pasteboard.data(forType: type), "Missing \(type.rawValue) after producer exit")
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, 48); XCTAssertEqual(image.height, 32)
        }
        XCTAssertNotNil(NSImage(pasteboard: pasteboard))
    }

    func testCopyKeepsEditorUntilImageIsReadableInPNGAndTIFF() async throws {
        let application = NSApplication.shared
        let previousDelegate = application.delegate
        let observer = TerminationObserver()
        application.delegate = observer
        let pasteboard = NSPasteboard.general
        let previous = snapshot(pasteboard)
        let app = ScreenshotApp()
        defer {
            app.session.close()
            application.delegate = previousDelegate
            pasteboard.clearContents(); pasteboard.writeObjects(previous)
        }
        pasteboard.clearContents(); pasteboard.setString("before capture", forType: .string)
        let context = try XCTUnwrap(CGContext(data: nil, width: 320, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.systemBlue.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 200))
        let editor = CaptureEditor(display: CapturedDisplay(screen: try XCTUnwrap(NSScreen.main),
            image: try XCTUnwrap(context.makeImage()), windows: []), stylesURL: nil)
        let panel = CapturePanel(contentRect: CGRect(x: 40, y: 40, width: 1200, height: 800),
            styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.contentView = editor
        editor.selection = editor.bounds
        editor.onOutput = { image, action in app.output(image, action: action) }
        app.session.panels = [panel]; app.session.editors = [editor]
        app.request = Message("capture"); app.started = monotonicMS()
        panel.orderFrontRegardless()
        let completed = expectation(description: "Copy completes after publishing the image")
        observer.onTerminate = {
            XCTAssertFalse(panel.isVisible)
            XCTAssertNotNil(pasteboard.data(forType: .png))
            XCTAssertNotNil(pasteboard.data(forType: .tiff))
            completed.fulfill()
        }

        func buttons(_ view: NSView) -> [NSButton] {
            ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
        }
        let copy = try XCTUnwrap(buttons(editor).first { $0.title == "复制" })
        copy.performClick(nil)
        XCTAssertTrue(panel.isVisible, "Do not signal completion by hiding the editor while the clipboard still has old content")
        XCTAssertEqual(pasteboard.string(forType: .string), "before capture")
        copy.performClick(nil)
        await fulfillment(of: [completed], timeout: 5)

        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            let data = try XCTUnwrap(pasteboard.data(forType: type), "Missing \(type.rawValue) image")
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, 320); XCTAssertEqual(image.height, 200)
        }
        XCTAssertNotNil(NSImage(pasteboard: pasteboard))
    }
}
