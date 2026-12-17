import AppKit
import XCTest
@testable import UtilityPlugin

final class AppSwitchTests: XCTestCase {
    // Quartz global coordinates for a display left of and above the primary display.
    private let target = CGRect(x: -1100, y: -300, width: 900, height: 600)
    private func window(_ pid: pid_t, _ frame: CGRect, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
        [kCGWindowOwnerPID as String: NSNumber(value: pid), kCGWindowLayer as String: layer,
         kCGWindowAlpha as String: alpha, kCGWindowBounds as String: frame.dictionaryRepresentation]
    }

    func testOtherDisplayAndFloatingPanelsDoNotBlockTheTarget() {
        let primary = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        XCTAssertTrue(SwitchWindow.isInFront(target, pid: 1, windows: [
            window(2, primary), window(2, target, layer: 3), window(2, target, alpha: 0),
            window(1, target.offsetBy(dx: 0.5, dy: 0)), window(2, target)
        ]))
    }

    func testFocusedButCoveredWindowStillNeedsRaising() {
        let cover = window(2, target.offsetBy(dx: 200, dy: 0))
        XCTAssertFalse(SwitchWindow.isInFront(target, pid: 1, windows: [cover, window(1, target)]))
        XCTAssertTrue(SwitchWindow.isInFront(target, pid: 1, windows: [window(1, target), cover]))
    }

    func testVisibleSiblingOnAnotherDisplayDoesNotProveRecentWindowIsVisible() {
        let sibling = window(1, CGRect(x: 80, y: 40, width: 900, height: 600))
        XCTAssertFalse(SwitchWindow.isInFront(target, pid: 1, windows: [sibling]))
        XCTAssertFalse(SwitchWindow.isInFront(target, pid: 1, windows: [sibling, window(2, target), window(1, target)]))
    }
}
