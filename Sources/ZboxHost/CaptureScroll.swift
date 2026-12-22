import AppKit
import ApplicationServices
import ToolboxCore

/// Only the outstanding user capture's reply handler can reach this operation.
/// The host chooses both direction and step size. No input event crosses IPC.
@MainActor
final class CaptureScroll {
    private var lastStep = -Double.infinity

    func step(_ message: Message, from run: PluginRun, host: HostApp) {
        let now = ProcessInfo.processInfo.systemUptime
        guard !host.quitting, run.replies[message.id] != nil, run.windowPresented,
              host.captureStarted[message.id] != nil, now - lastStep >= 0.15,
              host.runtime.permits(run, id: "official.screenshot", capability: "screenshot.autoScroll"),
              let region = ScreenRegion.decode(message.values, displays: NSScreen.screens.map(\.frame)),
              let main = NSScreen.screens.first, host.pasteAccessibilityGranted, CGPreflightPostEventAccess() else {
            run.send(Message("capture.scrollDenied", ["capture": message.id]))
            return
        }
        lastStep = now
        let point = CGPoint(x: region.midX, y: main.frame.maxY - region.midY)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        Self.scrollEvent(at: point, distance: min(360, region.height * 0.45))?.post(tap: .cghidEventTap)
    }

    static func scrollEvent(at point: CGPoint, distance: CGFloat) -> CGEvent? {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -Int32(distance), wheel2: 0, wheel3: 0)
        event?.location = point
        return event
    }
}
