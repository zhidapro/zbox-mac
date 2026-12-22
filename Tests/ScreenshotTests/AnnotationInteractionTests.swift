import AppKit
import ToolboxUI
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class AnnotationInteractionTests: XCTestCase {
    private func editor(stylesURL: URL? = nil) throws -> CaptureEditor {
        _ = NSApplication.shared
        let context = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        let editor = CaptureEditor(display: CapturedDisplay(screen: try XCTUnwrap(NSScreen.main), image: context.makeImage()!, windows: []), stylesURL: stylesURL)
        editor.frame.size = CGSize(width: 800, height: 600); editor.selection = editor.bounds
        return editor
    }
    private func controls(_ view: NSView) -> [NSControl] {
        ((view as? NSControl).map { [$0] } ?? []) + view.subviews.flatMap(controls)
    }
    private func event(_ type: NSEvent.EventType, _ point: CGPoint, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    private func click(_ editor: CaptureEditor, _ point: CGPoint) {
        editor.mouseDown(with: event(.leftMouseDown, point)); editor.mouseUp(with: event(.leftMouseUp, point))
    }
    private func draw(_ editor: CaptureEditor, from start: CGPoint, to end: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        editor.mouseDown(with: event(.leftMouseDown, start, modifiers: modifiers))
        editor.mouseDragged(with: event(.leftMouseDragged, end, modifiers: modifiers))
        editor.mouseUp(with: event(.leftMouseUp, end, modifiers: modifiers))
    }
    private func setSize(_ editor: CaptureEditor, _ size: Double) throws {
        let slider = try XCTUnwrap(controls(editor).first { $0.identifier?.rawValue == "size" } as? NSSlider)
        slider.doubleValue = size; slider.sendAction(slider.action, to: slider.target)
    }
    private func pixels(_ editor: CaptureEditor) throws -> Data {
        let image = try XCTUnwrap(editor.rendered())
        return try XCTUnwrap(image.dataProvider?.data) as Data
    }
    func testToolbarStacksFitTheirControlsBeforeFirstLayoutAndToolChanges() throws {
        let editor = try editor()
        let bars = editor.subviews.compactMap { $0 as? NSStackView }
        let properties = try XCTUnwrap(bars.first { $0 is ToolProperties })
        for bar in bars {
            XCTAssertGreaterThanOrEqual(bar.frame.width, bar.fittingSize.width, String(describing: bar))
            XCTAssertGreaterThanOrEqual(bar.frame.height, bar.fittingSize.height, String(describing: bar))
        }
        for tool in ["rectangle", "highlight", "pencil", "text"] {
            editor.chooseTool(tool)
            XCTAssertGreaterThanOrEqual(properties.frame.width, properties.fittingSize.width, tool)
            editor.layoutSubtreeIfNeeded()
        }
    }
    func testToolbarKeepsOrderAndIconActionsHaveTooltips() throws {
        let editor = try editor()
        let toolbar = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSStackView }.first {
            $0.arrangedSubviews.contains { ($0 as? NSButton)?.title == "矩形标注" }
        })
        let actions = toolbar.arrangedSubviews.compactMap { $0 as? ActionButton }
        XCTAssertEqual(actions.map(\.title), ["矩形标注", "椭圆标注", "直线标注", "箭头标注", "铅笔标注", "马赛克标注", "文字标注", "步骤标注", "高亮标注", "撤销", "重做", "OCR 文字识别", "截图翻译", "长截图", "贴图", "特效", "保存", "复制"])
        for button in actions {
            XCTAssertFalse((button.toolTip ?? "").isEmpty, button.title)
            XCTAssertTrue(button.iconOnly, button.title)
        }
        editor.layoutSubtreeIfNeeded()
        for button in actions { XCTAssertTrue(editor.bounds.contains(button.convert(button.bounds, to: editor)), button.title) }
        for tool in ["rectangle", "ellipse", "pencil", "mosaic", "text", "step", "highlight"] {
            editor.chooseTool(tool)
            for button in controls(editor).compactMap({ $0 as? NSButton }) {
                XCTAssertFalse((button.toolTip ?? "").isEmpty, button.title)
            }
        }
    }
    func testSelectedAnnotationMovesAndDeleteDoesNotMoveSelection() throws {
        let editor = try editor(); editor.chooseTool("rectangle")
        draw(editor, from: CGPoint(x: 50, y: 180), to: CGPoint(x: 200, y: 280))
        let selection = editor.selection
        draw(editor, from: CGPoint(x: 50, y: 210), to: CGPoint(x: 90, y: 240))
        XCTAssertEqual(editor.annotations.count, 1)
        XCTAssertEqual(editor.annotations[0].start, CGPoint(x: 90, y: 210))
        XCTAssertEqual(editor.selection, selection)
        editor.layoutSubtreeIfNeeded()
        let deleteButton = try XCTUnwrap(controls(editor).compactMap { $0 as? NSButton }.first { $0.title == "删除标记" })
        XCTAssertFalse(deleteButton.isHidden)
        XCTAssertGreaterThanOrEqual(deleteButton.frame.minY, editor.annotations[0].selectionBounds.maxY)
        let delete = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)!
        editor.keyDown(with: delete); XCTAssertTrue(editor.annotations.isEmpty)
        draw(editor, from: CGPoint(x: 50, y: 180), to: CGPoint(x: 200, y: 280))
        deleteButton.performClick(nil); XCTAssertTrue(editor.annotations.isEmpty)
        XCTAssertEqual(editor.selection, selection)
    }
    func testShapeHandlesResizeWithoutMovingSelection() throws {
        for tool in ["rectangle", "ellipse"] {
            let editor = try editor(); editor.chooseTool(tool)
            XCTAssertEqual(editor.currentStyle.size, 2)
            XCTAssertEqual(editor.currentStyle.color, NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            draw(editor, from: CGPoint(x: 50, y: 180), to: CGPoint(x: 200, y: 280))
            let selection = editor.selection
            draw(editor, from: CGPoint(x: 200, y: 280), to: CGPoint(x: 290, y: 350))
            XCTAssertEqual(editor.annotations[0].rect, CGRect(x: 50, y: 180, width: 240, height: 170))
            draw(editor, from: CGPoint(x: 50, y: 265), to: CGPoint(x: 70, y: 290), modifiers: .shift)
            XCTAssertEqual(editor.annotations[0].rect, CGRect(x: 70, y: 180, width: 220, height: 170))
            XCTAssertEqual(editor.selection, selection)
        }
    }
    func testShiftResizesAllShapeCornersFromTheOppositeCorner() throws {
        for tool in ["rectangle", "ellipse"] {
            let editor = try editor(); editor.chooseTool(tool)
            let original = CGRect(x: 220, y: 200, width: 120, height: 60)
            let selection = editor.selection
            for x in [original.minX, original.maxX] {
                for y in [original.minY, original.maxY] {
                    editor.append(Annotation(tool: tool, start: original.origin,
                                             end: CGPoint(x: original.maxX, y: original.maxY)))
                    let fixedX = x == original.minX ? original.maxX : original.minX
                    let fixedY = y == original.minY ? original.maxY : original.minY
                    let dx = x - fixedX, dy = y - fixedY
                    draw(editor, from: CGPoint(x: x, y: y),
                         to: CGPoint(x: fixedX + 1.25 * dx, y: fixedY + 0.5 * dy), modifiers: .shift)
                    let expected = CGRect(x: min(fixedX, fixedX + 1.1 * dx), y: min(fixedY, fixedY + 1.1 * dy),
                                          width: 132, height: 66)
                    XCTAssertEqual(editor.annotations.last?.rect, expected)
                    XCTAssertEqual(editor.selection, selection)
                    editor.deleteSelectedAnnotation()
                }
            }
        }
    }
    func testShiftResizeKeepsRatioAtSelectionBoundaryAndCanSwitchDuringDrag() throws {
        let editor = try editor()
        editor.selection = CGRect(x: 20, y: 30, width: 300, height: 200)
        editor.append(Annotation(tool: "rectangle", start: CGPoint(x: 40, y: 130), end: CGPoint(x: 160, y: 190)))
        let end = CGPoint(x: 400, y: 310)
        editor.mouseDown(with: event(.leftMouseDown, CGPoint(x: 160, y: 190)))
        editor.mouseDragged(with: event(.leftMouseDragged, end))
        XCTAssertEqual(editor.annotations[0].rect, CGRect(x: 40, y: 130, width: 280, height: 100))
        editor.flagsChanged(with: NSEvent.keyEvent(with: .flagsChanged, location: end, modifierFlags: .shift,
                                                   timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                                   charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56)!)
        XCTAssertEqual(editor.annotations[0].rect, CGRect(x: 40, y: 130, width: 200, height: 100))
        editor.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 20, y: 120), modifiers: .shift))
        XCTAssertEqual(editor.annotations[0].rect, CGRect(x: 40, y: 130, width: 2, height: 1))
        editor.mouseUp(with: event(.leftMouseUp, CGPoint(x: 20, y: 120), modifiers: .shift))
    }
    func testShiftResizeCanGrabCornerWhenEdgeHandleIsNearby() throws {
        let editor = try editor()
        editor.append(Annotation(tool: "rectangle", start: CGPoint(x: 40, y: 130), end: CGPoint(x: 160, y: 138)))
        draw(editor, from: CGPoint(x: 160, y: 138), to: CGPoint(x: 280, y: 146), modifiers: .shift)
        XCTAssertEqual(editor.annotations[0].rect, CGRect(x: 40, y: 130, width: 240, height: 16))
    }
    func testStepEditsInlineWithMatchingCircleHeightAndNoToolbarField() throws {
        let editor = try editor(); editor.chooseTool("step")
        XCTAssertEqual(editor.currentStyle.size, 14)
        click(editor, CGPoint(x: 80, y: 250))
        let input = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSTextView }.first)
        XCTAssertFalse(input.drawsBackground)
        input.string = "下一步 Next"; editor.textDidChange(Notification(name: NSText.didChangeNotification, object: input))
        let mark = editor.annotations[0]
        XCTAssertEqual(mark.text, input.string)
        XCTAssertEqual(mark.stepCircle.height, mark.stepTextRect.height)
        XCTAssertEqual(input.frame.minX, mark.stepCircle.maxX + 8)
        XCTAssertEqual(input.frame.height, mark.stepCircle.height)
        XCTAssertEqual(input.font?.pointSize, 14)
        XCTAssertFalse(controls(editor).contains { ($0 as? NSTextField)?.placeholderString == "步骤说明（可选）" })
        editor.commitText(); XCTAssertEqual(editor.annotations.count, 1)
        XCTAssertNil(input.superview); XCTAssertEqual(editor.annotations[0].text, "下一步 Next")
    }
    func testCapturePinCommandWClosesAndSaveNameUsesTimestamp() throws {
        let editor = try editor()
        let pin = CapturePinWindow(image: editor.display.image, rect: CGRect(x: 100, y: 100, width: 240, height: 160), english: false)
        pin.makeKeyAndOrderFront(nil)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                                 windowNumber: pin.windowNumber, context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
        XCTAssertTrue(pin.performKeyEquivalent(with: event)); XCTAssertFalse(pin.isVisible)
        XCTAssertNotNil(ScreenshotApp.defaultFilename().range(of: "^ZBox-[0-9]{14}\\.png$", options: .regularExpression))
    }
    func testToolStylesSurviveNewCaptureAndRemainIndependent() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("styles.json")
        let first = try editor(stylesURL: file); first.chooseTool("rectangle"); try setSize(first, 17)
        first.chooseTool("ellipse"); try setSize(first, 7)
        let reopened = try editor(stylesURL: file); reopened.chooseTool("rectangle"); XCTAssertEqual(reopened.currentStyle.size, 17)
        reopened.chooseTool("ellipse"); XCTAssertEqual(reopened.currentStyle.size, 7)
        reopened.chooseTool("arrow"); XCTAssertEqual(reopened.currentStyle.size, 3)
    }
    func testStepTextIsCenteredSelectableAndMovesWithCircle() {
        var mark = Annotation(tool: "step", start: CGPoint(x: 60, y: 80), end: CGPoint(x: 60, y: 80), text: "下一步 Next", style: .defaults(for: "step"), number: 1)
        XCTAssertEqual(mark.stepTextRect.midY, mark.start.y)
        XCTAssertTrue(mark.contains(CGPoint(x: mark.stepTextRect.midX, y: mark.stepTextRect.midY)))
        mark.move(dx: 25, dy: 40)
        XCTAssertEqual(mark.stepTextRect.midY, 120)
        XCTAssertEqual(mark.start.x, 85)
    }
    func testNewMarkStylesUpdateImmediatelyAndCanBeSelectedAgain() throws {
        let editor = try editor(); editor.chooseTool("rectangle")
        draw(editor, from: CGPoint(x: 50, y: 180), to: CGPoint(x: 200, y: 280))
        let before = try pixels(editor)
        try setSize(editor, 12)
        XCTAssertEqual(editor.annotations[0].style.size, 12)
        XCTAssertNotEqual(try pixels(editor), before)
        editor.chooseTool("ellipse")
        draw(editor, from: CGPoint(x: 300, y: 200), to: CGPoint(x: 440, y: 300))
        click(editor, CGPoint(x: 50, y: 230))
        XCTAssertEqual(editor.annotations.count, 2)
        XCTAssertEqual(editor.tool, "rectangle")
        XCTAssertEqual(editor.currentStyle.size, 12)
        let properties = try XCTUnwrap(editor.subviews.compactMap { $0 as? ToolProperties }.first)
        XCTAssertFalse(properties.isHidden)
        try setSize(editor, 18)
        XCTAssertEqual(editor.annotations[0].style.size, 18)
        XCTAssertEqual(editor.annotations[1].style.size, 2)
        editor.undoAnnotation(); editor.redoAnnotation()
        XCTAssertEqual(editor.annotations[0].style.size, 18)
    }
    func testClickSelectsTopmostMarkButDragStillDrawsOverIt() throws {
        let editor = try editor()
        var style = AnnotationStyle.defaults(for: "rectangle"); style.filled = true
        editor.append(Annotation(tool: "rectangle", start: CGPoint(x: 50, y: 180), end: CGPoint(x: 250, y: 380), style: style))
        editor.chooseTool("ellipse")
        draw(editor, from: CGPoint(x: 100, y: 220), to: CGPoint(x: 220, y: 340))
        XCTAssertEqual(editor.annotations.map(\.tool), ["rectangle", "ellipse"])
        editor.chooseTool("select")
        click(editor, CGPoint(x: 160, y: 340))
        XCTAssertEqual(editor.tool, "ellipse")
        XCTAssertEqual(editor.annotations.count, 2)
        click(editor, CGPoint(x: 70, y: 200))
        XCTAssertEqual(editor.tool, "rectangle")
    }
    func testResizingExistingTextReflowsWithoutClippingAndRetainsText() throws {
        let editor = try editor()
        editor.append(Annotation(tool: "text", start: CGPoint(x: 60, y: 200), end: CGPoint(x: 460, y: 232),
                                 text: "中文 Text\nSecond line", style: .defaults(for: "text")))
        editor.chooseTool("select"); click(editor, CGPoint(x: 80, y: 220))
        XCTAssertEqual(editor.tool, "text")
        try setSize(editor, 48)
        XCTAssertEqual(editor.annotations[0].style.size, 48)
        XCTAssertEqual(editor.annotations[0].text, "中文 Text\nSecond line")
        XCTAssertGreaterThan(editor.annotations[0].rect.height, 90)
        XCTAssertEqual(editor.annotations[0].rect.maxY, 232)
    }
    func testEscapeClosesLongCaptureWhenItsPanelHasFocus() throws {
        let editor = try editor()
        var cancelled = 0
        editor.onCancel = { [weak editor] in cancelled += 1; editor?.stopLongCapture() }
        editor.startLongCapture(); defer { editor.stopLongCapture() }
        let panel = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.contentView.map { self.controls($0).contains { ($0 as? NSButton)?.title == "自动滚轮" } } == true })
        panel.makeKey()
        panel.makeFirstResponder(controls(panel.contentView!).first { ($0 as? NSButton)?.title == "保存截图" })
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        NSApp.sendEvent(escape)
        XCTAssertEqual(cancelled, 1)
        XCTAssertNil(editor.longCapture)
    }
    func testEveryMarkTypeCanBeSelectedAndRestyledWithoutChangingOtherMarks() throws {
        for tool in ["rectangle", "ellipse", "line", "arrow", "pencil", "mosaic", "text", "step", "highlight"] {
            let editor = try editor()
            let start = CGPoint(x: 100, y: 200), end = CGPoint(x: 200, y: 300)
            let annotation = Annotation(tool: tool, start: start, end: end, text: "Text", style: .defaults(for: tool), points: [start, end], number: 1)
            editor.append(annotation); editor.chooseTool("select")
            let point: CGPoint
            switch tool {
            case "ellipse": point = CGPoint(x: 150, y: 300)
            case "text": point = CGPoint(x: 110, y: 290)
            case "step": point = start
            case "rectangle": point = CGPoint(x: 100, y: 250)
            default: point = CGPoint(x: 150, y: 250)
            }
            click(editor, point)
            XCTAssertEqual(editor.tool, tool)
            XCTAssertEqual(editor.selectedAnnotation, 0)
            let before = try pixels(editor)
            let slider = try XCTUnwrap(controls(editor).first { $0.identifier?.rawValue == "opacity" } as? NSSlider)
            slider.doubleValue = 25; slider.sendAction(slider.action, to: slider.target)
            XCTAssertEqual(editor.annotations[0].style.opacity, 0.25, tool)
            // A blur on a uniform white source has no visible effect, even when its opacity changes.
            if tool != "mosaic" { XCTAssertNotEqual(try pixels(editor), before, tool) }
            editor.undoAnnotation(); XCTAssertTrue(editor.annotations.isEmpty)
            editor.redoAnnotation(); XCTAssertEqual(editor.annotations.first?.style.opacity, 0.25, tool)
        }
    }
    func testStyleChangeDuringDrawingUpdatesThePendingStroke() throws {
        let editor = try editor(); editor.chooseTool("rectangle")
        editor.mouseDown(with: event(.leftMouseDown, CGPoint(x: 100, y: 200)))
        editor.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 200, y: 300)))
        try setSize(editor, 16)
        editor.mouseUp(with: event(.leftMouseUp, CGPoint(x: 200, y: 300)))
        XCTAssertEqual(editor.annotations.first?.style.size, 16)
    }
    func testTooltipAppearsAboveCaptureAndIsRemovedOnClose() throws {
        _ = NSApplication.shared
        let window = CapturePanel(contentRect: CGRect(x: 300, y: 300, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.level = .screenSaver; window.acceptsMouseMovedEvents = true
        let button = ActionButton("保存", symbol: "download") {}; button.toolTip = "保存截图"
        button.frame = CGRect(x: 20, y: 20, width: 60, height: 32); window.contentView?.addSubview(button)
        window.makeKeyAndOrderFront(nil)
        let tooltips = CaptureTooltips(); tooltips.start()
        defer { tooltips.stop(); window.close() }
        let move = NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: 40, y: 36), modifierFlags: [], timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        NSApp.sendEvent(move)
        RunLoop.current.run(until: Date().addingTimeInterval(0.7))
        let tooltip = try XCTUnwrap(NSApp.windows.first { $0.identifier?.rawValue == "capture-tooltip" && $0.isVisible })
        XCTAssertGreaterThan(tooltip.level.rawValue, window.level.rawValue)
        XCTAssertTrue(controls(tooltip.contentView!).contains { ($0 as? NSTextField)?.stringValue == "保存截图" })
        XCTAssertTrue(tooltip.ignoresMouseEvents)
        tooltips.stop(); XCTAssertFalse(tooltip.isVisible)
    }
}
