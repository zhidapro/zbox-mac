import AppKit
import XCTest
import ToolboxCore
@testable import zBox

@MainActor
final class HostPageScrollingTests: XCTestCase {
    func testDiscoverAndStatisticsKeepFiltersAboveScrollingContent() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice)
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.11.0")
        for id in HostTools.ids { host.runtime.states[id] = PluginState(installed: true, enabled: false) }
        let window = HostWindow(host: host)
        defer { window.close() }

        for (language, size) in [("zh-CN", NSSize(width: 1149, height: 916)), ("en", NSSize(width: 900, height: 600))] {
            host.preferences.language = language
            window.setContentSize(size)
            for page in ["discover", "statistics"] {
                window.navigate(page)
                let scroll = try XCTUnwrap(window.scroll)
                let root = try XCTUnwrap(window.contentView)
                let views = descendants(root)
                let isDiscover = page == "discover"
                let english = language == "en"
                let filter = try XCTUnwrap(views.first { isDiscover ? $0 is NSSearchField : $0 is NSPopUpButton })
                let chipTitle = isDiscover ? (english ? "All " : "全部 ") : (english ? "Today" : "今天")
                let chip = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first {
                    $0.title.hasPrefix(chipTitle)
                })
                let body = try XCTUnwrap(isDiscover ? window.marketResults : window.statisticsPanel)
                let filterFrame = filter.convert(filter.bounds, to: root)
                let chipFrame = chip.convert(chip.bounds, to: root)
                let bodyFrame = body.convert(body.bounds, to: root)

                scroll.contentView.scroll(to: NSPoint(x: 0, y: 150))
                scroll.reflectScrolledClipView(scroll.contentView)

                XCTAssertEqual(filter.convert(filter.bounds, to: root), filterFrame, page)
                XCTAssertEqual(chip.convert(chip.bounds, to: root), chipFrame, page)
                XCTAssertGreaterThan(body.convert(body.bounds, to: root).minY, bodyFrame.minY, page)
                XCTAssertLessThanOrEqual(scroll.convert(scroll.bounds, to: root).maxY, chipFrame.minY, page)

                if let search = filter as? NSSearchField {
                    search.stringValue = "no-results-for-scroll-test"
                    search.sendAction(search.action, to: search.target)
                    root.layoutSubtreeIfNeeded()
                    let empty = try XCTUnwrap(descendants(body).compactMap { $0 as? NSTextField }.first)
                    XCTAssertFalse(empty.visibleRect.isEmpty)
                    window.marketQuery = ""
                } else {
                    window.usageRange = .all
                    chip.performClick(nil)
                    XCTAssertEqual(window.usageRange, .today)
                }
            }
        }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
