import AppKit
import ToolboxCore
import ToolboxUI
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class SelectionRefinementTests: XCTestCase {
    private func editor(scale: CGFloat = 2) throws -> CaptureEditor {
        _ = NSApplication.shared
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(800 * scale), height: Int(600 * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        let editor = CaptureEditor(display: CapturedDisplay(screen: try XCTUnwrap(NSScreen.main), image: try XCTUnwrap(context.makeImage()), windows: []), stylesURL: nil)
        editor.frame.size = CGSize(width: 800, height: 600)
        editor.selection = CGRect(x: 100, y: 150, width: 400, height: 300)
        return editor
    }
    private func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                          windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    private func numbers(_ editor: CaptureEditor, _ key: String) throws -> [Double] {
        let value = try XCTUnwrap(editor.testingState()[key])
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(value.utf8)) as? [Double])
    }
    func testHoverUsesDirectionalNativeCursorsAndLeavesNoLens() throws {
        let editor = try editor()
        for (x, y, cursor): (CGFloat, CGFloat, String) in [(100, 300, "left"), (500, 300, "right"), (300, 150, "bottom"), (300, 450, "top"),
                                                         (100, 150, "bottomLeft"), (500, 150, "bottomRight"), (100, 450, "topLeft"), (500, 450, "topRight")] {
            editor.mouseMoved(with: event(.mouseMoved, x, y))
            XCTAssertEqual(editor.testingState()["selectionCursor"], cursor)
            XCTAssertEqual(editor.testingState()["magnifierVisible"], "false")
        }
        editor.mouseExited(with: NSEvent.enterExitEvent(with: .mouseExited, location: CGPoint(x: 900, y: 600), modifierFlags: [],
                                                       timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!)
        XCTAssertEqual(NSCursor.current, .arrow)
    }
    func testLensUsesActualCropEdgeDespiteHitOffsetAndClampsToDisplay() throws {
        for scale: CGFloat in [1, 1.5, 2] {
            let editor = try editor(scale: scale)
            editor.mouseDown(with: event(.leftMouseDown, 505, 300))
            editor.mouseDragged(with: event(.leftMouseDragged, 525, 320))
            XCTAssertEqual(editor.selection.maxX, 520)
            XCTAssertEqual(editor.testingState()["magnifierVisible"], "true")
            let pixel = try numbers(editor, "magnifierPixel")
            XCTAssertEqual(pixel[0], 520 * scale); XCTAssertEqual(pixel[1], 280 * scale)
            editor.mouseDragged(with: event(.leftMouseDragged, 900, 599))
            let frame = try numbers(editor, "magnifierFrame")
            XCTAssertTrue(editor.bounds.contains(CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3])))
            XCTAssertEqual(try numbers(editor, "magnifierPixel")[0], 800 * scale)
            editor.mouseUp(with: event(.leftMouseUp, 900, 599))
            XCTAssertEqual(editor.testingState()["magnifierVisible"], "false")
        }
    }
    func testCrossingChangesActiveCornerAndEscapeCancelsAdjustment() throws {
        let editor = try editor(), original = editor.selection
        editor.mouseDown(with: event(.leftMouseDown, 100, 450))
        editor.mouseDragged(with: event(.leftMouseDragged, 550, 100))
        XCTAssertEqual(editor.testingState()["selectionCursor"], "bottomRight")
        XCTAssertEqual(try numbers(editor, "magnifierPixel"), [1100, 1000])
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                     context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        var cancelled = false; editor.onCancel = { cancelled = true }
        editor.keyDown(with: escape)
        XCTAssertFalse(cancelled); XCTAssertEqual(editor.selection, original)
        XCTAssertEqual(editor.testingState()["magnifierVisible"], "false")
        editor.keyDown(with: escape); XCTAssertTrue(cancelled)
    }
    func testLensOnlyAppearsForRangeAdjustmentAndNeverEntersExport() throws {
        let editor = try editor()
        editor.mouseDown(with: event(.leftMouseDown, 300, 300)); editor.mouseDragged(with: event(.leftMouseDragged, 310, 310))
        XCTAssertEqual(editor.testingState()["magnifierVisible"], "false"); editor.mouseUp(with: event(.leftMouseUp, 310, 310))
        editor.rightMouseDown(with: event(.rightMouseDown, 50, 50))
        editor.mouseDown(with: event(.leftMouseDown, 100, 150)); editor.mouseDragged(with: event(.leftMouseDragged, 500, 450))
        XCTAssertEqual(editor.testingState()["magnifierVisible"], "true")
        let output = try XCTUnwrap(editor.rendered())
        let bytes = try XCTUnwrap(output.dataProvider?.data) as Data
        XCTAssertEqual(output.width, 800); XCTAssertEqual(output.height, 600)
        XCTAssertTrue(bytes.allSatisfy { $0 == 255 }, "Overlay controls and magnifier must not enter the crop")
        editor.mouseUp(with: event(.leftMouseUp, 500, 450))
        editor.chooseTool("rectangle")
        editor.mouseDown(with: event(.leftMouseDown, 200, 250)); editor.mouseDragged(with: event(.leftMouseDragged, 250, 300))
        XCTAssertEqual(editor.testingState()["magnifierVisible"], "false")
        editor.closeAuxiliaryPanels(); XCTAssertEqual(NSCursor.current, .arrow)
    }
    func testSmallSelectionMidpointResizesOnlyItsOwnEdge() throws {
        let editor = try editor()
        editor.selection = CGRect(x: 100, y: 150, width: 16, height: 16)
        editor.mouseDown(with: event(.leftMouseDown, 116, 158))
        editor.mouseDragged(with: event(.leftMouseDragged, 126, 168))
        XCTAssertEqual(editor.selection, CGRect(x: 100, y: 150, width: 26, height: 16))
        editor.mouseUp(with: event(.leftMouseUp, 126, 168))
    }
    private func snapshot(_ editor: CaptureEditor) throws -> CGImage {
        let size = editor.bounds.size, scale = editor.display.screen.backingScaleFactor
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        editor.draw(editor.bounds)
        return try XCTUnwrap(context.makeImage())
    }
    func testScrollingCaptureUsesTheNormalMaskWithAClearSelection() throws {
        let editor = try editor()
        let normal = try snapshot(editor)
        editor.longCapture = LongCapture(editor: editor)
        let overlay = try snapshot(editor)
        let bitmap = NSBitmapImageRep(cgImage: overlay)
        let scale = editor.display.screen.backingScaleFactor
        let inside = try XCTUnwrap(bitmap.colorAt(x: Int(200 * scale), y: Int(300 * scale)))
        XCTAssertEqual(inside.alphaComponent, 0)

        // Composite the live overlay over the same white desktop used for the normal preview.
        let context = try XCTUnwrap(CGContext(data: nil, width: overlay.width, height: overlay.height,
                                              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bounds = CGRect(x: 0, y: 0, width: overlay.width, height: overlay.height)
        context.setFillColor(NSColor.white.cgColor); context.fill(bounds); context.draw(overlay, in: bounds)
        let live = try XCTUnwrap(context.makeImage())
        let outside = CGPoint(x: 20, y: 20)
        XCTAssertEqual(CapturePixelColor.sample(normal, at: outside, in: editor.bounds.size),
                       CapturePixelColor.sample(live, at: outside, in: editor.bounds.size))
    }
    func testFrameResolvesCurrentSkinAndAppearanceOnEachDraw() throws {
        let editor = try editor(), savedSkin = Style.skin
        defer { Style.setSkin(savedSkin) }
        for skin in ["classic", "clear-sky", "warm-workbench", "rose-white", "lavender", "minimal"] {
            Style.setSkin(skin)
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                let appearance = try XCTUnwrap(NSAppearance(named: name))
                appearance.performAsCurrentDrawingAppearance {
                    do { try checkColor() } catch { XCTFail(String(describing: error)) }
                }
                func checkColor() throws {
                    let image = try snapshot(editor)
                    let color = try XCTUnwrap(CapturePixelColor.sample(image, at: CGPoint(x: 100.1, y: 200), in: editor.bounds.size))
                    let accent = try XCTUnwrap(Style.accent.usingColorSpace(.sRGB))
                    for (actual, channel) in [(color.red, accent.redComponent), (color.green, accent.greenComponent), (color.blue, accent.blueComponent)] {
                        XCTAssertEqual(CGFloat(actual), (channel * 0.8 + 0.2) * 255, accuracy: 2, skin)
                    }
                }
            }
        }
    }
    func testSelectionFrameAndDragGuidesInPreviewOnly() throws {
        let editor = try editor(), size = editor.bounds.size
        let pixel = 1 / editor.display.screen.backingScaleFactor
        func color(_ image: CGImage, _ x: CGFloat, _ y: CGFloat) throws -> ScreenColor {
            try XCTUnwrap(CapturePixelColor.sample(image, at: CGPoint(x: x, y: y), in: size))
        }
        let idle = try snapshot(editor)
        let white = try color(idle, 200, 200)
        let border = try color(idle, 100 + pixel / 2, 200)
        XCTAssertNotEqual(border, white)
        XCTAssertEqual(try color(idle, 100 + 1.5 * pixel, 200), white)
        for x: CGFloat in [100, 300, 500] {
            for y: CGFloat in [150, 300, 450] where x != 300 || y != 300 {
                XCTAssertEqual(try color(idle, x, y), white)
                XCTAssertEqual(try color(idle, x - 3 + pixel / 2, y), border)
            }
        }

        for isCorner in [false, true] {
            editor.selection = CGRect(x: 100, y: 150, width: 400, height: 300)
            let y: CGFloat = isCorner ? 450 : 300
            editor.mouseDown(with: event(.leftMouseDown, 500, y))
            let pressed = try snapshot(editor)
            XCTAssertEqual(try color(pressed, 500 - pixel / 2, 5), try color(idle, 500 - pixel / 2, 5))
            editor.mouseDragged(with: event(.leftMouseDragged, 520, y + 20))
            let drag = try snapshot(editor)
            for end: CGFloat in [5, 595] {
                XCTAssertNotEqual(try color(drag, 520 - pixel / 2, end), try color(idle, 520 - pixel / 2, end))
            }
            for end: CGFloat in [5, 795] {
                XCTAssertEqual(try color(drag, end, y + 20 - pixel / 2) != color(idle, end, y + 20 - pixel / 2), isCorner)
            }
            let output = try XCTUnwrap(editor.rendered())
            let bytes = try XCTUnwrap(output.dataProvider?.data) as Data
            XCTAssertTrue(bytes.allSatisfy { $0 == 255 })
            editor.mouseUp(with: event(.leftMouseUp, 520, y + 20))
            let released = try snapshot(editor)
            XCTAssertEqual(try color(released, 520 - pixel / 2, 5), try color(idle, 520 - pixel / 2, 5))
        }
    }
    func testFractionalCoordinatesUseTheExportBoundaryForOutlineAndLens() throws {
        let editor = try editor(scale: 1.5)
        editor.selection = CGRect(x: 100.2, y: 150.3, width: 400.2, height: 300.1)
        editor.mouseDown(with: event(.leftMouseDown, 505, 300)); editor.mouseDragged(with: event(.leftMouseDragged, 525.4, 320.2))
        let pixels = Geometry.pixelRect(editor.selection, points: editor.bounds.size, pixels: CGSize(width: 1200, height: 900))
        let outline = CaptureSelection.outline(editor.selection, points: editor.bounds.size, pixels: CGSize(width: 1200, height: 900))
        XCTAssertEqual(outline.maxX * 1.5, pixels.maxX, accuracy: 0.00001)
        XCTAssertEqual(try numbers(editor, "magnifierPixel")[0], pixels.maxX)
        XCTAssertEqual(try XCTUnwrap(editor.rendered()).width, Int(pixels.width))
    }
    func testAnnotationHandleHasPriorityOverCoincidentSelectionEdge() throws {
        let editor = try editor()
        editor.append(Annotation(tool: "rectangle", start: CGPoint(x: 100, y: 150), end: CGPoint(x: 180, y: 250)))
        editor.mouseMoved(with: event(.mouseMoved, 100, 150))
        XCTAssertEqual(editor.testingState()["selectionCursor"], "annotation")
        let selection = editor.selection
        editor.mouseDown(with: event(.leftMouseDown, 100, 150)); editor.mouseDragged(with: event(.leftMouseDragged, 120, 170))
        XCTAssertEqual(editor.selection, selection); XCTAssertEqual(editor.testingState()["magnifierVisible"], "false")
        editor.mouseUp(with: event(.leftMouseUp, 120, 170))
    }
}
