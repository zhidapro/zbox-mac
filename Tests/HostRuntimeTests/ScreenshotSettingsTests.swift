import AppKit
import XCTest
import ToolboxCore
import ToolboxUI
import ScreenshotSupport
@testable import zBox

@MainActor
final class ScreenshotSettingsTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func snapshot(_ view: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["ZBOX_SCREENSHOT_REVIEW_DIR"] else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
    }
    func testScreenshotHintPatchPersistsOnlyAllowedBoolean() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.11.0")
        let id = "official.screenshot"
        runtime.states[id] = PluginState(installed: true, enabled: true)
        runtime.manifests[id] = Manifest(id: id, name: "屏幕截图", runtime: "native", entry: "app", capabilities: [])
        let data = runtime.businessRoot(id); try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try JSONEncoder().encode(["cornerRadius": "24"]).write(to: data.appendingPathComponent("settings.json"))
        try runtime.patchNativeSettings(id, values: ["showToolbarHint": "false"])
        XCTAssertEqual(runtime.settingsValues(id)["showToolbarHint"], "false")
        XCTAssertEqual(runtime.settingsValues(id)["cornerRadius"], "24")
        try runtime.patchNativeSettings(id, values: ["showToolbarHint": "true"])
        XCTAssertEqual(runtime.settingsValues(id)["showToolbarHint"], "true")
        for patch in [["showToolbarHint": "yes"], ["showToolbarHint": "false", "cornerRadius": "0"], ["cornerRadius": "0"]] {
            XCTAssertThrowsError(try runtime.patchNativeSettings(id, values: patch))
        }
        runtime.states[id]?.enabled = false
        XCTAssertThrowsError(try runtime.patchNativeSettings(id, values: ["showToolbarHint": "false"]))
        runtime.states[id]?.installed = false
        XCTAssertThrowsError(try runtime.patchNativeSettings(id, values: ["showToolbarHint": "false"]))
    }
    func testNativeAppearanceLayoutsAndValidation() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 2560, height: 1440, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let gradient = try XCTUnwrap(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [NSColor.systemIndigo.cgColor, NSColor.systemTeal.cgColor] as CFArray, locations: [0, 1]))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 2560, y: 1440), options: [])
        let source = directory.appendingPathComponent("background.png")
        try pngData(XCTUnwrap(context.makeImage()))!.write(to: source)
        let store = ScreenshotBackgroundStore(directory: directory.appendingPathComponent("managed"))
        var filename = ""; try store.replace(with: source, previous: nil) { filename = $0!.file }
        for (english, width, dark, background) in [(false, 740.0, false, true), (true, 500.0, true, true), (false, 500.0, false, false)] {
            var commits: [[String: String]] = []
            let values = background ? ["cornerRadius": "24", "backgroundFile": filename, "backgroundName": "Sample background.png"] : [:]
            let view = ScreenshotAppearanceView(values: values, english: english, store: store) { commits.append($0) }
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 1100), styleMask: [], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let canvas = Surface(Style.canvas); window.contentView = canvas
            window.setContentSize(CGSize(width: width, height: 1100))
            view.translatesAutoresizingMaskIntoConstraints = false; canvas.addSubview(view)
            NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: canvas.leadingAnchor), view.topAnchor.constraint(equalTo: canvas.topAnchor), view.widthAnchor.constraint(equalTo: canvas.widthAnchor)])
            canvas.layoutSubtreeIfNeeded(); canvas.layoutSubtreeIfNeeded()
            window.setContentSize(CGSize(width: width, height: view.frame.height)); canvas.layoutSubtreeIfNeeded()
            let fields = descendants(view).compactMap { $0 as? NSSlider }.filter { $0.identifier?.rawValue.hasPrefix("screenshot.") == true }
            XCTAssertEqual(fields.count, 5)
            let radius = try XCTUnwrap(fields.first { $0.identifier?.rawValue == "screenshot.cornerRadius" })
            let padding = try XCTUnwrap(fields.first { $0.identifier?.rawValue == "screenshot.paddingLeft" })
            XCTAssertEqual(padding.isEnabled, background)
            XCTAssertTrue(descendants(view).compactMap { $0 as? NSTextField }.allSatisfy { !$0.isEditable })
            radius.doubleValue = 36; radius.sendAction(radius.action, to: radius.target)
            XCTAssertEqual(commits.last?["cornerRadius"], "36")
            if background {
                padding.doubleValue = 120; padding.sendAction(padding.action, to: padding.target)
                XCTAssertEqual(commits.last?["paddingLeft"], "120")
                padding.doubleValue = 64; padding.sendAction(padding.action, to: padding.target)
            }
            view.layoutSubtreeIfNeeded()
            XCTAssertTrue(descendants(view).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains(background ? "1408 × 848" : "1280 × 720") })
            for control in descendants(view).compactMap({ $0 as? NSControl }) where !control.isHidden && !control.bounds.isEmpty {
                let visible = control.superview!.convert(control.alignmentRect(forFrame: control.frame), to: view)
                XCTAssertTrue(view.bounds.insetBy(dx: -1, dy: -1).contains(visible), "\(type(of: control)) \((control as? NSTextField)?.stringValue ?? control.identifier?.rawValue ?? "") \(visible) outside \(view.bounds)")
            }
            try snapshot(canvas, name: "settings-\(english ? "en" : "zh")-\(Int(width))-\(background ? "background" : "default")")
            let mode = try XCTUnwrap(descendants(view).compactMap { $0 as? NSSegmentedControl }.first { $0.identifier?.rawValue == "screenshot.backgroundMode" })
            let well = try XCTUnwrap(descendants(view).compactMap { $0 as? NSColorWell }.first)
            func selectMode(_ segment: Int) {
                mode.selectedSegment = segment
                mode.sendAction(mode.action, to: mode.target)
            }
            XCTAssertEqual(mode.selectedSegment, 0)
            selectMode(1)
            XCTAssertEqual(commits.last, ["backgroundMode": "color"])
            XCTAssertFalse(well.isHidden)
            XCTAssertTrue(padding.isEnabled)
            well.color = Style.color(0x2468AC)
            well.sendAction(well.action, to: well.target)
            XCTAssertEqual(commits.last, ["backgroundColor": "2468AC"])
            selectMode(0)
            XCTAssertEqual(commits.last, ["backgroundMode": "image"])
            XCTAssertTrue(well.isHidden)
            XCTAssertEqual(padding.isEnabled, background)
            selectMode(1)
            XCTAssertEqual(well.color, Style.color(0x2468AC))
            window.close()
        }
    }
    func testHostSettingsScrollWithWindowHeightAndEndAtLastGroup() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice)
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.11.0")
        let id = "official.screenshot"
        host.runtime.states[id] = PluginState(installed: true, enabled: false)
        let window = HostWindow(host: host)
        defer { window.close() }

        for language in ["zh-CN", "en"] {
            host.preferences.language = language
            for page in ["general", id] {
                window.navigate(page)
                let scroll = try XCTUnwrap(window.settingsScroll)
                let document = try XCTUnwrap(scroll.documentView)
                let canvas = try XCTUnwrap(window.contentView)
                let search = try XCTUnwrap(window.search)
                let lastButton = try XCTUnwrap(window.categoryList?.arrangedSubviews.last as? ActionButton)
                let lastGroup = try XCTUnwrap(window.categories[lastButton.title])

                window.setContentSize(NSSize(width: 900, height: 600))
                canvas.layoutSubtreeIfNeeded()
                let smallHeight = scroll.contentSize.height
                let searchOffset = canvas.bounds.maxY - search.convert(search.bounds, to: canvas).maxY
                for height: CGFloat in [950, 600] {
                    window.setContentSize(NSSize(width: 900, height: height))
                    canvas.layoutSubtreeIfNeeded()
                    XCTAssertEqual(scroll.contentSize.height, smallHeight + height - 600, accuracy: 1, page)
                    XCTAssertEqual(canvas.bounds.maxY - search.convert(search.bounds, to: canvas).maxY, searchOffset, accuracy: 1, page)
                    let bottomInset = scroll.convert(scroll.bounds, to: canvas).minY - canvas.bounds.minY
                    XCTAssertTrue((0...24).contains(bottomInset), "\(page): \(bottomInset)")
                    lastButton.performClick(nil)
                    let groupFrame = lastGroup.convert(lastGroup.bounds, to: document)
                    XCTAssertLessThanOrEqual(document.bounds.maxY - groupFrame.maxY, 28, page)
                    let bottomOffset = max(0, document.bounds.height - scroll.contentSize.height)
                    XCTAssertEqual(scroll.documentVisibleRect.minY, min(groupFrame.minY, bottomOffset), accuracy: 1, page)
                    XCTAssertEqual(window.selectedSection, lastButton.title, page)
                    XCTAssertEqual(window.categoryButtons.values.filter(\.selected).count, 1, page)
                }

                document.scroll(.zero)
                document.scroll(NSPoint(x: 0, y: document.bounds.maxY))
                XCTAssertEqual(scroll.documentVisibleRect.maxY, document.bounds.maxY, accuracy: 1, page)
                XCTAssertEqual(window.selectedSection, lastButton.title, page)
                search.stringValue = "no-matching-settings"
                search.sendAction(search.action, to: search.target)
                canvas.layoutSubtreeIfNeeded()
                XCTAssertTrue(window.categoryButtons.isEmpty, page)
                XCTAssertEqual(scroll.documentVisibleRect.minY, 0, accuracy: 1, page)
                XCTAssertLessThan(document.bounds.height, scroll.contentSize.height, page)
            }
        }
    }
    func testHostSettingsUseExistingStoreAndKeepScrollPositionWhileEditing() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice)
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.8.0")
        host.runtime.states["official.screenshot"] = PluginState(installed: true, enabled: false)
        host.runtime.manifests["official.screenshot"] = Manifest(id: "official.screenshot", name: "屏幕截图", runtime: "native", entry: "app", capabilities: [])
        let window = HostWindow(host: host); host.window = window
        defer { host.window = nil; window.close() }
        window.navigate("official.screenshot"); window.contentView?.layoutSubtreeIfNeeded()
        let appearance = host.context["language"] == "en" ? "Appearance" : "外观界面"
        window.selectCategory(appearance)
        XCTAssertEqual(window.categoryButtons.values.filter(\.selected).count, 1)
        XCTAssertEqual(window.selectedSection, appearance); XCTAssertNil(host.runtime.runs["official.screenshot"])
        let radius = try XCTUnwrap(descendants(window.contentView!).compactMap { $0 as? NSSlider }.first { $0.identifier?.rawValue == "screenshot.cornerRadius" })
        let frame = window.frame, offset = window.settingsScroll?.contentView.bounds.origin
        radius.doubleValue = 28; radius.sendAction(radius.action, to: radius.target)
        XCTAssertEqual(window.readToolSettings("official.screenshot")["cornerRadius"], "28")
        XCTAssertEqual(window.frame, frame); XCTAssertEqual(window.settingsScroll?.contentView.bounds.origin, offset)
        try snapshot(window.contentView!, name: "host-settings-native")
        host.preferences.language = "en"; window.render(); window.selectCategory("Appearance")
        XCTAssertEqual(window.categoryButtons.values.filter(\.selected).count, 1)
        XCTAssertTrue(descendants(window.contentView!).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Screenshot settings" })
        try snapshot(window.contentView!, name: "host-settings-native-en")
    }
}
