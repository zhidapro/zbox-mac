import AppKit
import ApplicationServices
import ToolboxCore

enum LayoutError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

enum AXAccess {
    static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?; guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }; return value
    }
    static func element(_ parent: AXUIElement, _ key: String) -> AXUIElement? {
        guard let value = value(parent, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    static func elements(_ parent: AXUIElement, _ key: String) -> [AXUIElement] { value(parent, key) as? [AXUIElement] ?? [] }
    static func rect(_ window: AXUIElement) -> CGRect? {
        guard let position = value(window, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = value(window, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
}

final class WindowArranger {
    struct History {
        let window: AXUIElement
        var original: CGRect
        var last: CGRect
        var layout: String?
        var originalDisplay: UInt32
    }
    private(set) var histories: [History] = []
    @MainActor func perform(_ action: String, app: NSRunningApplication, permitted: () -> Bool) async throws -> String? {
        guard OfficialTools.layouts.contains(action) else { throw LayoutError.message("未知排列动作 / Unknown layout") }
        let pid = app.processIdentifier
        guard pid > 0, pid != getpid(), !app.isTerminated else {
            throw LayoutError.message("没有可操作的原应用窗口，请从目标应用使用快捷键。 / No target app. Use a shortcut from the target window.")
        }
        guard permitted(), AXIsProcessTrusted() else { throw CancellationError() }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.2)
        guard let window = try await targetWindow(in: application, permitted: permitted) else {
            throw LayoutError.message("目标应用没有可排列的窗口。 / No accessible target window.")
        }
        return try await perform(action, window: window, permitted: permitted)
    }
    @MainActor private func targetWindow(in application: AXUIElement, permitted: () -> Bool) async throws -> AXUIElement? {
        func available(_ window: AXUIElement) -> Bool {
            guard AXAccess.value(window, kAXMinimizedAttribute) as? Bool != true,
                  let rect = AXAccess.rect(window) else { return false }
            return rect.width > 0 && rect.height > 0
        }
        // App/window transitions can briefly expose neither focus nor a window list.
        // Retry only the requested app; never fall back to another app's window.
        let deadline = ProcessInfo.processInfo.systemUptime + 0.5
        repeat {
            guard permitted() else { throw CancellationError() }
            for key in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
                if let window = AXAccess.element(application, key), available(window) { return window }
            }
            if let window = AXAccess.elements(application, kAXWindowsAttribute).first(where: available) { return window }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            try await Task.sleep(for: .milliseconds(50))
        } while true
    }
    // Hover menus retain the exact window, including unfocused windows of the same app.
    @MainActor func perform(_ action: String, window: AXUIElement, permitted: () -> Bool) async throws -> String? {
        guard permitted() else { throw CancellationError() }
        guard OfficialTools.layouts.contains(action), AXIsProcessTrusted(), let current = AXAccess.rect(window) else {
            throw LayoutError.message("窗口不可用或辅助功能权限已撤销。 / Window unavailable or Accessibility permission revoked.")
        }
        guard (AXAccess.value(window, "AXFullScreen") as? Bool) != true else {
            throw LayoutError.message("请先退出目标窗口的系统全屏。 / Exit system full screen first.")
        }
        let height: CGFloat = NSScreen.screens.first?.frame.maxY ?? 0
        var screens: [CGRect] = []
        for screen in NSScreen.screens {
            let r = screen.visibleFrame
            let y: CGFloat = height - r.maxY
            screens.append(CGRect(x: r.minX, y: y, width: r.width, height: r.height))
        }
        screens.sort { a, b in
            if a.minX == b.minX { return a.minY < b.minY }
            return a.minX < b.minX
        }
        guard !screens.isEmpty else { throw LayoutError.message("显示器不可用 / Display unavailable") }
        // A spanning window belongs to the display with the largest intersection.
        let index = screens.indices.max { a, b in
            func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
            return area(screens[a].intersection(current)) < area(screens[b].intersection(current))
        }!
        // Do not message unrelated apps to prune history on the shortcut path.
        // Keep at most 100 recently used AX references instead.
        let display = NSScreen.screens.first { screen in
            let r = screen.visibleFrame
            return screens[index] == CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
        }?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let entry = histories.firstIndex { CFEqual($0.window, window) }
        var history = entry.map { histories[$0] } ?? History(window: window, original: current, last: current, originalDisplay: display?.uint32Value ?? 0)
        if !WindowLayout.close(current, history.last) { history = History(window: window, original: current, last: current, originalDisplay: display?.uint32Value ?? 0) }
        var target = current
        if action == "restore" {
            guard let entry else { throw LayoutError.message("当前窗口没有可恢复的排列记录。 / No layout to restore.") }
            guard WindowLayout.close(current, histories[entry].last) else {
                histories.remove(at: entry); throw LayoutError.message("窗口已手动移动，恢复基准已重置。 / Window moved manually; restore baseline reset.")
            }
            target = history.original
            guard NSScreen.screens.contains(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == history.originalDisplay }) else {
                throw LayoutError.message("原显示器已断开，无法恢复。 / Original display disconnected.")
            }
        } else if action == "previous" || action == "next" {
            guard screens.count > 1 else { throw LayoutError.message("当前只有一台显示器。 / Only one display is connected.") }
            let next = (index + (action == "next" ? 1 : screens.count - 1)) % screens.count
            if let layout = history.layout, layout != "center" { target = WindowLayout.frame(layout, current: current, work: screens[next]) }
            else { target = WindowLayout.move(current, from: screens[index], to: screens[next]) }
        } else { target = WindowLayout.frame(action, current: current, work: screens[index]); history.layout = action }
        let crossing = action == "previous" || action == "next"
        var position = target.origin, size = target.size
        let positionValue = AXValueCreate(.cgPoint, &position)!, sizeValue = AXValueCreate(.cgSize, &size)!
        // Moving a fixed-size window must not require a writable AXSize.
        let needsResize = target.size != current.size
        if needsResize && !crossing {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
        let move = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
        if needsResize {
            // Some apps constrain the first resize until the window has moved.
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
        // AX setters may return before the app has applied the new frame.
        for _ in 0..<10 {
            if let actual = AXAccess.rect(window), WindowLayout.close(actual, target) { break }
            try await Task.sleep(for: .milliseconds(20))
            guard permitted() else { throw CancellationError() }
        }
        guard let actual = AXAccess.rect(window) else { throw LayoutError.message("目标窗口已关闭。 / Target window closed.") }
        let destination = screens.first { $0.contains(CGPoint(x: target.midX, y: target.midY)) }
        let movedAcross = crossing && move == .success && destination?.contains(CGPoint(x: actual.midX, y: actual.midY)) == true
        let applied = WindowLayout.close(actual, target) || movedAcross
        if !applied {
            guard !WindowLayout.close(actual, current) else { return nil }
            // A constrained window can still move partway. Keep it restorable.
            history.layout = nil
        }
        history.last = actual
        if let entry { histories.remove(at: entry) }
        histories.append(history)
        if histories.count > 100 { histories.removeFirst(histories.count - 100) }
        guard applied else { return nil }
        if action == "restore", let entry = histories.firstIndex(where: { CFEqual($0.window, window) }) { histories.remove(at: entry) }
        return "排列已完成 / Layout applied"
    }
}
