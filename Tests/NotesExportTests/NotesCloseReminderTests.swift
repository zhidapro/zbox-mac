import AppKit
import ToolboxCore
import XCTest
@testable import NotesExportPlugin

final class NotesCloseReminderTests: XCTestCase {
    @MainActor func testClosingBusyExportRespectsReminderPreference() {
        _ = NSApplication.shared
        let app = NotesExportApp()
        let flag = CancellationFlag()
        app.cancellation = flag
        app.busy = true
        app.receive(Message("settings", ["confirmBeforeClosing": "true"]))
        DispatchQueue.main.async {
            XCTAssertNotNil(NSApp.modalWindow)
            NSApp.stopModal(withCode: .cancel)
        }
        let window = NSWindow()
        XCTAssertFalse(app.windowShouldClose(window))
        XCTAssertFalse(app.closeWhenDone)
        XCTAssertFalse(flag.isCancelled())

        app.receive(Message("settings", ["confirmBeforeClosing": "false"]))
        XCTAssertFalse(app.windowShouldClose(window))
        XCTAssertTrue(app.closeWhenDone)
        XCTAssertTrue(flag.isCancelled())
    }

    @MainActor func testHostCloseCancelsBusyExportByDefaultAndWaitsForCleanup() {
        let app = NotesExportApp()
        let flag = CancellationFlag()
        app.cancellation = flag
        app.busy = true
        let request = Message("prepareClose")
        app.receive(request)
        XCTAssertEqual(app.pendingClose?.id, request.id)
        XCTAssertTrue(flag.isCancelled())
        XCTAssertFalse(app.closePrepared)
    }
}
