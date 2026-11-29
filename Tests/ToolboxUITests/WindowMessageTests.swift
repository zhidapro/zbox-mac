import AppKit
import XCTest
import ToolboxCore
import ToolboxUI

@MainActor final class WindowMessageTests: XCTestCase {
    func testFocusIdentifiesVisibleAndMinimizedWindowsAndRejectsClosedWindows() throws {
        _ = NSApplication.shared
        func window() -> NSWindow {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 180, height: 100), styleMask: [.titled, .miniaturizable, .closable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.orderFront(nil); return w
        }
        let first = window(), second = window()
        defer { first.close(); second.close() }
        let id = String(second.windowNumber)
        func send(_ name: String, _ values: [String: String] = [:]) -> (String, [String: String]) {
            let request = Message(name, values)
            var reply = ("", [String: String]())
            XCTAssertTrue(LightAppWindows.handle(request) { message, action, data in
                XCTAssertEqual(message.id, request.id); reply = (action, data)
            })
            return reply
        }
        second.miniaturize(nil)
        for _ in 0..<50 where !second.isMiniaturized { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(second.isMiniaturized)
        let list = try XCTUnwrap(send("windows.list").1["windows"])
        let rows = try JSONDecoder().decode([[String: String]].self, from: Data(list.utf8))
        XCTAssertTrue(Set([String(first.windowNumber), id]).isSubset(of: Set(rows.compactMap { $0["id"] })))
        XCTAssertEqual(send("windows.focus", ["id": id]).0, "window.focused")
        XCTAssertFalse(second.isMiniaturized)
        second.close()
        XCTAssertEqual(send("windows.focus", ["id": id]).1["code"], "window_unavailable")
        XCTAssertEqual(send("windows.focus", ["id": "invalid"]).1["code"], "window_unavailable")
    }
}
