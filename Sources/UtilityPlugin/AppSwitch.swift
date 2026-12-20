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
        let screens = NSScreen.screens.compactMap { screen -> CGRect? in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return CGDisplayBounds(id.uint32Value)
        }
        // Default activation only brings the main and key windows forward.
        let options: NSApplication.ActivationOptions = screens.count > 1 ? [.activateAllWindows] : []
        app.activate(options: options)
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
                app.activate(options: options)
                nextActivation = now + activationInterval
            }
            if active && !trusted { break }
            let window = application.flatMap(SwitchWindow.init)
            let visibility = active ? window?.visibility(pid: app.processIdentifier, screens: screens) : nil
            // With no geometry, still request a raise once before relying on AX focus.
            if let visibility, visibility.covered.isEmpty, visibility.recentInFront ?? sawWindow {
                return t("已请求激活最近窗口。", "Recent window activation requested.")
            }
            try checkTarget()
            guard ContinuousClock.now < deadline else { break }
            if let window, let application {
                sawWindow = true
                if let covered = visibility?.covered, !covered.isEmpty {
                    try window.raiseSiblings(covered, in: application, deadline: deadline, checkTarget: checkTarget)
                    try checkTarget()
                }
                // Raise the original key window last so typing stays on the same display.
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

    func raiseSiblings(_ frames: [CGRect], in application: AXUIElement, deadline: ContinuousClock.Instant,
                       checkTarget: () throws -> Void) throws {
        var pending = frames
        for sibling in AXAccess.elements(application, kAXWindowsAttribute) {
            guard !pending.isEmpty, ContinuousClock.now < deadline else { break }
            guard !CFEqual(sibling, element) else { continue }
            AXUIElementSetMessagingTimeout(sibling, 0.15)
            guard let frame = AXAccess.rect(sibling),
                  let index = pending.firstIndex(where: { WindowLayout.close($0, frame) }),
                  AXAccess.value(sibling, kAXMinimizedAttribute) as? Bool != true else { continue }
            try checkTarget()
            guard ContinuousClock.now < deadline else { break }
            AXUIElementPerformAction(sibling, kAXRaiseAction as CFString)
            pending.remove(at: index)
        }
    }

    func visibility(pid: pid_t, screens: [CGRect]) -> (recentInFront: Bool?, covered: [CGRect]) {
        guard focused, !minimized else { return (false, []) }
        guard let frame = AXAccess.rect(element),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return (nil, []) }
        return (Self.isInFront(frame, pid: pid, windows: windows),
                Self.coveredSiblings(of: frame, pid: pid, windows: windows, screens: screens))
    }

    private static func normalWindow(_ info: [String: Any]) -> (pid_t, CGRect)? {
        guard info[kCGWindowLayer as String] as? Int == 0,
              (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              let owner = info[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { return nil }
        return (owner, frame)
    }

    // WindowServer lists all displays front to back. AX and CG both use global Quartz points.
    static func isInFront(_ target: CGRect, pid: pid_t, windows: [[String: Any]]) -> Bool {
        for info in windows {
            guard let (owner, frame) = normalWindow(info), !frame.intersection(target).isEmpty else { continue }
            return owner == pid && WindowLayout.close(frame, target)
        }
        return false
    }

    // Only consider the topmost on-screen window of this app per other display.
    // AX alone also lists minimized windows and windows belonging to other Spaces.
    static func coveredSiblings(of target: CGRect, pid: pid_t, windows: [[String: Any]], screens: [CGRect]) -> [CGRect] {
        guard screens.count > 1 else { return [] }
        func display(_ frame: CGRect) -> Int? {
            var best: Int?, area: CGFloat = 0
            for (index, screen) in screens.enumerated() {
                let overlap = frame.intersection(screen)
                if overlap.width * overlap.height > area {
                    area = overlap.width * overlap.height
                    best = index
                }
            }
            return best
        }
        guard let recentDisplay = display(target) else { return [] }
        var seen: Set<Int> = [recentDisplay]
        var covers: [CGRect] = [], covered: [CGRect] = []
        for info in windows {
            guard let (owner, frame) = normalWindow(info) else { continue }
            if owner != pid { covers.append(frame); continue }
            guard let index = display(frame), seen.insert(index).inserted else { continue }
            let portion = frame.intersection(screens[index])
            if covers.contains(where: { !$0.intersection(portion).isEmpty }) { covered.append(frame) }
            if seen.count == screens.count { break }
        }
        return covered
    }
}
