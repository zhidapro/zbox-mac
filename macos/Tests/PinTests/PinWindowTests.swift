import AppKit
import XCTest
@testable import PinPlugin

final class PinWindowTests: XCTestCase {
    @MainActor func testCommandWClosesPinAndToolbar() throws {
        _ = NSApplication.shared
        let context = try XCTUnwrap(CGContext(data: nil, width: 200, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let window = PinWindow(image: try XCTUnwrap(context.makeImage()), offset: 0)
        window.makeKeyAndOrderFront(nil)
        let toolbar = try XCTUnwrap(window.childWindows?.first)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                                 windowNumber: window.windowNumber, context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
        XCTAssertTrue(window.performKeyEquivalent(with: event))
        XCTAssertFalse(window.isVisible); XCTAssertFalse(toolbar.isVisible)
    }
    @MainActor func testZoomSliderResizesAndStaysInSyncWithWheelZoom() throws {
        _ = NSApplication.shared
        let context = try XCTUnwrap(CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let window = PinWindow(image: try XCTUnwrap(context.makeImage()), offset: 0)
        defer { window.close() }
        let toolbar = try XCTUnwrap(window.childWindows?.first)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let slider = try XCTUnwrap(descendants(toolbar.contentView!).first { $0.identifier?.rawValue == "pin.zoom" } as? NSSlider)
        let anchor = toolbar.frame
        slider.doubleValue = 150; slider.sendAction(slider.action, to: slider.target)
        let height = window.frame.height
        XCTAssertEqual(toolbar.frame, anchor)
        window.zoom(by: 0.5)
        XCTAssertEqual(slider.doubleValue, 75, accuracy: 0.001)
        XCTAssertEqual(window.frame.height - 4, (height - 4) / 2, accuracy: 1)
        XCTAssertTrue(descendants(toolbar.contentView!).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "75%" })
    }
    @MainActor func testZoomKeepsToolbarAndButtonsAnchoredAndEscapeCloses() throws {
        _ = NSApplication.shared
        let context = try XCTUnwrap(CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let window = PinWindow(image: try XCTUnwrap(context.makeImage()), offset: 0)
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        XCTAssertFalse(window.styleMask.contains(.titled))
        let toolbar = try XCTUnwrap(window.childWindows?.first)
        toolbar.contentView?.layoutSubtreeIfNeeded()
        let anchor = toolbar.frame
        for _ in 0..<20 {
            for zoom in [1.1, 1.1, 0.9, 0.1, 4.0] {
                window.zoom(by: zoom)
                toolbar.contentView?.layoutSubtreeIfNeeded()
                XCTAssertEqual(toolbar.frame, anchor)
            }
        }
        window.setFrameOrigin(NSPoint(x: window.frame.minX + 20, y: window.frame.minY - 20))
        let movedAnchor = toolbar.frame
        XCTAssertEqual(movedAnchor.minX, anchor.minX + 20)
        XCTAssertEqual(movedAnchor.minY, anchor.minY - 20)
        for zoom in [1.1, 0.9, 2.0, 0.5] {
            window.zoom(by: zoom)
            XCTAssertEqual(toolbar.frame, movedAnchor)
        }
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        window.keyDown(with: event)
        XCTAssertFalse(window.isVisible); XCTAssertFalse(toolbar.isVisible)
    }
}
