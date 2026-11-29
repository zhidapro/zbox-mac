import AppKit
import XCTest
import ToolboxCore
@testable import zBox

final class HostWindowHeaderTests: XCTestCase {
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
            let aboutFrame = about.convert(about.bounds, to: header), settingsFrame = settings.convert(settings.bounds, to: header)
            XCTAssertEqual(aboutFrame.size, NSSize(width: 32, height: 30)); XCTAssertEqual(settingsFrame.size, aboutFrame.size)
            XCTAssertEqual(settingsFrame.minX - aboutFrame.maxX, 8, accuracy: 0.1)
            XCTAssertEqual(header.bounds.maxX - settingsFrame.maxX, 12, accuracy: 0.1)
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
