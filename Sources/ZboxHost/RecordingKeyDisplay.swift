import AppKit
import Carbon
import ToolboxCore
import ToolboxUI

/// The recording process only supplies its selected region and lifecycle. Keyboard
/// events stay inside the visible host overlay and never enter the plug-in channel.
@MainActor
final class RecordingKeyDisplay {
    private unowned let host: HostApp
    private weak var owner: PluginRun?
    private var pending: String?
    private var permissionCheck: Timer?
    private let id = "official.recording"
    private var keyWindow: NSPanel?
    private var keyMonitor: Any?
    private var localMonitor: Any?
    private var keyGeneration = 0

    init(host: HostApp) { self.host = host }

    private var hasAccess: Bool {
        host.pasteAccessibilityGranted && CGPreflightListenEventAccess()
    }

    private func permitted(_ run: PluginRun) -> Bool {
        !host.runtime.stoppingForExit && run.windowPresented && host.runtime.permits(run, id: id, capability: "keyboard.observe")
            && host.runtime.settingsValues(id)["keys"] == "true"
    }

    func receive(_ message: Message) {
        guard let run = host.runtime.runs[id] else { return }
        switch message.action {
        case "recording.keys.prepare":
            guard message.values.isEmpty, permitted(run), keyWindow == nil, pending == nil else {
                run.send(Message("recording.keys.access", id: message.id, ["allowed": "false"]))
                return
            }
            owner = run
            pending = message.id
            if !hasAccess, host.testing == nil {
                let en = host.context["language"] == "en"
                let ax = !host.pasteAccessibilityGranted
                let name = ax ? (en ? "Accessibility" : "辅助功能") : (en ? "Input Monitoring" : "输入监控")
                if presentReminder(title: en ? "Show keystrokes while recording" : "录屏时显示按键",
                                   message: en ? "Allow ZBox in \(name) to show keystrokes. This recording will continue without them."
                                               : "请在「\(name)」中允许 ZBox 显示按键。本次将继续录屏，不显示按键。",
                                   primary: en ? "Continue" : "继续录屏", secondary: en ? "Open Settings" : "打开系统设置"),
                   let url = (ax ? SystemPermission.accessibility : .inputMonitoring).settingsURL {
                    NSWorkspace.shared.open(url)
                }
                pending = nil
            }
            if !hasAccess { pending = nil }
            run.send(Message("recording.keys.access", id: message.id, ["allowed": String(pending != nil)]))
        case "recording.keys.started":
            guard owner === run, pending == message.id else { return }
            pending = nil
            guard hasAccess, permitted(run),
                  let region = ScreenRegion.decode(message.values, displays: NSScreen.screens.map(\.frame))
            else { stop(); return }
            startKeys(in: region)
            permissionCheck = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
        case "recording.keys.stopped", "recording.saved", "recording.error", "usage.closed":
            stop()
        default: break
        }
    }

    func reconcile() {
        guard pending != nil || keyWindow != nil else { return }
        guard let owner, permitted(owner), hasAccess else { stop(); return }
    }

    private func startKeys(in region: CGRect) {
        let panel = NSPanel(contentRect: CGRect(x: region.midX - min(150, region.width / 2), y: region.minY + 12, width: min(300, region.width), height: 44), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.level = .floating; panel.ignoresMouseEvents = true
        panel.backgroundColor = .clear; panel.isOpaque = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = Surface(NSColor.black.withAlphaComponent(0.75), radius: 10)
        let text = label("", size: 20, weight: .medium); text.textColor = .white; text.alignment = .center
        fill(text, in: surface, inset: 8); panel.contentView = surface; keyWindow = panel
        let show: (NSEvent) -> Void = { [weak self, weak panel, weak text] event in
            guard let self, self.hasAccess, !IsSecureEventInputEnabled() else {
                text?.stringValue = ""
                panel?.orderOut(nil)
                return
            }
            let flags = event.modifierFlags
            var value = flags.contains(.control) ? "⌃" : ""
            if flags.contains(.option) { value += "⌥" }; if flags.contains(.shift) { value += "⇧" }; if flags.contains(.command) { value += "⌘" }
            let names: [UInt16: String] = [36: "↵", 48: "⇥", 49: "Space", 51: "⌫", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑"]
            value += names[event.keyCode] ?? String((event.charactersIgnoringModifiers ?? "").prefix(12)).uppercased()
            text?.stringValue = value; panel?.orderFrontRegardless(); self.keyGeneration += 1
            let generation = self.keyGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self, weak panel, weak text] in
                if self?.keyGeneration == generation { panel?.orderOut(nil); text?.stringValue = "" }
            }
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: show)
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in show(event); return event }
    }
    func stop() {
        pending = nil
        owner = nil
        permissionCheck?.invalidate()
        permissionCheck = nil
        keyWindow?.close()
        keyWindow = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }; keyMonitor = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }; localMonitor = nil
        keyGeneration += 1
    }
}
