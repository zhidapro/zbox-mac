import XCTest
import AppKit
import ImageIO
import ToolboxUI
import ScreenshotSupport
@testable import ScreenshotPlugin

final class CompositionTests: XCTestCase {
    private func image(_ width: Int, _ height: Int, color: CGColor = CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [1, 0, 0, 1])!) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self), offset = (y * image.width + x) * 4
        return (0..<4).map { bytes[offset + $0] }
    }
    private func temporary() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }; return directory
    }
    @MainActor
    func testEditorDrawsTheExportedBackgroundAndMapsEditingBackToSource() throws {
        _ = NSApplication.shared
        let folder = try temporary(), file = UUID().uuidString + ".png"
        let background = try image(1920, 1080, color: CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        try XCTUnwrap(pngData(background)).write(to: folder.appendingPathComponent(file))
        let store = ScreenshotBackgroundStore(directory: folder)
        let state = CaptureEffectsState()
        try state.updateSettings(ScreenshotSettings(["backgroundFile": file, "paddingLeft": "19", "paddingRight": "35",
                                                    "paddingTop": "12", "paddingBottom": "23", "cornerRadius": "8"]))
        try state.setBackground(true, store: store)
        let screen = try XCTUnwrap(NSScreen.main)
        let editor = CaptureEditor(display: CapturedDisplay(screen: screen, image: try image(800, 600), windows: []),
                                   effects: state, stylesURL: nil)
        state.changed = { [weak editor] in editor?.refreshEffects() }
        editor.frame.size = CGSize(width: 800, height: 600)
        editor.selection = CGRect(x: 0, y: 0, width: 180, height: 100)
        let preview = try XCTUnwrap(editor.compositionPreview())
        XCTAssertTrue(editor.bounds.contains(preview.placement.canvas))
        XCTAssertGreaterThan(preview.placement.subject.minY, editor.selection.minY)
        XCTAssertEqual(preview.placement.outputSize, CGSize(width: 234, height: 135))
        XCTAssertEqual(try pixel(preview.image, 18, 50), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(preview.image, 19, 50), [255, 0, 0, 255])

        // Exercise the editor's actual drawing context, including its underlying frozen screen.
        let scale = screen.backingScaleFactor
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(800 * scale), height: Int(600 * scale),
                                              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        editor.draw(editor.bounds)
        NSGraphicsContext.restoreGraphicsState()
        let overlay = try XCTUnwrap(context.makeImage())
        let x = Int(preview.placement.subject.minX * scale)
        let y = Int((editor.bounds.maxY - preview.placement.subject.maxY) * scale) + 22
        XCTAssertEqual(try pixel(overlay, x - 1, y), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(overlay, x, y), [255, 0, 0, 255])

        func event(_ type: NSEvent.EventType, _ source: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: source.applying(preview.placement.sourceToView), modifierFlags: [],
                               timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        editor.chooseTool("line")
        let a = CGPoint(x: 34, y: 29), b = CGPoint(x: 108, y: 60)
        editor.mouseDown(with: event(.leftMouseDown, a))
        editor.mouseDragged(with: event(.leftMouseDragged, b))
        let draft = try XCTUnwrap(editor.compositionPreview())
        editor.mouseUp(with: event(.leftMouseUp, b))
        XCTAssertEqual(editor.annotations.first?.start, a)
        XCTAssertEqual(editor.annotations.first?.end, b)
        let finished = try XCTUnwrap(editor.compositionPreview())
        XCTAssertEqual(pngData(draft.image), pngData(finished.image))
        let source = try XCTUnwrap(editor.rendered())
        for action in ["save", "copy"] {
            let exported = try ScreenshotExport.prepare(source, action: action, settings: state.effectiveSettings, store: store)
            XCTAssertEqual(pngData(finished.image), pngData(exported.image))
        }
        editor.undoAnnotation()
        XCTAssertEqual(pngData(editor.compositionPreview()!.image), pngData(preview.image))
        try state.setRadius(0)
        XCTAssertEqual(try pixel(editor.compositionPreview()!.image, 19, 12), [255, 0, 0, 255])
        editor.chooseTool("text")
        editor.mouseDown(with: event(.leftMouseDown, a))
        let field = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSTextView }.first)
        field.string = "1 px"
        editor.textDidChange(Notification(name: NSText.didChangeNotification, object: field))
        XCTAssertEqual(field.frame.minX, a.applying(preview.placement.sourceToView).x, accuracy: 0.01)
        editor.commitText()
        XCTAssertEqual(editor.annotations.last?.text, "1 px")
        XCTAssertEqual(try XCTUnwrap(editor.annotations.last).rect.maxY, a.y, accuracy: 0.01)

        editor.chooseTool("select")
        let edge = CGPoint(x: 180, y: 50)
        editor.mouseDown(with: event(.leftMouseDown, edge))
        let pointer = edge.applying(preview.placement.sourceToView)
        let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: CGPoint(x: pointer.x + 14, y: pointer.y),
                                      modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                      eventNumber: 0, clickCount: 1, pressure: 1)!
        editor.mouseDragged(with: drag)
        XCTAssertNil(editor.compositionPreview())
        editor.mouseUp(with: event(.leftMouseUp, edge))
        XCTAssertEqual(editor.selection.width, 194, accuracy: 0.01)
        XCTAssertEqual(editor.compositionPreview()?.placement.outputSize.width, 248)

        editor.pinOnSelection = true
        XCTAssertNil(editor.compositionPreview())
        editor.pinOnSelection = false
        try state.setBackground(false)
        XCTAssertNil(editor.compositionPreview())
    }

    @MainActor
    func testSolidColorPreviewAndExportWithAnInactiveImage() throws {
        _ = NSApplication.shared
        let url = try temporary().appendingPathComponent("preferences.json")
        let settings = ScreenshotSettings(["backgroundMode": "color", "backgroundColor": "2468AC", "backgroundFile": "missing.png",
                                           "paddingLeft": "13", "paddingRight": "7", "paddingTop": "5", "paddingBottom": "9", "cornerRadius": "10"])
        let initial = CaptureEffectsState(preferencesURL: url)
        try initial.updateSettings(settings)
        try initial.setBackground(true)
        let state = CaptureEffectsState(preferencesURL: url)
        try state.updateSettings(settings)
        XCTAssertTrue(state.composeBackground)
        let display = CapturedDisplay(screen: try XCTUnwrap(NSScreen.main), image: try image(800, 600), windows: [])
        let editor = CaptureEditor(display: display, effects: state, stylesURL: nil)
        editor.frame.size = CGSize(width: 800, height: 600)
        editor.selection = CGRect(x: 0, y: 0, width: 180, height: 100)
        let preview = try XCTUnwrap(editor.compositionPreview())
        let source = try XCTUnwrap(editor.rendered())
        XCTAssertEqual(preview.placement.outputSize, CGSize(width: 200, height: 114))
        XCTAssertEqual(try pixel(preview.image, 13, 5), [36, 104, 172, 255]) // Outside the rounded corner.
        XCTAssertEqual(try pixel(preview.image, 12, 50), [36, 104, 172, 255])
        XCTAssertEqual(try pixel(preview.image, 13, 50), [255, 0, 0, 255])
        for action in ["copy", "save"] {
            let output = try ScreenshotExport.prepare(source, action: action, settings: state.effectiveSettings)
            XCTAssertEqual(pngData(output.image), pngData(preview.image))
            let long = try ScreenshotExport.prepare(source, action: action, settings: state.effectiveSettings, isLongCapture: true)
            XCTAssertEqual(long.image.width, source.width)
            XCTAssertEqual(try pixel(long.image, 0, 0)[3], 0)
        }
        try state.setBackground(false)
        XCTAssertNil(state.effectiveSettings.background)
        XCTAssertNil(editor.compositionPreview())
    }

    func testFullDisplayCompositionFitsAndAlignsToBackingPixels() throws {
        let selection = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let available = CGRect(x: 0, y: 170, width: 1440, height: 692)
        let layout = try ScreenshotLayout(width: 2880, height: 1800, background: CGSize(width: 2560, height: 1440),
                                          settings: ScreenshotSettings(["paddingLeft": "27", "paddingTop": "83"]))
        for scale: CGFloat in [1, 2] {
            let view = CaptureCompositionPreview(layout: layout, selection: selection, available: available, backingScale: scale)
            XCTAssertTrue(available.contains(view.canvas))
            for rect in [view.canvas, view.subject] {
                for edge in [rect.minX, rect.maxX, rect.minY, rect.maxY] {
                    XCTAssertEqual(edge * scale, (edge * scale).rounded())
                }
            }
            XCTAssertEqual(selection.applying(view.sourceToView), view.subject)
        }
    }

    func testDefaultIsLosslessAndRadiusCreatesTransparentCorners() throws {
        let source = try image(160, 90)
        XCTAssertTrue(try ScreenshotComposition.render(source, settings: ScreenshotSettings()) === source)
        let output = try ScreenshotComposition.render(source, settings: ScreenshotSettings(["cornerRadius": "40"]))
        XCTAssertEqual(output.width, 160); XCTAssertEqual(output.height, 90)
        XCTAssertEqual(try pixel(output, 0, 0)[3], 0)
        XCTAssertEqual(try pixel(output, 80, 45), [255, 0, 0, 255])
        let clamp = try ScreenshotLayout(width: 10, height: 20, settings: ScreenshotSettings(["cornerRadius": "9999"]))
        XCTAssertEqual(clamp.radius, 5)
    }
    func testSmallRoundCornersMatchCircleCoverageAndAreSymmetric() throws {
        let source = try image(32, 24)
        for radius in [1, 2, 3, 4, 8, 12] {
            let output = try ScreenshotComposition.render(source, settings: ScreenshotSettings(["cornerRadius": String(radius)]))
            for y in 0..<radius {
                for x in 0..<radius {
                    // Independent high-resolution coverage reference, only for the small corner.
                    var covered = 0
                    for sy in 0..<128 { for sx in 0..<128 {
                        let dx = Double(radius - x) - (Double(sx) + 0.5) / 128
                        let dy = Double(radius - y) - (Double(sy) + 0.5) / 128
                        if dx * dx + dy * dy <= Double(radius * radius) { covered += 1 }
                    } }
                    let expected = Int((Double(covered) / (128 * 128) * 255).rounded())
                    let actual = try pixel(output, x, y)
                    XCTAssertEqual(Int(actual[3]), expected, accuracy: 1, "r=\(radius) (\(x), \(y))")
                    XCTAssertEqual(try pixel(output, 31 - x, y), actual)
                    XCTAssertEqual(try pixel(output, x, 23 - y), actual)
                    XCTAssertEqual(try pixel(output, 31 - x, 23 - y), actual)
                }
            }
            XCTAssertEqual(try pixel(output, 16, 12), [255, 0, 0, 255])
        }
    }
    func testRoundCornersPreserveFineDetailAndBlendWithoutHalos() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5)); context.fill(CGRect(x: 0, y: 0, width: 16, height: 12))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        for x in stride(from: 4, to: 13, by: 2) { context.fill(CGRect(x: x, y: 0, width: 1, height: 12)) }
        let source = try XCTUnwrap(context.makeImage()), rounded = try ScreenshotComposition.render(source, settings: ScreenshotSettings(["cornerRadius": "3"]))
        for y in 0..<12 { for x in 0..<16 where (3..<13).contains(x) || (3..<9).contains(y) {
            XCTAssertEqual(try pixel(rounded, x, y), try pixel(source, x, y), "Interior changed at \(x),\(y)")
        } }
        let solid = try image(16, 12), background = try image(40, 40, color: CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        let settings = ScreenshotSettings(["cornerRadius": "2", "paddingTop": "4", "paddingRight": "4", "paddingBottom": "4", "paddingLeft": "4"])
        let composed = try ScreenshotComposition.render(solid, settings: settings, background: background)
        let corner = try pixel(composed, 4, 4)
        XCTAssertEqual(Int(corner[0]), 80, accuracy: 1); XCTAssertEqual(corner[1], 0)
        XCTAssertEqual(Int(corner[2]), 175, accuracy: 1); XCTAssertEqual(corner[3], 255)
    }
    func testRoundingTranslucentWindowsPreservesOpacityAndDoesNotErodeExistingEdges() throws {
        let translucent = try image(32, 32, color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5))
        let settings = ScreenshotSettings(["cornerRadius": "8"])
        let once = try ScreenshotComposition.render(translucent, settings: settings)
        let twice = try ScreenshotComposition.render(once, settings: settings)
        let opaque = try ScreenshotComposition.render(image(32, 32), settings: settings)
        for y in 0..<8 { for x in 0..<8 {
            let alpha = Int(try pixel(opaque, x, y)[3])
            XCTAssertEqual(Int(try pixel(once, x, y)[3]), Int((Double(alpha) * 0.5).rounded()), accuracy: 1)
            XCTAssertEqual(try pixel(once, x, y), try pixel(twice, x, y))
        } }
    }

    func testClampedFractionalRadiusAndSmallPreviewRemainSymmetric() throws {
        for size in [1, 3, 5] {
            let output = try ScreenshotComposition.render(image(size, size), settings: ScreenshotSettings(["cornerRadius": "999"]))
            let radius = Double(size) / 2
            for y in 0..<size { for x in 0..<size {
                var covered = 0
                for sy in 0..<128 { for sx in 0..<128 {
                    let dx = Double(x) + (Double(sx) + 0.5) / 128 - radius, dy = Double(y) + (Double(sy) + 0.5) / 128 - radius
                    if dx * dx + dy * dy <= radius * radius { covered += 1 }
                } }
                XCTAssertEqual(Int(try pixel(output, x, y)[3]), Int((Double(covered) / 16384 * 255).rounded()), accuracy: 1)
            } }
        }
        let preview = try ScreenshotComposition.render(image(100, 100), settings: ScreenshotSettings(["cornerRadius": "2"]), maximumPreviewDimension: 25)
        XCTAssertEqual(preview.width, 25); XCTAssertEqual(preview.height, 25)
        XCTAssertEqual(try pixel(preview, 0, 0), try pixel(preview, 24, 24))
        XCTAssertEqual(try pixel(preview, 12, 12), [255, 0, 0, 255])
    }
    func testIndependentInsetsAndOversizedCapture() throws {
        let settings = ScreenshotSettings(["paddingTop": "80", "paddingRight": "120"])
        let layout = try ScreenshotLayout(width: 1280, height: 720, background: CGSize(width: 2560, height: 1440), settings: settings)
        XCTAssertEqual(layout.width, 1464); XCTAssertEqual(layout.height, 864)
        XCTAssertEqual(layout.captureRect, CGRect(x: 64, y: 64, width: 1280, height: 720))
        let large = try ScreenshotLayout(width: 3840, height: 2160, background: CGSize(width: 2560, height: 1440), settings: ScreenshotSettings())
        XCTAssertEqual(large.width, 3968); XCTAssertEqual(large.height, 2288)
        XCTAssertEqual(large.captureRect.width, 3840); XCTAssertEqual(large.captureRect.height, 2160)
        let long = try ScreenshotLayout(width: 100, height: 100_000, background: CGSize(width: 1920, height: 1080), settings: ScreenshotSettings())
        XCTAssertEqual(long.width, 228); XCTAssertEqual(long.height, 100_128)
        XCTAssertEqual(long.captureRect.width, 100)
    }
    func testScrollingExportSkipsBackgroundAndPaddingWithoutResizing() throws {
        let source = try image(200, 4000)
        let settings = ScreenshotSettings(["backgroundFile": "missing.png", "cornerRadius": "24", "paddingLeft": "9999"])
        for action in ["save", "copy"] {
            let result = try ScreenshotExport.prepare(source, action: action, settings: settings, isLongCapture: true)
            XCTAssertEqual(result.image.width, source.width); XCTAssertEqual(result.image.height, source.height)
            XCTAssertEqual(try pixel(result.image, 0, 0)[3], 0)
            XCTAssertEqual(try pixel(result.image, 100, 2000)[3], 255)
        }
    }
    func testInvalidInsetsAndMissingBackgroundNeverSilentlyDropDecoration() throws {
        let size = CGSize(width: 1920, height: 1080)
        for values in [["paddingLeft": "-1"], ["paddingBottom": "-5"], ["paddingRight": String(Int.max)], ["paddingTop": String(Int32.max)]] {
            XCTAssertThrowsError(try ScreenshotLayout(width: 200, height: 100, background: size, settings: ScreenshotSettings(values)))
        }
        XCTAssertThrowsError(try ScreenshotComposition.render(image(10, 10), settings: ScreenshotSettings(["backgroundFile": "missing.png"])))
        // Insets have no effect without a background.
        XCTAssertEqual(try ScreenshotLayout(width: 10, height: 20, settings: ScreenshotSettings(["paddingLeft": "9999"])).width, 10)
    }
    func testSaveAndCopyUseIdenticalDecoratedPNGWhilePinKeepsOriginal() throws {
        let root = try temporary(), sourceURL = root.appendingPathComponent("background.png")
        try pngData(image(1920, 1080, color: CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [0, 0, 1, 1])!))!.write(to: sourceURL)
        let store = ScreenshotBackgroundStore(directory: root.appendingPathComponent("managed"))
        var file = ""; try store.replace(with: sourceURL, previous: nil) { file = $0!.file }
        let settings = ScreenshotSettings(["backgroundFile": file, "cornerRadius": "25", "paddingTop": "40", "paddingBottom": "80", "paddingLeft": "30", "paddingRight": "50"])
        let source = try image(200, 100)
        let saved = try ScreenshotExport.prepare(source, action: "save", settings: settings, store: store)
        let copied = try ScreenshotExport.prepare(source, action: "copy", settings: settings, store: store)
        XCTAssertEqual(saved.png, copied.png); XCTAssertEqual(saved.image.width, 280); XCTAssertEqual(saved.image.height, 220)
        XCTAssertEqual(try pixel(saved.image, 0, 0), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(saved.image, 130, 130), [255, 0, 0, 255])
        XCTAssertTrue(try ScreenshotExport.prepare(source, action: "pin", settings: settings, store: store).image === source)
        let preview = try ScreenshotComposition.render(source, settings: settings, background: store.load(file), maximumPreviewDimension: 1200)
        let decoded = try XCTUnwrap(CGImageSourceCreateWithData(saved.png as CFData, nil))
        let exported = try XCTUnwrap(CGImageSourceCreateImageAtIndex(decoded, 0, nil))
        XCTAssertEqual(pngData(preview), pngData(exported))
    }
    @MainActor
    func testDecoratedPNGsMatchNativeP3WindowPixelsOnBothBackgrounds() throws {
        _ = NSApplication.shared
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        func bitmap(_ width: Int, _ height: Int) throws -> CGContext {
            try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: space, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        let width = 2048, height = 96, pad = 24
        let body = CGRect(x: 0, y: 0, width: width, height: height)
        let window = try bitmap(width, height)
        window.addPath(CGPath(roundedRect: body, cornerWidth: 16, cornerHeight: 16, transform: nil))
        window.clip()
        window.setFillColor(CGColor(colorSpace: space, components: [1, 0.1, 0.1, 1])!)
        window.fill(body)
        window.setFillColor(CGColor(gray: 1, alpha: 1))
        for x in stride(from: 64, to: 512, by: 2) { window.fill(CGRect(x: x, y: 30, width: 1, height: 40)) }
        let source = try XCTUnwrap(window.makeImage())
        let editor = CaptureEditor(display: CapturedDisplay(screen: try XCTUnwrap(NSScreen.main), image: source, windows: []), stylesURL: nil)
        editor.frame.size = body.size; editor.selection = body; editor.windowImage = source
        // Exercise the annotated export path as well as a pass-through of the unedited window.
        XCTAssertTrue(editor.rendered() === source)
        editor.append(Annotation(tool: "line", start: CGPoint(x: 600, y: 20), end: CGPoint(x: 650, y: 20)))
        let annotated = try XCTUnwrap(editor.rendered())
        XCTAssertEqual(annotated.colorSpace?.name, space.name)
        let store = ScreenshotBackgroundStore(directory: try temporary())
        let file = UUID().uuidString + ".png"
        let fill = CGColor(srgbRed: 38 / 255, green: 56 / 255, blue: 88 / 255, alpha: 1)
        let background = try image(1920, 1080, color: fill)
        try XCTUnwrap(pngData(background)).write(to: store.directory.appendingPathComponent(file))
        let canvas = CGRect(x: 0, y: 0, width: width + 2 * pad, height: height + 2 * pad)

        for mode in ["color", "image"] {
            let settings = ScreenshotSettings(["backgroundMode": mode, "backgroundColor": "263858", "backgroundFile": file,
                                               "paddingLeft": "24", "paddingRight": "24", "paddingTop": "24", "paddingBottom": "24", "cornerRadius": "16"])
            let expected = try bitmap(Int(canvas.width), Int(canvas.height))
            if mode == "color" {
                expected.setFillColor(fill); expected.fill(canvas)
            } else {
                let scaledHeight = canvas.width * CGFloat(background.height) / CGFloat(background.width)
                expected.draw(background, in: CGRect(x: 0, y: (canvas.height - scaledHeight) / 2, width: canvas.width, height: scaledHeight))
            }
            expected.draw(annotated, in: body.offsetBy(dx: CGFloat(pad), dy: CGFloat(pad)))
            let expectedBytes = Data(bytes: expected.data!, count: expected.bytesPerRow * expected.height)
            for action in ["save", "copy"] {
                let result = try ScreenshotExport.prepare(annotated, action: action, settings: settings, store: store)
                let reader = try XCTUnwrap(CGImageSourceCreateWithData(result.png as CFData, nil))
                let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(reader, 0, nil))
                XCTAssertEqual(decoded.width, expected.width); XCTAssertEqual(decoded.height, expected.height)
                XCTAssertEqual(decoded.colorSpace?.copyICCData() as Data?, space.copyICCData() as Data?)
                let actual = try bitmap(decoded.width, decoded.height)
                actual.draw(decoded, in: canvas)
                let bytes = Data(bytes: actual.data!, count: actual.bytesPerRow * actual.height)
                XCTAssertEqual(bytes, expectedBytes, "\(mode) / \(action): all rounded edges, 1 px stripes and P3 pixels")
                let offset = (pad + 48) * actual.bytesPerRow + (pad + 800) * 4
                XCTAssertEqual(Array(bytes[offset..<offset + 4]), [255, 26, 26, 255])
            }
        }
    }

    func testImportChecksBothDimensionsAndNormalizesEXIF() throws {
        let root = try temporary()
        for (width, height, accepted) in [(1919, 1080, false), (1920, 1079, false), (1920, 1080, true)] {
            let path = root.appendingPathComponent("\(width)-\(height).png")
            try pngData(image(width, height))!.write(to: path)
            if accepted { XCTAssertEqual(try ScreenshotBackgroundStore.decode(path).width, 1920) }
            else { XCTAssertThrowsError(try ScreenshotBackgroundStore.decode(path)) }
        }
        let rotated = root.appendingPathComponent("rotated.jpg")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(rotated as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try image(1080, 1920), [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let normalized = try ScreenshotBackgroundStore.decode(rotated)
        XCTAssertEqual(normalized.width, 1920); XCTAssertEqual(normalized.height, 1080)
    }
    func testManagedCopySurvivesSourceDeletionAndFailedCommitRollsBack() throws {
        let root = try temporary(), source = root.appendingPathComponent("source.png"), replacement = root.appendingPathComponent("replacement.png")
        let data = try XCTUnwrap(pngData(image(1920, 1080)))
        try data.write(to: source); try data.write(to: replacement)
        let store = ScreenshotBackgroundStore(directory: root.appendingPathComponent("managed"))
        let link = root.appendingPathComponent("linked.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        var file = ""; try store.replace(with: link, previous: nil) { file = $0!.file }
        try FileManager.default.removeItem(at: source)
        XCTAssertEqual(try store.load(file).width, 1920)
        XCTAssertThrowsError(try store.replace(with: replacement, previous: file) { _ in throw CocoaError(.fileWriteOutOfSpace) })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path), [file])
        XCTAssertEqual(try store.load(file).height, 1080)
        XCTAssertThrowsError(try store.load("../replacement.png"))
        try store.removeManagedFiles()
        XCTAssertTrue(FileManager.default.fileExists(atPath: replacement.path))
        try store.replace(with: replacement, previous: nil) { file = $0!.file }
        try store.replace(with: nil, previous: file) { XCTAssertNil($0) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: replacement.path))
    }
}
