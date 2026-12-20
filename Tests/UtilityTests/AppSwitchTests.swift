import AppKit
import XCTest
@testable import UtilityPlugin

final class AppSwitchTests: XCTestCase {
    // Quartz global coordinates for a display left of and above the primary display.
    private let target = CGRect(x: -1100, y: -300, width: 900, height: 600)
    private let primary = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let secondary = CGRect(x: -1440, y: -420, width: 1440, height: 900)
    private let sibling = CGRect(x: 80, y: 40, width: 900, height: 600)
    private func window(_ pid: pid_t, _ frame: CGRect, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
        [kCGWindowOwnerPID as String: NSNumber(value: pid), kCGWindowLayer as String: layer,
         kCGWindowAlpha as String: alpha, kCGWindowBounds as String: frame.dictionaryRepresentation]
    }

    func testOtherDisplayAndFloatingPanelsDoNotBlockTheTarget() {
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
        let other = window(1, sibling)
        XCTAssertFalse(SwitchWindow.isInFront(target, pid: 1, windows: [other]))
        XCTAssertFalse(SwitchWindow.isInFront(target, pid: 1, windows: [other, window(2, target), window(1, target)]))
    }

    func testVisibleRecentWindowDoesNotMaskCoveredWindowOnOtherDisplay() {
        let screens = [primary, secondary]
        let windows = [window(1, target), window(2, primary), window(1, sibling)]
        XCTAssertTrue(SwitchWindow.isInFront(target, pid: 1, windows: windows))
        XCTAssertEqual(SwitchWindow.coveredSiblings(of: target, pid: 1, windows: windows, screens: screens), [sibling])
        XCTAssertEqual(SwitchWindow.coveredSiblings(of: sibling, pid: 1, windows: [
            window(1, sibling), window(2, secondary), window(1, target)
        ], screens: screens), [target])
        XCTAssertEqual(SwitchWindow.coveredSiblings(of: target, pid: 1, windows: [
            window(1, target), window(2, primary, layer: 3), window(2, primary, alpha: 0),
            window(1, sibling), window(2, primary)
        ], screens: screens), [])
    }

    func testOnlyTopmostSiblingPerOtherDisplayNeedsRaising() {
        let behind = sibling.offsetBy(dx: 40, dy: 20)
        let sameScreen = target.offsetBy(dx: -20, dy: 20)
        let windows = [window(1, target), window(2, secondary), window(1, sameScreen),
                       window(2, primary), window(1, sibling), window(1, behind)]
        XCTAssertEqual(SwitchWindow.coveredSiblings(of: target, pid: 1, windows: windows, screens: [secondary]), [])
        XCTAssertEqual(SwitchWindow.coveredSiblings(of: target, pid: 1, windows: windows, screens: [primary, secondary]), [sibling])
        XCTAssertEqual(SwitchWindow.coveredSiblings(of: target, pid: 1, windows: [
            window(1, target), window(1, sibling), window(2, primary), window(1, behind)
        ], screens: [primary, secondary]), [])
    }

    func testSpanningWindowBelongsToDisplayWithLargestIntersection() {
        let spanning = CGRect(x: -100, y: 70, width: 800, height: 400)
        XCTAssertEqual(SwitchWindow.coveredSiblings(of: target, pid: 1, windows: [
            window(1, target), window(2, secondary), window(1, spanning)
        ], screens: [secondary, primary]), [])
        XCTAssertEqual(SwitchWindow.coveredSiblings(of: target, pid: 1, windows: [
            window(1, target), window(2, primary), window(1, spanning)
        ], screens: [secondary, primary]), [spanning])
    }
}
