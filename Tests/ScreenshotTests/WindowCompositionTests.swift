import AppKit
import ScreenCaptureKit
import XCTest
import ScreenshotSupport
@testable import ScreenshotPlugin

@MainActor
final class WindowCompositionTests: XCTestCase {
    func testClickingAWindowAndImmediatelyCopyingPreservesItsTransparentCorners() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let frame = CGRect(x: screen.frame.midX - 100, y: screen.frame.midY - 60, width: 200, height: 120)
        let fixture = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        fixture.isReleasedWhenClosed = false; fixture.isOpaque = false; fixture.backgroundColor = .clear
        fixture.hasShadow = false
        let surface = NSView(frame: CGRect(origin: .zero, size: frame.size))
        surface.wantsLayer = true; surface.layer?.backgroundColor = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1); surface.layer?.cornerRadius = 20
        fixture.contentView = surface; fixture.orderFrontRegardless(); fixture.displayIfNeeded()
        defer { fixture.close() }
        let content = try await SCShareableContent.currentProcess
        let target = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(fixture.windowNumber) })
        // A green frozen desktop makes a rectangular display crop distinguishable from the red isolated window.
        let display = try XCTUnwrap(CGContext(data: nil, width: Int(screen.frame.width), height: Int(screen.frame.height),
                                             bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        display.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        display.fill(CGRect(origin: .zero, size: screen.frame.size))
        let state = CaptureEffectsState()
        let settings = ScreenshotSettings(["backgroundMode": "color", "backgroundColor": "263858"])
        try state.updateSettings(settings); try state.setBackground(true)
        let editor = CaptureEditor(display: CapturedDisplay(screen: screen, image: try XCTUnwrap(display.makeImage()), windows: [target]),
                                   effects: state, stylesURL: nil)
        defer { editor.closeAuxiliaryPanels() }
        let finished = expectation(description: "Window pixels are ready before output")
        var output: CGImage?
        editor.onOutput = { image, _ in output = image; finished.fulfill() }
        editor.onEffectsError = { error in XCTFail(error.localizedDescription); finished.fulfill() }
        let point = CGPoint(x: screen.frame.width / 2, y: screen.frame.height / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                         windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { editor.mouseDown(with: event) } else { editor.mouseUp(with: event) }
        }
        editor.finish("copy")
        await fulfillment(of: [finished], timeout: 8)
        let image = try XCTUnwrap(output)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let corner = try XCTUnwrap(bitmap.colorAt(x: 0, y: 0))
        let center = try XCTUnwrap(bitmap.colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB))
        XCTAssertEqual(corner.alphaComponent, 0)
        let isolated = try await CaptureBackend.window(target)
        let original = NSBitmapImageRep(cgImage: isolated)
        let originalCenter = try XCTUnwrap(original.colorAt(x: isolated.width / 2, y: isolated.height / 2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(center.redComponent, center.greenComponent)
        XCTAssertEqual(center.redComponent, originalCenter.redComponent, accuracy: 1 / 255)
        XCTAssertEqual(center.greenComponent, originalCenter.greenComponent, accuracy: 1 / 255)
        XCTAssertEqual(center.blueComponent, originalCenter.blueComponent, accuracy: 1 / 255)
    }
}
