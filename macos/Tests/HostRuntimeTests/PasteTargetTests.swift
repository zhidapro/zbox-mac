import AppKit
import ApplicationServices
import XCTest
@testable import zBox

final class PasteTargetTests: XCTestCase {
    @MainActor func testWindowIdentityFallbackWorksWithoutAXElementsAndRejectsDifferentWindow() throws {
        _ = NSApplication.shared
        let first = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        let second = NSWindow(contentRect: CGRect(x: 120, y: 120, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        first.isReleasedWhenClosed = false; second.isReleasedWhenClosed = false
        defer { first.close(); second.close() }
        first.orderFrontRegardless(); first.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(PasteTarget.frontWindowID(pid: getpid()), CGWindowID(first.windowNumber))
        let target = PasteTarget(pid: getpid(), window: nil, windowID: CGWindowID(first.windowNumber), input: nil)
        let app = AXUIElementCreateApplication(getpid())
        XCTAssertTrue(target.hasOriginalWindow(in: app), "Custom-rendered apps may expose neither AX window nor field")
        second.orderFrontRegardless(); second.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertFalse(target.hasOriginalWindow(in: app), "Never paste to a different window of the same app")
        first.orderFrontRegardless(); first.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(target.hasOriginalWindow(in: app))
        XCTAssertFalse(PasteTarget(pid: getpid(), window: nil, windowID: nil, input: nil).hasOriginalWindow(in: app))
    }
}
