import AppKit
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class AutomaticCaptureTests: XCTestCase {
    private func editor() throws -> CaptureEditor {
        _ = NSApplication.shared
        let context = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let editor = CaptureEditor(display: CapturedDisplay(screen: try XCTUnwrap(NSScreen.main), image: context.makeImage()!, windows: []))
        editor.frame.size = CGSize(width: 800, height: 600)
        return editor
    }
    private func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                          windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    private func buttons(_ view: NSView) -> [NSButton] {
        ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
    }
    private func drag(_ editor: CaptureEditor, from start: CGPoint, to end: CGPoint) {
        editor.mouseDown(with: event(.leftMouseDown, start.x, start.y))
        editor.mouseDragged(with: event(.leftMouseDragged, end.x, end.y))
        editor.mouseUp(with: event(.leftMouseUp, end.x, end.y))
    }
    func testEverySelectionEdgeAndCornerResizesWithoutClearingMarks() throws {
        let original = CGRect(x: 100, y: 150, width: 400, height: 300)
        let cases: [(CGPoint, CGPoint, CGRect)] = [
            (.init(x: 100, y: 300), .init(x: 80, y: 320), .init(x: 80, y: 150, width: 420, height: 300)),
            (.init(x: 500, y: 300), .init(x: 520, y: 320), .init(x: 100, y: 150, width: 420, height: 300)),
            (.init(x: 300, y: 150), .init(x: 320, y: 130), .init(x: 100, y: 130, width: 400, height: 320)),
            (.init(x: 300, y: 450), .init(x: 320, y: 470), .init(x: 100, y: 150, width: 400, height: 320)),
            (.init(x: 100, y: 150), .init(x: 80, y: 130), .init(x: 80, y: 130, width: 420, height: 320)),
            (.init(x: 500, y: 150), .init(x: 520, y: 130), .init(x: 100, y: 130, width: 420, height: 320)),
            (.init(x: 100, y: 450), .init(x: 80, y: 470), .init(x: 80, y: 150, width: 420, height: 320)),
            (.init(x: 500, y: 450), .init(x: 520, y: 470), .init(x: 100, y: 150, width: 420, height: 320)),
            // The border is draggable between its visible handles too.
            (.init(x: 100, y: 220), .init(x: 80, y: 250), .init(x: 80, y: 150, width: 420, height: 300))
        ]
        for tool in ["select", "rectangle"] {
            for (start, end, expected) in cases {
                let editor = try editor(); editor.selection = original
                editor.append(Annotation(tool: "rectangle", start: .init(x: 200, y: 250), end: .init(x: 250, y: 300), style: .defaults(for: "rectangle")))
                editor.chooseTool(tool)
                let marks = editor.annotations
                drag(editor, from: start, to: end)
                XCTAssertEqual(editor.selection, expected, "\(tool): \(start)")
                XCTAssertEqual(editor.annotations.count, 1)
                XCTAssertEqual(editor.annotations.first?.rect, marks.first?.rect)
                XCTAssertEqual(editor.rendered()?.width, Int(expected.width))
                XCTAssertEqual(editor.rendered()?.height, Int(expected.height))
                drag(editor, from: end, to: start)
                XCTAssertEqual(editor.selection, original, "Shrink \(tool): \(end)")
            }
        }
    }
    func testSelectionResizeClampsCrossesOppositeEdgeAndEndsOnMouseUp() throws {
        let editor = try editor(); editor.selection = CGRect(x: 100, y: 150, width: 400, height: 300)
        drag(editor, from: .init(x: 100, y: 450), to: .init(x: -50, y: 700))
        XCTAssertEqual(editor.selection, CGRect(x: 0, y: 150, width: 500, height: 450))
        drag(editor, from: .init(x: 0, y: 350), to: .init(x: 550, y: 350))
        XCTAssertEqual(editor.selection, CGRect(x: 500, y: 150, width: 50, height: 450))
        drag(editor, from: .init(x: 525, y: 350), to: .init(x: 425, y: 250))
        XCTAssertEqual(editor.selection, CGRect(x: 400, y: 50, width: 50, height: 450))
        drag(editor, from: .init(x: 100, y: 200), to: .init(x: 200, y: 300))
        XCTAssertEqual(editor.selection, CGRect(x: 100, y: 200, width: 100, height: 100))
    }
    func testResizeNearBorderDoesNotJumpOrCollapseSelection() throws {
        let editor = try editor(); editor.selection = CGRect(x: 100, y: 150, width: 400, height: 300)
        editor.mouseDown(with: event(.leftMouseDown, 105, 300))
        editor.mouseDragged(with: event(.leftMouseDragged, 115, 300))
        XCTAssertEqual(editor.selection, CGRect(x: 110, y: 150, width: 390, height: 300))
        editor.mouseDragged(with: event(.leftMouseDragged, 505, 300))
        XCTAssertGreaterThanOrEqual(editor.selection.width, 2)
        XCTAssertNotNil(editor.rendered())
        editor.mouseDragged(with: event(.leftMouseDragged, 525, 300))
        editor.mouseUp(with: event(.leftMouseUp, 525, 300))
        XCTAssertEqual(editor.selection, CGRect(x: 500, y: 150, width: 20, height: 300))
    }
    func testCapturePinStillOutputsOnceOnInitialDragRelease() throws {
        let editor = try editor(); editor.pinOnSelection = true
        var outputs: [(Int, Int, String)] = []
        editor.onOutput = { image, action in outputs.append((image.width, image.height, action)) }
        editor.mouseDown(with: event(.leftMouseDown, 100, 150))
        editor.mouseDragged(with: event(.leftMouseDragged, 500, 450))
        XCTAssertTrue(outputs.isEmpty)
        editor.mouseUp(with: event(.leftMouseUp, 500, 450))
        XCTAssertEqual(outputs.count, 1)
        XCTAssertEqual(outputs.first?.0, 400)
        XCTAssertEqual(outputs.first?.1, 300)
        XCTAssertEqual(outputs.first?.2, "pin")
    }
    func testModeControlsAreRemovedAndHoverDoesNotCommit() throws {
        let editor = try editor()
        editor.mouseMoved(with: event(.mouseMoved, 300, 300)); editor.layoutSubtreeIfNeeded()
        XCTAssertTrue(editor.selection.isEmpty)
        XCTAssertNil(editor.rendered())
        XCTAssertFalse(buttons(editor).contains { ["区域", "窗口", "整屏", "取消截图"].contains($0.title) })
        XCTAssertTrue(try XCTUnwrap(buttons(editor).first { $0.title == "复制" }).isHiddenOrHasHiddenAncestor)
    }
    func testClickOnDesktopSelectsDisplayEvenWithSmallPointerJitter() throws {
        let editor = try editor()
        editor.mouseDown(with: event(.leftMouseDown, 300, 300))
        editor.mouseDragged(with: event(.leftMouseDragged, 301, 301))
        editor.mouseUp(with: event(.leftMouseUp, 301, 301))
        XCTAssertEqual(editor.selection, editor.bounds)
        XCTAssertEqual(editor.rendered()?.width, 800)
    }
    func testDragOverridesAutomaticPreviewAndSelectionThenStaysFixed() throws {
        let editor = try editor()
        editor.mouseMoved(with: event(.mouseMoved, 300, 300))
        editor.mouseDown(with: event(.leftMouseDown, 300, 300))
        editor.mouseDragged(with: event(.leftMouseDragged, 100, 150)); editor.layoutSubtreeIfNeeded()
        XCTAssertTrue(try XCTUnwrap(buttons(editor).first { $0.title == "复制" }).isHiddenOrHasHiddenAncestor)
        editor.mouseUp(with: event(.leftMouseUp, 100, 150)); editor.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.selection, CGRect(x: 100, y: 150, width: 200, height: 150))
        editor.mouseMoved(with: event(.mouseMoved, 700, 500))
        XCTAssertEqual(editor.selection, CGRect(x: 100, y: 150, width: 200, height: 150))
        XCTAssertFalse(try XCTUnwrap(buttons(editor).first { $0.title == "复制" }).isHiddenOrHasHiddenAncestor)
    }
    func testRightClickResetsSelectionAndMarksAndAllowsAnotherSelection() throws {
        let editor = try editor(); editor.selection = editor.bounds
        editor.append(Annotation(tool: "rectangle", start: CGPoint(x: 100, y: 100), end: CGPoint(x: 200, y: 200), style: .defaults(for: "rectangle")))
        editor.rightMouseDown(with: event(.rightMouseDown, 300, 300))
        XCTAssertTrue(editor.selection.isEmpty); XCTAssertTrue(editor.annotations.isEmpty)
        XCTAssertNil(editor.selectedAnnotation); XCTAssertEqual(editor.tool, "select")
        editor.mouseDown(with: event(.leftMouseDown, 200, 200))
        editor.mouseUp(with: event(.leftMouseUp, 200, 200))
        XCTAssertEqual(editor.selection, editor.bounds)
    }
    func testEnterConfirmsPreviewAndEscapeStillCancels() throws {
        let editor = try editor()
        editor.mouseMoved(with: event(.mouseMoved, 300, 300))
        var outputWidth = 0, cancelled = false
        editor.onOutput = { image, _ in outputWidth = image.width }
        editor.onCancel = { cancelled = true }
        editor.finish("copy"); XCTAssertEqual(outputWidth, 800)
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                     context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        editor.keyDown(with: escape); XCTAssertTrue(cancelled)
    }
}
