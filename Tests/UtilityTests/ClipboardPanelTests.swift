import AppKit
import XCTest
import ToolboxCore
import ToolboxUI
@testable import UtilityPlugin

final class ClipboardPanelTests: XCTestCase {
    @MainActor private func withPanel(_ test: (UtilityApp, ClipboardPanel, NSScrollView) throws -> Void) throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = UtilityApp(); app.id = "official.clipboard"; app.dataRoot = root
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        app.clipboard = try ClipboardHistory(app: app, root: root, pasteboard: board); app.clipboard?.stopPolling()
        defer {
            app.window?.delegate = nil; app.window?.close()
            try? FileManager.default.removeItem(at: root)
        }
        app.clipboard?.records = (0..<500).map {
            ClipboardRecord(kind: "text", text: "Synthetic record \($0)", digest: String($0), source: "com.apple.TextEdit")
        }
        app.createWindow(); app.window?.setContentSize(NSSize(width: 1100, height: 356)); app.renderClipboard()
        let panel = try XCTUnwrap(app.clipboardPanel)
        let scroll = try XCTUnwrap(descendants(try XCTUnwrap(app.window?.contentView)).compactMap { $0 as? NSScrollView }.first)
        try test(app, panel, scroll)
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    @MainActor private func renderedIndices(_ app: UtilityApp) -> Set<Int> {
        Set(descendants(app.window!.contentView!).compactMap { view in
            let identifier = view.accessibilityIdentifier()
            guard identifier.hasPrefix("clipboard.card.") else { return nil }
            return Int(identifier.dropFirst("clipboard.card.".count))
        })
    }

    @MainActor func testOpenAndScrollMaterializeOnlyNearbyCards() throws {
        try withPanel { app, panel, scroll in
            XCTAssertEqual(panel.results.count, 500)
            XCTAssertTrue(renderedIndices(app).contains(0))
            let maximum = Int(ceil(scroll.contentSize.width / 264)) + 4
            XCTAssertLessThanOrEqual(renderedIndices(app).count, maximum)
            scroll.contentView.scroll(to: NSPoint(x: 264 * 60, y: 0))
            scroll.reflectScrolledClipView(scroll.contentView)
            app.window?.contentView?.layoutSubtreeIfNeeded()
            XCTAssertTrue(renderedIndices(app).contains(60))
            XCTAssertFalse(renderedIndices(app).contains(0))
            XCTAssertLessThanOrEqual(renderedIndices(app).count, maximum)
            app.window?.makeKeyAndOrderFront(nil)
            panel.togglePreview(); XCTAssertTrue(panel.previewVisible)
            panel.closePreview()
            XCTAssertTrue(renderedIndices(app).contains(0))
            XCTAssertEqual(scroll.contentView.bounds.minX, 0, accuracy: 1)
        }
    }

    @MainActor func testKeyboardSelectionCrossesPageBoundaryAndPreviewWorks() throws {
        try withPanel { app, panel, scroll in
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                     windowNumber: app.window!.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124))
            for _ in 0..<105 { XCTAssertTrue(panel.handleKey(event)) }
            XCTAssertEqual(panel.selectedIndex, 105)
            XCTAssertEqual(panel.selected?.text, "Synthetic record 105")
            XCTAssertEqual(panel.visibleLimit, 200)
            XCTAssertTrue(renderedIndices(app).contains(105))
            XCTAssertLessThanOrEqual(renderedIndices(app).count, Int(ceil(scroll.contentSize.width / 264)) + 4)
            app.window?.makeKeyAndOrderFront(nil)
            panel.togglePreview(); XCTAssertTrue(panel.previewVisible)
            panel.closePreview(); XCTAssertFalse(panel.previewVisible)
        }
    }

    @MainActor func testSearchEmptyCategoryAndLiveReloadPreserveSelection() throws {
        try withPanel { app, panel, _ in
            panel.select(60)
            let selected = panel.selectedID
            app.clipboard?.records.insert(ClipboardRecord(kind: "text", text: "New entry", digest: "new", source: "unknown"), at: 0)
            panel.reload()
            XCTAssertEqual(panel.selectedID, selected); XCTAssertEqual(panel.selectedIndex, 61)
            XCTAssertTrue(renderedIndices(app).contains(61))
            panel.switchCategory("image")
            XCTAssertTrue(panel.results.isEmpty); XCTAssertTrue(renderedIndices(app).isEmpty)
            app.query = "Synthetic record 321"; panel.searchChanged()
            XCTAssertEqual(panel.category, "all"); XCTAssertEqual(panel.results.count, 1)
            XCTAssertEqual(panel.selected?.text, "Synthetic record 321")
            XCTAssertEqual(renderedIndices(app), [0])
            panel.switchCategory("all")
            XCTAssertEqual(panel.results.count, 501); XCTAssertEqual(panel.selectedIndex, 0)
            XCTAssertEqual(panel.visibleLimit, 100)
        }
    }

    @MainActor func testLargeHistorySearchPreservesOrderAndFilenameMatches() throws {
        try withPanel { app, panel, _ in
            let history = try XCTUnwrap(app.clipboard)
            history.records.insert(ClipboardRecord(kind: "files", files: ["/tmp/SYNTHETIC Record.pdf"],
                                                  digest: "file", source: "unknown"), at: 202)
            app.query = "synthetic record"
            panel.searchChanged()
            XCTAssertEqual(panel.results, history.records)
            XCTAssertEqual(panel.selectedID, history.records.first?.id)
            app.query = "record 4"
            panel.searchChanged()
            XCTAssertEqual(panel.results, history.records.filter { $0.text.localizedCaseInsensitiveContains(app.query) })
            XCTAssertEqual(panel.selected?.text, "Synthetic record 4")
            app.query = ".pdF"
            panel.searchChanged()
            XCTAssertEqual(panel.results, [history.records[202]])
        }
    }

    @MainActor func testThumbnailReuseAcrossPanelReopenAndCleanup() throws {
        try withPanel { app, panel, _ in
            let history = try XCTUnwrap(app.clipboard)
            let context = try XCTUnwrap(CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let data = try XCTUnwrap(pngData(try XCTUnwrap(context.makeImage())))
            let board = history.pasteboard
            board.clearContents(); board.setData(data, forType: .png); history.poll(); history.finishPending()
            let file = history.images.appendingPathComponent(try XCTUnwrap(history.records.first?.image))
            panel.reload(resetSelection: true)
            let thumbnail = try XCTUnwrap(history.thumbnail(named: file.lastPathComponent))
            let older = history.images.appendingPathComponent(UUID().uuidString + ".png")
            try FileManager.default.copyItem(at: file, to: older)
            history.records += (0..<12).map { ClipboardRecord(kind: "text", text: "Entry \($0)", digest: String($0), source: "unknown") }
            history.records.append(ClipboardRecord(kind: "image", text: "Older image", image: older.lastPathComponent, digest: "older", source: "unknown"))
            let olderThumbnail = try XCTUnwrap(history.thumbnail(named: older.lastPathComponent))
            XCTAssertLessThanOrEqual(max(thumbnail.size.width, thumbnail.size.height), 504)
            panel.dismiss(restoreFocus: false)
            XCTAssertNil(app.window); XCTAssertNil(app.clipboardPanel)
            app.createWindow(); app.renderClipboard()
            XCTAssertTrue(thumbnail === history.thumbnail(named: file.lastPathComponent))
            app.clipboardPanel?.dismiss(restoreFocus: false)
            RunLoop.main.run(until: Date().addingTimeInterval(2.2))
            XCTAssertNil(app.window)
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
            XCTAssertTrue(thumbnail === history.thumbnail(named: file.lastPathComponent))
            XCTAssertFalse(olderThumbnail === history.thumbnail(named: older.lastPathComponent))
            history.clear()
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            XCTAssertNil(history.thumbnail(named: file.lastPathComponent))
        }
    }

    @MainActor func testPasteResultReleasesHiddenWindowOnlyOnSuccess() throws {
        try withPanel { app, panel, _ in
            let window = try XCTUnwrap(app.window)
            // A late success must not close a panel that the user has reopened.
            window.makeKeyAndOrderFront(nil)
            app.receive(Message("paste.result", ["failed": "false"]))
            XCTAssertTrue(app.clipboardPanel === panel)
            window.orderOut(nil)
            app.receive(Message("paste.result", ["failed": "true"]))
            XCTAssertTrue(window.isVisible)
            XCTAssertTrue(app.clipboardPanel === panel)
            window.orderOut(nil)
            app.receive(Message("paste.result", ["failed": "false"]))
            XCTAssertNil(app.window)
            XCTAssertNil(app.clipboardPanel)
            XCTAssertNotNil(app.clipboard)
        }
    }

    @MainActor func testLanguageAndHeightChangesKeepSelectedCardAvailable() throws {
        try withPanel { app, panel, _ in
            panel.select(60)
            let selected = panel.selectedID
            for (language, theme) in [("zh-CN", "light"), ("en", "dark")] {
                app.context = ["language": language, "theme": theme]; applyContext(app.context)
                for height in [300, 356, 440, 520] {
                    app.clipboard?.settings["panelHeight"] = String(height)
                    app.positionClipboard([:], keepScreen: true); app.renderClipboard()
                    app.window?.contentView?.layoutSubtreeIfNeeded()
                    XCTAssertEqual(app.window?.frame.height, CGFloat(height))
                    XCTAssertEqual(panel.selectedID, selected)
                    XCTAssertTrue(renderedIndices(app).contains(60))
                    let labels = descendants(app.window!.contentView!).compactMap { ($0 as? NSTextField)?.stringValue }
                    XCTAssertTrue(labels.contains(language == "en" ? "Clipboard" : "多剪切板"))
                }
            }
        }
    }
}
