import AppKit
import XCTest
@testable import WebContainer

final class WebWindowSizingTests: XCTestCase {
    func testFractionUsesScreenHeightAndCentersWithinVisibleFrame() {
        let screen = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let visible = CGRect(x: -1900, y: 20, width: 1880, height: 1020)
        let initial = CGRect(x: 0, y: 0, width: 1360, height: 820)
        let result = WebWindowSizing.initialFrame(initial, screen: screen, visible: visible, minimumHeight: 650, fraction: 0.8)
        XCTAssertEqual(result.width, 1360)
        XCTAssertEqual(result.height, 864)
        XCTAssertEqual(result.midX, visible.midX)
        XCTAssertEqual(result.midY, visible.midY)
        XCTAssertTrue(visible.contains(result))
    }

    func testSmallScreensClampWidthAndHeightWithoutExceedingVisibleArea() {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 700)
        let visible = CGRect(x: 0, y: 0, width: 800, height: 650)
        let result = WebWindowSizing.initialFrame(CGRect(x: 0, y: 0, width: 1360, height: 820), screen: screen, visible: visible, minimumHeight: 680, fraction: 0.8)
        XCTAssertEqual(result, visible)
    }
}
