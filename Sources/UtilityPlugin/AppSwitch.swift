import AppKit
import ApplicationServices
import ToolboxCore

extension UtilityApp {
    func activate(_ path: String, request: Message?) {
        switchTask?.cancel()
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path), url.pathExtension == "app" else {
            if let request { connection.reply(request, "error", ["code": "应用已移除，请在设置中重新关联。 / App missing; relink in settings."]) }
            return
        }
        let source = NSWorkspace.shared.frontmostApplication
        switchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let message = try await switchToApp(at: url, from: source)
                try Task.checkCancellation()
                status.stringValue = message
                if let request { connection.reply(request, "activated", ["status": message]) }
            } catch where Task.isCancelled || error is CancellationError {
                if let request { connection.reply(request, "cancelled") }
            } catch {
                if let request { connection.reply(request, "error", ["code": "应用启动失败 / Could not launch app"]) }
            }
        }
    }

    @MainActor private func switchToApp(at url: URL, from source: NSRunningApplication?) async throws -> String {
        try Task.checkCancellation()
        let workspace = NSWorkspace.shared
        let resolvedURL = url.resolvingSymlinksInPath()
        let running = workspace.runningApplications.first { $0.bundleURL?.resolvingSymlinksInPath() == resolvedURL }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false // Only the current request may take focus after an asynchronous launch.
        let app: NSRunningApplication
        if let running { app = running }
        else { app = try await workspace.openApplication(at: url, configuration: config) }

        // Catch even a switch back to the original app between two checks.
        var switchedAway = false
        let observation = app.observe(\.isActive, options: [.old, .new]) { _, change in
            if change.oldValue == true && change.newValue == false { switchedAway = true }
        }
        defer { observation.invalidate() }
        func checkTarget() throws {
            try Task.checkCancellation()
            let front = workspace.frontmostApplication
            if switchedAway || app.isTerminated || (front != nil && front != source && front != app) {
                throw CancellationError()
            }
        }

        try checkTarget()
        if app.isHidden { app.unhide() }
        app.activate(options: [])
        let trusted = ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1" ? AXIsProcessTrusted() :
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        let application = trusted ? AXUIElementCreateApplication(app.processIdentifier) : nil
        if let application { AXUIElementSetMessagingTimeout(application, 0.15) }

        // Activation, restoring from the Dock and switching Spaces can each finish
        // after the request succeeds. Yield to the main run loop between checks.
        let start = ContinuousClock.now
        let deadline = start + .milliseconds(running?.isFinishedLaunching == true ? 800 : 1500)
        let activationInterval = Duration.milliseconds(240)
        var nextActivation = start + activationInterval
        var sawWindow = false
        while true {
            try checkTarget()
            let active = workspace.frontmostApplication == app && !app.isHidden
            let now = ContinuousClock.now
            if !active && now >= nextActivation && now < deadline {
                app.activate(options: [])
                nextActivation = now + activationInterval
            }
            if active && !trusted { break }
            let window = application.flatMap(SwitchWindow.init)
            // With no geometry, still request a raise once before relying on AX focus.
            if active, let window, window.isInFront(pid: app.processIdentifier) ?? sawWindow {
                return t("已请求激活最近窗口。", "Recent window activation requested.")
            }
            try checkTarget()
            guard ContinuousClock.now < deadline else { break }
            if let window {
                sawWindow = true
                window.raise()
            }
            try await Task.sleep(for: .milliseconds(80))
        }

        if sawWindow { return t("系统限制了窗口激活，请手动切换。", "Window activation is restricted; switch manually.") }
        // An AX timeout is not an empty window list. Reopening can create a new document.
        if running != nil, let application, (AXAccess.value(application, kAXWindowsAttribute) as? [AXUIElement])?.isEmpty == true {
            try checkTarget()
            _ = try await workspace.openApplication(at: url, configuration: config)
        }
        return t("已请求激活；如无可用窗口，请在目标应用中打开窗口。", "Activation requested. Open a window in the app if none is available.")
    }
}

struct SwitchWindow {
    private let element: AXUIElement
    private let minimized: Bool
    private let focused: Bool

    init?(_ application: AXUIElement) {
        let focus = AXAccess.element(application, kAXFocusedWindowAttribute)
        guard let window = focus
            ?? AXAccess.element(application, kAXMainWindowAttribute)
            ?? AXAccess.elements(application, kAXWindowsAttribute).first else { return nil }
        AXUIElementSetMessagingTimeout(window, 0.3)
        element = window
        focused = focus != nil
        minimized = AXAccess.value(window, kAXMinimizedAttribute) as? Bool == true
    }

    func raise() {
        if minimized {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            return // Recheck focus after the Dock animation before raising.
        }
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

    func isInFront(pid: pid_t) -> Bool? {
        guard focused, !minimized else { return false }
        guard let frame = AXAccess.rect(element),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        return Self.isInFront(frame, pid: pid, windows: windows)
    }

    // WindowServer lists all displays front to back. AX and CG both use global Quartz points.
    static func isInFront(_ target: CGRect, pid: pid_t, windows: [[String: Any]]) -> Bool {
        for info in windows {
            guard info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let owner = info[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  !frame.intersection(target).isEmpty else { continue }
            return owner == pid && WindowLayout.close(frame, target)
        }
        return false
    }
}
