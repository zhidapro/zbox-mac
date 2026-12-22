import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class HostWindowHeaderTests: XCTestCase {
    @MainActor func testUnmeasuredHeaderLeavesSystemTitleBarIntact() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let header = WindowHeader()
        let root = try XCTUnwrap(window.contentView)
        root.addSubview(header)
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        let titleBar = try XCTUnwrap(close.superview)
        let initial = titleBar.frame
        XCTAssertGreaterThan(initial.height, 0)
        header.setFrameOrigin(NSPoint(x: 0, y: root.bounds.maxY))
        header.centerWindowButtons()
        XCTAssertEqual(titleBar.frame, initial)
    }

    @MainActor func testHeaderActionsNavigateAndUseLocalizedLabels() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp()
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.11.34")
        let window = HostWindow(host: host)
        defer { window.close() }
        XCTAssertFalse(window.isRestorable)
        window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: false)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func button(_ id: String) throws -> NSButton {
            try XCTUnwrap(descendants(try XCTUnwrap(window.contentView)).first { $0.identifier?.rawValue == id } as? NSButton)
        }
        for (language, aboutTitle, settingsTitle) in [("zh-CN", "关于我们", "通用设置"), ("en", "About us", "General settings")] {
            host.preferences.language = language
            window.navigate("home")
            window.contentView?.layoutSubtreeIfNeeded()
            let about = try button("host.about"), settings = try button("host.general-settings")
            XCTAssertEqual(about.toolTip, aboutTitle); XCTAssertEqual(about.accessibilityLabel(), aboutTitle)
            XCTAssertEqual(settings.toolTip, settingsTitle); XCTAssertEqual(settings.accessibilityLabel(), settingsTitle)
            let header = try XCTUnwrap(window.windowHeader)
            XCTAssertEqual(header.bounds.height, 66, accuracy: 0.1)
            let frame = try XCTUnwrap(window.contentView?.superview)
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                let control = try XCTUnwrap(window.standardWindowButton(type))
                let rect = control.convert(control.bounds, to: nil)
                XCTAssertEqual(rect.midY, header.convert(header.bounds, to: nil).midY, accuracy: 0.5)
                for y in [rect.midY, rect.midY - rect.height / 4] {
                    let point = NSPoint(x: rect.midX, y: y)
                    XCTAssertTrue(frame.hitTest(point) === control, "Missed \(type) at \(point)")
                    XCTAssertTrue(header.containsWindowButton(at: point))
                }
            }
            let pages = try ["home", "discover", "statistics", "my"].map { try button("host." + $0) }
            let left = pages[0].convert(pages[0].bounds, to: header).minX
            let right = pages[3].convert(pages[3].bounds, to: header).maxX
            XCTAssertEqual((left + right) / 2, header.bounds.midX, accuracy: 1)
            for item in pages + [about, settings] {
                let center = item.convert(NSPoint(x: item.bounds.midX, y: item.bounds.midY), to: frame.superview)
                XCTAssertTrue(frame.hitTest(center) === item, "Title bar obscures " + item.title)
            }
            let aboutFrame = about.convert(about.bounds, to: header), settingsFrame = settings.convert(settings.bounds, to: header)
            XCTAssertEqual(aboutFrame.size, NSSize(width: 32, height: 30)); XCTAssertEqual(settingsFrame.size, aboutFrame.size)
            XCTAssertEqual(settingsFrame.minX - aboutFrame.maxX, 8, accuracy: 0.1)
            XCTAssertEqual(header.bounds.maxX - settingsFrame.maxX, 18, accuracy: 0.1)
            XCTAssertEqual(aboutFrame.midY, header.bounds.midY, accuracy: 0.1)
            about.performClick(nil); XCTAssertEqual(window.page, "about")
            let rootView = try XCTUnwrap(window.contentView)
            rootView.layoutSubtreeIfNeeded()
            let fields = descendants(rootView).compactMap { $0 as? NSTextField }
            let email = try XCTUnwrap(fields.first { $0.stringValue.hasSuffix("380558146@qq.com") })
            let accountTitle = language == "en" ? "WeChat Official Account: AI造物说" : "公众号：AI造物说"
            let account = try XCTUnwrap(fields.first { $0.superview === email.superview && $0.stringValue == accountTitle })
            let emailFrame = email.convert(email.bounds, to: rootView), accountFrame = account.convert(account.bounds, to: rootView)
            XCTAssertGreaterThan(accountFrame.minX, emailFrame.maxX)
            XCTAssertEqual(accountFrame.midY, emailFrame.midY, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(accountFrame.width + 1, account.intrinsicContentSize.width)
            XCTAssertTrue(rootView.bounds.contains(accountFrame))
            try button("host.general-settings").performClick(nil); XCTAssertEqual(window.page, "general")
            try button("host.about").performClick(nil); XCTAssertEqual(window.page, "about")
        }
    }
}
