import AppKit
import ApplicationServices
import ToolboxCore

struct PasteTarget {
    let pid: pid_t
    let window: AXUIElement?
    let windowID: CGWindowID?
    let input: AXUIElement?
    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }; return result
    }
    static func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(parent, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    static func capture(pid: pid_t? = nil, trackInput: Bool = false) -> PasteTarget? {
        guard let app = pid.flatMap({ NSRunningApplication(processIdentifier: $0) }) ?? NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid(), !(app.bundleIdentifier?.hasPrefix("com.zhida.prototype.") ?? false),
              AXIsProcessTrusted() else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        let window = element(axApp, kAXFocusedWindowAttribute)
        let field = element(axApp, kAXFocusedUIElementAttribute)
        if let field, (attribute(field, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole { return nil }
        // Some editors expose only the outer window. Track field identity when AX exposes an editable input.
        let input = trackInput ? field.flatMap { element in
            let role = attribute(element, kAXRoleAttribute) as? String
            return role == kAXTextFieldRole || role == kAXTextAreaRole || attribute(element, kAXSelectedTextRangeAttribute) != nil ? element : nil
        } : nil
        return PasteTarget(pid: app.processIdentifier, window: window, windowID: frontWindowID(pid: app.processIdentifier), input: input)
    }
    static func frontWindowID(pid: pid_t) -> CGWindowID? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.first { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
            && ($0[kCGWindowLayer as String] as? Int) == 0 }?[kCGWindowNumber as String] as? CGWindowID
    }
    func hasOriginalWindow(in app: AXUIElement) -> Bool {
        if let window, let current = Self.element(app, kAXFocusedWindowAttribute), CFEqual(window, current) { return true }
        // Electron and custom-rendered windows may omit AXWindow or recreate its object.
        if let windowID { return Self.frontWindowID(pid: pid) == windowID }
        return false
    }
}

extension HostApp {
    var pasteAccessibilityGranted: Bool { !(testing != nil && testingAccessibilityDenied) && AXIsProcessTrusted() }
    func pasteToTarget(_ id: String) {
        func result(_ text: String, failed: Bool, code: String = "") {
            lastStatus = text
            runtime.runs[id]?.send(Message("paste.result", ["status": text, "failed": String(failed), "code": code]))
        }
        func unavailable(_ zh: String, _ en: String, clipboardMessage: String? = nil) {
            if id == "official.reply" {
                let english = context["language"] == "en"
                result(english ? en + " Switch to your input field and press ⌘V to paste." : zh + "请切回输入框，按 ⌘V 手动粘贴。", failed: true)
            } else if let clipboardMessage { result(clipboardMessage, failed: true) }
        }
        guard let run = runtime.runs[id] else { return }
        func checkPermission() -> Bool {
            guard runtime.permits(run, id: id, capability: "target.paste"), pasteAccessibilityGranted else {
                pasteTargets[id] = nil
                result(context["language"] == "en"
                    ? "Allow ZBox in System Settings → Privacy & Security → Accessibility to paste into another app. Content has been copied; you can paste it manually."
                    : "粘贴到其他应用需要辅助功能权限。请在「系统设置 → 隐私与安全性 → 辅助功能」中允许 ZBox。内容已复制，你也可以手动粘贴。", failed: true, code: "accessibility_denied")
                return false
            }
            return true
        }
        guard checkPermission() else { return }
        guard let target = pasteTargets.removeValue(forKey: id),
              let app = NSRunningApplication(processIdentifier: target.pid), !app.isTerminated else {
            unavailable("原窗口不可用。", "Target unavailable.", clipboardMessage: "原窗口不可用或缺少辅助功能权限；内容已复制，请手动粘贴。 / Target unavailable or Accessibility denied. Content copied; paste manually."); return
        }
        app.unhide()
        if let run = runtime.runs[id], let source = NSRunningApplication(processIdentifier: run.process.processIdentifier) {
            app.activate(from: source, options: [])
        } else { app.activate(options: []) }
        if let window = target.window { AXUIElementPerformAction(window, kAXRaiseAction as CFString) }
        // Activation is asynchronous; a fixed delay plus strict AX field identity rejects
        // applications that expose their editor lazily (including Electron web content).
        func attempt(_ remaining: Int) {
            guard checkPermission() else { return }
            let axApp = AXUIElementCreateApplication(target.pid)
            guard !app.isTerminated else {
                unavailable("原应用已退出。", "Target app quit.", clipboardMessage: "原应用已退出；内容已复制，请手动粘贴。 / Target app quit. Content copied; paste manually."); return
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
                  target.hasOriginalWindow(in: axApp) else {
                if remaining > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { attempt(remaining - 1) }; return }
                unavailable("原窗口未能恢复。", "Could not restore the target window.", clipboardMessage: "原窗口未能恢复；内容已复制，请手动粘贴。 / Could not restore target window. Content copied; paste manually."); return
            }
            let field = PasteTarget.element(axApp, kAXFocusedUIElementAttribute)
            if let original = target.input, field.map({ CFEqual(original, $0) }) != true {
                unavailable("原输入框的焦点已改变。", "Input focus changed."); return
            }
            if let field, PasteTarget.attribute(field, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole {
                unavailable("安全输入框不可回填。", "Cannot paste into a secure field.", clipboardMessage: "安全输入框不可回填。 / Cannot paste into a secure field."); return
            }
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false) else {
                unavailable("无法发送粘贴按键。", "Could not send the paste shortcut."); return
            }
            down.flags = .maskCommand; up.flags = .maskCommand
            down.postToPid(target.pid); up.postToPid(target.pid)
            result("内容已复制，已向原窗口请求一次粘贴；请确认结果并手动发送。 / Copied; paste requested once. Check the result and send manually.", failed: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { attempt(10) }
    }
}
