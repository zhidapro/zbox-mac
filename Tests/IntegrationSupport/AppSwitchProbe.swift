import AppKit

// Emulate the short interval when an app is active but its windows are not ready.
var phase = ""
var deadline = 0.0
var busy: Bool { ProcessInfo.processInfo.systemUptime < deadline }

final class ProbeApplication: NSApplication {
    private var unavailable: Bool { busy && phase == "empty" }
    override func accessibilityFocusedWindow() -> Any? { unavailable ? nil : super.accessibilityFocusedWindow() }
    override func accessibilityMainWindow() -> Any? { unavailable ? nil : super.accessibilityMainWindow() }
    override func accessibilityWindows() -> [Any]? { unavailable ? [] : super.accessibilityWindows() }
}

final class ProbeWindow: NSWindow {
    override func setAccessibilityMinimized(_ value: Bool) {
        if !busy { super.setAccessibilityMinimized(value) }
    }
    override func accessibilityPerformRaise() -> Bool {
        // AX may accept an action before the window manager can apply it.
        busy || super.accessibilityPerformRaise()
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    private var reopens = 0
    let window = ProbeWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 220),
                             styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)

    func applicationDidBecomeActive(_ notification: Notification) {
        if busy && phase == "covered" { window.orderBack(nil) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        reopens += 1
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "App switch test"
        window.setFrameOrigin(NSPoint(x: Double(CommandLine.arguments[1])!, y: Double(CommandLine.arguments[2])!))
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.global().async {
            while let command = readLine() {
                DispatchQueue.main.async { self.respond(command) }
            }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    func respond(_ command: String) {
        switch command {
        case "hide": NSApp.hide(nil)
        case "minimize": window.miniaturize(nil)
        case "other":
            if let screen = NSScreen.screens.first(where: { $0 != window.screen }) {
                window.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - window.frame.width / 2,
                                              y: screen.visibleFrame.midY - window.frame.height / 2))
            }
        case "covered", "empty", "restore", "cancel":
            phase = command
            deadline = ProcessInfo.processInfo.systemUptime + (command == "cancel" ? 0.4 : 0.18)
        default: break
        }
        let state: [String: Any] = [
            "active": NSApp.isActive, "key": window.isKeyWindow, "minimized": window.isMiniaturized,
            "hidden": NSApp.isHidden, "reopens": reopens,
            "visible": window.isVisible && window.occlusionState.contains(.visible),
            "frame": NSStringFromRect(window.frame), "screens": NSScreen.screens.count, "busy": busy
        ]
        print(String(decoding: try! JSONSerialization.data(withJSONObject: state), as: UTF8.self))
        fflush(stdout)
    }
}

let app = ProbeApplication.shared, delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
