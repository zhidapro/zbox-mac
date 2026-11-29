import AppKit
import XCTest
@testable import ScreenshotPlugin

final class ScreenshotTests: XCTestCase {
    private func image(width: Int = 120, height: Int = 1100, repeating: Bool = false) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let row = repeating ? y % 40 : y
                let i = (y * width + x) * 4
                bytes[i] = UInt8((row * 37 + x * 13) % 251)
                bytes[i + 1] = UInt8((row * 17 + x * 7) % 239)
                bytes[i + 2] = UInt8((row * 11 + x * 3) % 233)
            }
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
    private func pixels(_ image: CGImage) -> Data {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: context.data!, count: image.width * image.height * 4)
    }
    @MainActor func testCaptureHintStaysBelowToolOptionsAndInsideScreen() throws {
        _ = NSApplication.shared
        let editor = CaptureEditor(display: CapturedDisplay(screen: try XCTUnwrap(NSScreen.main), image: image(), windows: []))
        editor.frame.size = CGSize(width: 1280, height: 720)
        let properties = try XCTUnwrap(editor.subviews.compactMap { $0 as? ToolProperties }.first)
        let toolbar = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSStackView }.first {
            $0.arrangedSubviews.contains { ($0 as? NSButton)?.title == "矩形标注" }
        })
        let hint = try XCTUnwrap(editor.subviews.first { $0.identifier?.rawValue == "capture-hint" })
        for y: CGFloat in [0, 60, 150, 300, 600] {
            editor.selection = CGRect(x: 100, y: y, width: 640, height: 100)
            for tool in ["select", "rectangle", "ellipse", "line", "arrow", "pencil", "mosaic", "text", "step", "highlight"] {
                editor.chooseTool(tool); editor.layout()
                XCTAssertTrue(editor.bounds.contains(hint.frame), "Hint off screen: \(tool), \(y)")
                XCTAssertTrue(editor.bounds.contains(toolbar.frame), "Toolbar off screen: \(tool), \(y)")
                XCTAssertLessThan(hint.frame.maxY, toolbar.frame.minY)
                if tool != "select" {
                    XCTAssertFalse(properties.isHidden)
                    XCTAssertTrue(editor.bounds.contains(properties.frame), "Options off screen: \(tool), \(y)")
                    XCTAssertLessThan(hint.frame.maxY, properties.frame.minY)
                    XCTAssertLessThan(properties.frame.maxY, toolbar.frame.minY)
                }
            }
        }
    }
    @MainActor func testColorPickerIsUsableAboveCaptureOverlay() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let editor = CaptureEditor(display: CapturedDisplay(screen: screen, image: image(), windows: []))
        let window = CapturePanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .screenSaver; window.contentView = editor
        window.orderFrontRegardless(); editor.selection = CGRect(x: 100, y: 180, width: 640, height: 360)
        editor.chooseTool("text"); editor.layoutSubtreeIfNeeded()
        let properties = try XCTUnwrap(editor.subviews.compactMap { $0 as? ToolProperties }.first)
        let color = try XCTUnwrap(properties.arrangedSubviews.compactMap { $0 as? NSColorWell }.first)
        defer { color.deactivate(); NSColorPanel.shared.orderOut(nil); window.orderOut(nil) }
        color.activate(true)
        XCTAssertTrue(NSColorPanel.shared.isVisible)
        XCTAssertGreaterThan(NSColorPanel.shared.level.rawValue, window.level.rawValue, "The color picker must remain clickable above the full-screen capture overlay")
        editor.chooseTool("pencil")
        XCTAssertFalse(NSColorPanel.shared.isVisible, "Changing tools must close the old picker")
        let pencilColor = try XCTUnwrap(properties.arrangedSubviews.compactMap { $0 as? NSColorWell }.first)
        pencilColor.activate(true)
        let effect = try XCTUnwrap(properties.arrangedSubviews.compactMap { $0 as? NSPopUpButton }.first)
        effect.selectItem(withTitle: "毛玻璃"); effect.sendAction(effect.action, to: effect.target)
        XCTAssertFalse(NSColorPanel.shared.isVisible, "Switching to an effect must close its unused color picker")
    }
    @MainActor func testSettingsOnlyEnableControlsThatAffectCurrentMode() throws {
        let properties = ToolProperties()
        func controls(_ view: NSView) -> [NSControl] { ((view as? NSControl).map { [$0] } ?? []) + view.subviews.flatMap(controls) }
        func control(_ key: String) throws -> NSControl { try XCTUnwrap(controls(properties).first { $0.identifier?.rawValue == key }) }
        var style = AnnotationStyle.defaults(for: "rectangle"); style.filled = true
        properties.configure(tool: "rectangle", style: style)
        XCTAssertFalse(try control("size").isEnabled, "Filled shapes have no line width")
        style = .defaults(for: "pencil")
        properties.configure(tool: "pencil", style: style)
        XCTAssertFalse(try control("strength").isEnabled, "A plain pencil has no blur strength")
        style.effect = "blur"
        properties.configure(tool: "pencil", style: style)
        XCTAssertFalse(try control("color").isEnabled, "Blur uses source image pixels, not a paint color")
        XCTAssertTrue(try control("strength").isEnabled)
        style = .defaults(for: "mosaic"); style.region = true
        properties.configure(tool: "mosaic", style: style)
        XCTAssertFalse(try control("size").isEnabled, "Rectangular masks have no brush diameter")
    }
    @MainActor func testInlineTextPreviewAppliesAllChangedAttributes() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let editor = CaptureEditor(display: CapturedDisplay(screen: screen, image: image(), windows: []))
        editor.selection = CGRect(x: 0, y: 0, width: 400, height: 300); editor.chooseTool("text")
        editor.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 40, y: 240), modifierFlags: [], timestamp: 0,
                                                 windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        let text = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSTextView }.first); text.string = "Preview"
        func all(_ view: NSView) -> [NSControl] { ((view as? NSControl).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        let controls = all(editor)
        let style = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "textStyle" } as? NSPopUpButton)
        style.selectItem(withTitle: "底色"); style.sendAction(style.action, to: style.target)
        let opacity = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "opacity" } as? NSSlider)
        opacity.doubleValue = 50; opacity.sendAction(opacity.action, to: opacity.target)
        XCTAssertFalse(text.drawsBackground)
        let effectColor = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "textEffectColor" } as? NSColorWell)
        XCTAssertFalse(effectColor.isHidden)
        effectColor.color = .red; effectColor.sendAction(effectColor.action, to: effectColor.target)
        XCTAssertEqual(text.textStorage?.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor, editor.currentStyle.textBackgroundColor)
        style.selectItem(withTitle: "描边"); style.sendAction(style.action, to: style.target)
        effectColor.color = .green; effectColor.sendAction(effectColor.action, to: effectColor.target)
        text.string += " continued"; editor.textDidChange(Notification(name: NSText.didChangeNotification, object: text))
        XCTAssertEqual(text.textStorage?.attribute(.strokeColor, at: 0, effectiveRange: nil) as? NSColor, editor.currentStyle.textStrokeColor)
        XCTAssertNil(text.textStorage?.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        style.selectItem(withTitle: "底色"); style.sendAction(style.action, to: style.target)
        XCTAssertEqual(effectColor.color, editor.currentStyle.textBackgroundColor)
        XCTAssertEqual(text.alphaValue, 0.5)
        editor.commitText(); XCTAssertEqual(editor.annotations.last?.style.textStyle, "底色")
        XCTAssertEqual(editor.annotations.last?.style.opacity, 0.5)
    }
    @MainActor func testEveryEnabledSettingChangesRenderedPixels() throws {
        _ = NSApplication.shared
        let source = image(width: 200, height: 150), renderer = AnnotationRenderer()
        func annotation(_ tool: String) -> Annotation {
            Annotation(tool: tool, start: CGPoint(x: 24, y: 35), end: CGPoint(x: 174, y: 115), text: "Color文字 23", style: .defaults(for: tool),
                       points: [CGPoint(x: 24, y: 35), CGPoint(x: 90, y: 100), CGPoint(x: 174, y: 65)], number: 2)
        }
        func render(_ value: Annotation) -> Data {
            let context = CGContext(data: nil, width: 200, height: 150, bitsPerComponent: 8, bytesPerRow: 800,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(source, in: CGRect(x: 0, y: 0, width: 200, height: 150))
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            renderer.draw([value], base: source, in: CGRect(x: 0, y: 0, width: 200, height: 150))
            NSGraphicsContext.restoreGraphicsState()
            return pixels(context.makeImage()!)
        }
        func check(_ name: String, _ base: Annotation, _ change: (inout AnnotationStyle) -> Void) {
            var modified = base; change(&modified.style)
            XCTAssertNotEqual(render(base), render(modified), "Setting has no rendered effect: " + name)
        }
        for tool in ["rectangle", "ellipse", "line", "arrow", "pencil", "mosaic", "text", "step"] {
            let base = annotation(tool)
            check(tool + ".size", base) { $0.size += 10 }
            check(tool + ".opacity", base) { $0.opacity = 0.35 }
            if tool != "mosaic" { check(tool + ".color", base) { $0.color = .green } }
            if ["rectangle", "ellipse", "step"].contains(tool) { check(tool + ".filled", base) { $0.filled.toggle() } }
        }
        check("rectangle.rounded", annotation("rectangle")) { $0.rounded = true }
        for tool in ["pencil", "mosaic"] {
            for effect in ["blur", "pixel"] {
                var base = annotation(tool); base.style.effect = effect
                check(tool + "." + effect + ".opacity", base) { $0.opacity = 0.35 }
                check(tool + "." + effect + ".strength", base) { $0.strength = 25 }
                if tool == "pencil" { check(tool + ".effect." + effect, annotation(tool)) { $0.effect = effect } }
            }
        }
        check("mosaic.effect.pixel", annotation("mosaic")) { $0.effect = "pixel" }
        check("mosaic.region", annotation("mosaic")) { $0.region = true }
        for tool in ["text", "step"] {
            for font in ["PingFang SC", "Helvetica Neue", "Menlo"] {
                check(tool + ".font." + font, annotation(tool)) { $0.fontName = font }
            }
        }
        for style in ["底色", "描边"] {
            var text = annotation("text"); text.style.textStyle = style
            check("text.style." + style, annotation("text")) { $0.textStyle = style }
            check("text.effectColor." + style, text) {
                if style == "底色" { $0.textBackgroundColor = .red } else { $0.textStrokeColor = .green }
            }
        }
    }
    func testShiftConstrainsAllDragDirectionsAndStaysInsideSelection() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 120), start = CGPoint(x: 90, y: 70)
        for end in [CGPoint(x: 120, y: 80), CGPoint(x: 40, y: 40), CGPoint(x: 110, y: 10), CGPoint(x: 0, y: 120)] {
            let point = Annotation.endpoint(from: start, to: end, square: true, in: bounds)
            XCTAssertEqual(abs(point.x - start.x), abs(point.y - start.y))
            XCTAssertTrue(point.x >= 0 && point.x <= 200 && point.y >= 0 && point.y <= 120)
        }
        XCTAssertEqual(Annotation.endpoint(from: start, to: CGPoint(x: 120, y: 80), square: false, in: bounds), CGPoint(x: 120, y: 80))
    }
    func testScrollStitchesExactPixelsAndIgnoresDuplicatesAndReverseScroll() throws {
        let source = image()
        func frame(_ y: Int) -> CGImage { source.cropping(to: CGRect(x: 0, y: y, width: 120, height: 320))! }
        let stitcher = try XCTUnwrap(ScrollStitcher(frame(0)))
        XCTAssertEqual(stitcher.append(frame(0)), .unchanged)
        XCTAssertEqual(stitcher.append(frame(87)), .added(87))
        XCTAssertEqual(stitcher.append(frame(0)), .reverse)
        XCTAssertEqual(stitcher.height, 407)
        XCTAssertEqual(stitcher.append(frame(200)), .added(113))
        let expected = source.cropping(to: CGRect(x: 0, y: 0, width: 120, height: 520))!
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(expected))
        XCTAssertEqual(stitcher.image(maxWidth: 60)?.height, 260)
    }
    func testUncertainOverlapAndResolutionChangesKeepExistingLongImage() throws {
        let source = image(repeating: true)
        let first = source.cropping(to: CGRect(x: 0, y: 0, width: 120, height: 320))!
        let stitcher = try XCTUnwrap(ScrollStitcher(first))
        XCTAssertEqual(stitcher.append(source.cropping(to: CGRect(x: 0, y: 13, width: 120, height: 320))!), .unmatched)
        XCTAssertEqual(stitcher.append(image(width: 121, height: 320)), .unmatched)
        XCTAssertEqual(stitcher.height, 320)
        XCTAssertEqual(pixels(try XCTUnwrap(stitcher.image())), pixels(first))
    }
    @MainActor func testStepsUndoRedoAndNewEditDiscardsRedo() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let editor = CaptureEditor(display: CapturedDisplay(screen: screen, image: image(), windows: []))
        editor.selection = CGRect(x: 0, y: 0, width: 400, height: 300)
        for _ in 0..<2 {
            editor.append(Annotation(tool: "step", start: CGPoint(x: 50, y: 50), end: .zero, style: .defaults(for: "step"), number: editor.nextStep))
        }
        XCTAssertEqual(editor.annotations.map(\.number), [1, 2])
        editor.undoAnnotation(); XCTAssertEqual(editor.nextStep, 2)
        let redo = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
                                   windowNumber: 0, context: nil, characters: "Z", charactersIgnoringModifiers: "Z", isARepeat: false, keyCode: 6)!
        editor.keyDown(with: redo); XCTAssertEqual(editor.nextStep, 3)
        editor.undoAnnotation()
        editor.append(Annotation(tool: "step", start: CGPoint(x: 100, y: 50), end: .zero, number: editor.nextStep))
        XCTAssertTrue(editor.redoStack.isEmpty)
        editor.redoAnnotation(); XCTAssertEqual(editor.annotations.map(\.number), [1, 2])
    }
    @MainActor func testMouseShiftAndTextEditingCommitUseRealEditorState() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let editor = CaptureEditor(display: CapturedDisplay(screen: screen, image: image(), windows: []))
        editor.selection = CGRect(x: 0, y: 0, width: 400, height: 300)
        func event(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        for tool in ["rectangle", "ellipse"] {
            editor.chooseTool(tool)
            editor.mouseDown(with: event(.leftMouseDown, CGPoint(x: 50, y: 100)))
            editor.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 150, y: 140), .shift))
            editor.mouseUp(with: event(.leftMouseUp, CGPoint(x: 150, y: 140), .shift))
            XCTAssertEqual(editor.annotations.last?.rect.width, 100)
            XCTAssertEqual(editor.annotations.last?.rect.height, 100)
        }
        editor.chooseTool("text")
        editor.mouseDown(with: event(.leftMouseDown, CGPoint(x: 40, y: 240)))
        let text = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSTextView }.first)
        text.string = "截图文字\nSecond line"; editor.textDidChange(Notification(name: NSText.didChangeNotification))
        editor.chooseTool("line")
        XCTAssertEqual(editor.annotations.last?.text, "截图文字\nSecond line")
        XCTAssertEqual(editor.annotations.last?.style.size, 22)
        editor.undoAnnotation(); XCTAssertFalse(editor.annotations.contains { $0.tool == "text" })
    }
    @MainActor func testBrushBlurOnlyChangesPaintedAreaAndStylesAreIndependent() throws {
        _ = NSApplication.shared
        let source = image(width: 120, height: 120)
        let context = CGContext(data: nil, width: 120, height: 120, bitsPerComponent: 8, bytesPerRow: 480,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(source, in: CGRect(x: 0, y: 0, width: 120, height: 120))
        var style = AnnotationStyle.defaults(for: "mosaic"); style.size = 18
        let brush = Annotation(tool: "mosaic", start: CGPoint(x: 20, y: 30), end: CGPoint(x: 100, y: 30), style: style, points: [CGPoint(x: 20, y: 30), CGPoint(x: 100, y: 30)])
        style.strength = 30
        XCTAssertEqual(brush.style.strength, 12)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        AnnotationRenderer().draw([brush], base: source, in: CGRect(x: 0, y: 0, width: 120, height: 120))
        NSGraphicsContext.restoreGraphicsState()
        let actual = pixels(try XCTUnwrap(context.makeImage())), original = pixels(source)
        XCTAssertNotEqual(actual, original)
        XCTAssertEqual(actual.prefix(120 * 50 * 4), original.prefix(120 * 50 * 4))
    }
}
