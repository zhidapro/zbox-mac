import AppKit
import XCTest
@testable import ToolboxUI

final class LightAppWindowChromeTests: XCTestCase {
    @MainActor func testSharedHeaderPreservesBusinessSizeAndMinimumSize() throws {
        _ = NSApplication.shared
        for size in [NSSize(width: 640, height: 800), NSSize(width: 480, height: 500), NSSize(width: 470, height: 200)] {
            let window = LightAppWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentMinSize = size
            let content = NSTextField(string: "Unsaved input")
            window.title = "Light app"
            let chrome = LightAppWindowChrome.install(in: window, content: content, english: false, settings: {})
            window.orderFront(nil)
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            XCTAssertEqual(chrome.header.frame.height, 44, accuracy: 0.01)
            XCTAssertEqual(content.frame.height, size.height, accuracy: 0.01)
            XCTAssertEqual(window.minSize.height, size.height + 44, accuracy: 0.01)
            XCTAssertEqual(chrome.settingsButton.frame.size, NSSize(width: 32, height: 30))
            XCTAssertEqual(chrome.settingsButton.title, "")
            XCTAssertEqual(chrome.settingsButton.glyphSize, 16)
            XCTAssertEqual(chrome.header.bounds.maxX - chrome.settingsButton.convert(chrome.settingsButton.bounds, to: chrome.header).maxX, 12, accuracy: 0.01)
        }
    }

    @MainActor func testRecorderFolderPrecedesSettingsAndNavigationKeepsInput() throws {
        _ = NSApplication.shared
        let window = LightAppWindow(contentRect: CGRect(x: 0, y: 0, width: 440, height: 500), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let input = NSTextField(string: "Unsaved input"), originalFrame = window.frame
        var settingsRequests = 0, folderRequests = 0
        let chrome = LightAppWindowChrome.install(in: window, content: input, english: false, settings: { settingsRequests += 1 }, folder: { folderRequests += 1 })
        window.contentView?.layoutSubtreeIfNeeded()
        let folder = try XCTUnwrap(chrome.folderButton)
        let left = folder.convert(folder.bounds, to: chrome.header), right = chrome.settingsButton.convert(chrome.settingsButton.bounds, to: chrome.header)
        XCTAssertEqual(left.size, right.size)
        XCTAssertEqual(right.minX - left.maxX, 8, accuracy: 0.01)
        for _ in 0..<2 { chrome.settingsButton.performClick(nil) }
        folder.performClick(nil)
        XCTAssertEqual(settingsRequests, 2); XCTAssertEqual(folderRequests, 1)
        XCTAssertEqual(input.stringValue, "Unsaved input")
        XCTAssertTrue(input.window === window)
        chrome.update(english: true)
        XCTAssertEqual(chrome.settingsButton.toolTip, "Open this app’s settings")
        XCTAssertEqual(folder.toolTip, "Open recordings folder")
        XCTAssertEqual(window.frame.width, originalFrame.width)
        let frame = window.frame
        LightAppWindowChrome.install(in: window, content: input, english: true, settings: {})
        XCTAssertEqual(window.frame, frame, "Refreshing a panel must not grow its titlebar again")
        XCTAssertEqual(input.stringValue, "Unsaved input")
    }
}
