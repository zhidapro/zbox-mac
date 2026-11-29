import AppKit
import XCTest
@testable import ToolboxUI

final class WindowPlacementTests: XCTestCase {
    @MainActor func testFullScreenTransitionDoesNotOverwriteNormalFrame() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let window = NSWindow(contentRect: .init(x: 80, y: 90, width: 400, height: 300), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        WindowPlacement.remember(window, directory: directory)
        let url = directory.appendingPathComponent("main.json")
        let original = try Data(contentsOf: url)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        window.setFrame(try XCTUnwrap(NSScreen.main).frame, display: true)
        NotificationCenter.default.post(name: NSWindow.didResizeNotification, object: window)
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    @MainActor func testMoveResizeAndRecreationPersistWithoutClose() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let work = try XCTUnwrap(NSScreen.main).visibleFrame
        let first = NSWindow(contentRect: CGRect(x: work.minX + 40, y: work.minY + 50, width: 400, height: 300), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        first.isReleasedWhenClosed = false
        defer { first.close() }
        XCTAssertFalse(WindowPlacement.remember(first, directory: directory))
        first.orderFront(nil)
        let desired = CGRect(x: work.minX + 90, y: work.minY + 100, width: 540, height: 410)
        first.setFrame(desired, display: true)
        XCTAssertTrue(WindowPlacement.remember(first, directory: directory))
        XCTAssertEqual(first.frame, desired, "Repeated activation must not reposition a live window")

        // A new window/store reads the on-disk record while the original is still open.
        let second = NSWindow(contentRect: .init(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        second.isReleasedWhenClosed = false
        defer { second.close() }
        XCTAssertTrue(WindowPlacement.remember(second, directory: directory))
        XCTAssertEqual(second.frame, desired)
        let other = NSWindow(contentRect: .init(x: 20, y: 30, width: 350, height: 250), styleMask: [.borderless], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        defer { other.close() }
        let initial = other.frame
        XCTAssertFalse(WindowPlacement.remember(other, key: "ocr", directory: directory))
        XCTAssertEqual(other.frame.midX, work.midX, accuracy: 1)
        XCTAssertEqual(other.frame.midY, work.midY, accuracy: 1)
        XCTAssertEqual(other.frame.size, initial.size)
        let isolated = NSWindow(contentRect: initial, styleMask: [.borderless], backing: .buffered, defer: false)
        isolated.isReleasedWhenClosed = false
        defer { isolated.close() }
        XCTAssertFalse(WindowPlacement.remember(isolated, directory: directory.appendingPathComponent("other-plugin")))
        XCTAssertEqual(isolated.frame, other.frame, "Plugin IDs must have separate records")
    }

    @MainActor func testInvalidRecordKeepsDefaultAndIsReplaced() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("main.json")
        try Data("invalid json".utf8).write(to: url)
        let window = NSWindow(contentRect: .init(x: 80, y: 90, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let initial = window.frame
        XCTAssertFalse(WindowPlacement.remember(window, directory: directory))
        let work = try XCTUnwrap(window.screen).visibleFrame
        XCTAssertEqual(window.frame.midX, work.midX, accuracy: 1)
        XCTAssertEqual(window.frame.midY, work.midY, accuracy: 1)
        XCTAssertEqual(window.frame.size, initial.size)
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(contentsOf: url)))
    }

    func testDisplayRemovalResolutionAndMinimumSize() throws {
        let left = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let main = CGRect(x: 0, y: 24, width: 1280, height: 776)
        let saved = CGRect(x: -1200, y: 120, width: 800, height: 600)
        XCTAssertEqual(WindowPlacement.visibleFrame(saved, minimum: .zero, screens: [main, left]), saved)
        let moved = try XCTUnwrap(WindowPlacement.visibleFrame(saved, minimum: .zero, screens: [main]))
        XCTAssertTrue(main.contains(moved)); XCTAssertEqual(moved.size, saved.size)
        let huge = CGRect(x: 100, y: -300, width: 2000, height: 1400)
        XCTAssertEqual(WindowPlacement.visibleFrame(huge, minimum: .zero, screens: [main]), main)
        let small = CGRect(x: 1200, y: 750, width: 10, height: 10)
        let enlarged = try XCTUnwrap(WindowPlacement.visibleFrame(small, minimum: CGSize(width: 720, height: 540), screens: [main]))
        XCTAssertEqual(enlarged.size, CGSize(width: 720, height: 540)); XCTAssertTrue(main.contains(enlarged))
        XCTAssertNil(WindowPlacement.visibleFrame(.zero, minimum: .zero, screens: [main]))
        XCTAssertNil(WindowPlacement.visibleFrame(saved, minimum: .zero, screens: []))
    }
}
