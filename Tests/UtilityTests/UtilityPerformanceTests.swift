import AppKit
import ToolboxCore
import ToolboxUI
import XCTest
@testable import UtilityPlugin

@MainActor
final class UtilityPerformanceTests: XCTestCase {
    func testClipboardAndReplySearch() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ZBOX_NATIVE_PERF"] == "1")
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clip = UtilityApp(), reply = UtilityApp()
        clip.id = "official.clipboard"
        clip.dataRoot = root
        let history = try ClipboardHistory(app: clip, root: root, pasteboard: board)
        history.stopPolling()
        clip.clipboard = history
        reply.id = "official.reply"
        let library = try ReplyLibrary(root: root) { zh, _ in zh }
        reply.replies = library
        defer {
            for app in [clip, reply] { app.window?.delegate = nil; app.window?.close() }
        }
        let body = String(repeating: "这是本地离线生成的合成工作记录。", count: 10)
        library.phrases = (1...1000).map { Phrase(group: "default", title: "标题 \($0)", text: body + "记录\($0)") }
        clip.createWindow()
        clip.window?.setContentSize(NSSize(width: 1100, height: 356))
        clip.renderClipboard()
        let clipboard = try XCTUnwrap(clip.clipboardPanel)
        reply.createWindow()
        reply.render()
        let panel = try XCTUnwrap(reply.replyPanel)
        var replies = [Double]()
        for index in 1...15 {
            let term = "记录\(1000 - index)"
            let start = ProcessInfo.processInfo.systemUptime
            reply.query = term
            panel.setQuery(term)
            reply.window?.contentView?.layoutSubtreeIfNeeded()
            replies.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            XCTAssertEqual(library.matches(query: term, group: "").count, 1)
        }
        print("NATIVE_PERF reply 1000 phrases median ms n=15 search=\(replies.sorted()[7])")
        for scale in [1, 10] {
            let text = String(repeating: body, count: scale)
            history.records = (1...1000).map { ClipboardRecord(kind: "text", text: text + "记录\($0)", digest: String($0), source: "unknown") }
            clipboard.reload(resetSelection: true)
            var times = [Double]()
            for index in 1...15 {
                clip.query = "记录\(1000 - index)"
                let start = ProcessInfo.processInfo.systemUptime
                clipboard.searchChanged()
                clip.window?.contentView?.layoutSubtreeIfNeeded()
                times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                XCTAssertEqual(clipboard.results.count, 1)
            }
            print("NATIVE_PERF clipboard 1000 entries \(text.count) chars median ms n=15 search=\(times.sorted()[7])")
        }
    }
}
