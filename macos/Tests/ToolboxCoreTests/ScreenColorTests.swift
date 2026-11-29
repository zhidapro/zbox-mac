import XCTest
@testable import ToolboxCore

final class ScreenColorTests: XCTestCase {
    func testColorFormatsAndPreferences() {
        let color = ScreenColor(red: 59, green: 123, blue: 248)
        XCTAssertEqual(color.text(ColorPickerSettings()), "#3B7BF8")
        XCTAssertEqual(color.text(ColorPickerSettings(["format": "invalid", "uppercase": "false", "prefix": "false"])), "3b7bf8")
        XCTAssertEqual(color.text(ColorPickerSettings(["format": "rgb"])), "rgb(59, 123, 248)")
        XCTAssertEqual(color.text(ColorPickerSettings(["format": "hsl"])), "hsl(220, 93%, 60%)")
        XCTAssertEqual(ScreenColor(red: 255, green: 0, blue: 0).hsl, "hsl(0, 100%, 50%)")
        XCTAssertEqual(ScreenColor(red: 0, green: 255, blue: 0).hsl, "hsl(120, 100%, 50%)")
        XCTAssertEqual(ScreenColor(red: 0, green: 0, blue: 255).hsl, "hsl(240, 100%, 50%)")
        XCTAssertEqual(ScreenColor(red: 255, green: 0, blue: 128).hsl, "hsl(330, 100%, 50%)")
        XCTAssertEqual(ScreenColor(red: 0, green: 0, blue: 0).hsl, "hsl(0, 0%, 0%)")
        XCTAssertEqual(ScreenColor(red: 255, green: 255, blue: 255).hsl, "hsl(0, 0%, 100%)")
        XCTAssertEqual(ScreenColor(red: 128, green: 128, blue: 128).hsl, "hsl(0, 0%, 50%)")
    }
    func testPixelCoordinatesOnRetinaEdgesAndOffsetDisplays() {
        let points = CGSize(width: 100, height: 50), pixels = CGSize(width: 200, height: 100)
        XCTAssertEqual(ScreenColor.pixel(at: CGPoint(x: 0, y: 50), points: points, pixels: pixels), .zero)
        XCTAssertEqual(ScreenColor.pixel(at: CGPoint(x: 100, y: 0), points: points, pixels: pixels), CGPoint(x: 199, y: 99))
        XCTAssertEqual(ScreenColor.pixel(at: CGPoint(x: 10.75, y: 20.25), points: points, pixels: pixels), CGPoint(x: 21, y: 59))
        XCTAssertEqual(ScreenColor.pixel(at: CGPoint(x: -1, y: 51), points: points, pixels: pixels), .zero)
        let secondary = CGRect(x: -100, y: 80, width: 100, height: 50)
        let local = CGPoint(x: -89.25 - secondary.minX, y: 100.25 - secondary.minY)
        XCTAssertEqual(ScreenColor.pixel(at: local, points: secondary.size, pixels: pixels), CGPoint(x: 21, y: 59))
    }
}
