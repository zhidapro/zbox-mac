import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class CaptureScrollTests: XCTestCase {
    @MainActor func testAutomaticWheelTargetsSelectionEvenWhilePointerIsOnButton() throws {
        let target = CGPoint(x: -500, y: 400)
        let event = try XCTUnwrap(CaptureScroll.scrollEvent(at: target, distance: 120))
        XCTAssertEqual(event.location, target, "Wheel must carry its own target; posting mouseMoved is asynchronous")
        XCTAssertLessThan(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), 0)
    }
    @MainActor func testRegionRejectsOffscreenAndUnboundedRequests() {
        let display = CGRect(x: -800, y: 0, width: 800, height: 600)
        let valid = ["x": "-100", "y": "40", "width": "80", "height": "170"]
        XCTAssertNotNil(ScreenRegion.decode(valid, displays: [display]))
        for delta in [["x": "nan"], ["height": "inf"], ["width": "-4"], ["y": "500"], ["extra": "1"]] {
            XCTAssertNil(ScreenRegion.decode(valid.merging(delta) { $1 }, displays: [display]))
        }
    }
}
