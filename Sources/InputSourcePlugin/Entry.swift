import AppKit
import Carbon
import InputSourceCore
import ToolboxCore
import ToolboxUI

@main
final class InputSourceApp: NSObject, NSApplicationDelegate {
    let channel = Channel()
    var settings: [String: String] = [:]
    var rules: [InputSourceRule] = []
    var lastError = "", loaded = false, running = false, sleeping = false, sessionActive = true
    var configurationError = false
    var suspended: Bool { sleeping || !sessionActive }
    var pending: DispatchWorkItem?
    var activation = InputSourceActivation()
    var workspaceObservers: [NSObjectProtocol] = []
    var sourceObservers: [NSObjectProtocol] = []
    var root: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"]!).deletingLastPathComponent()
    }
    static func main() {
        guard ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"] != nil else { return }
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared, delegate = InputSourceApp()
        app.delegate = delegate; app.setActivationPolicy(.prohibited); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        channel.read(onMessage: { [weak self] in self?.receive($0) }, onEnd: { [weak self] in self?.shutdown() })
        channel.send(Message("ready", processMetrics()))
    }
    func reply(_ request: Message, _ action: String = "ok", _ values: [String: String] = [:]) { channel.send(Message(action, id: request.id, values)) }
    func receive(_ request: Message) {
        if LightAppWindows.handle(request, reply: reply) { return }
        switch request.action {
        case "context": applyContext(request.values); reply(request)
        case "settings":
            let changed = !loaded || settings["rulesRevision"] != request.values["rulesRevision"]
            settings = request.values
            cancelPending()
            if changed { reloadRules() }
            reply(request)
            if running && settings["automaticSwitching"] != "true" { shutdown() }
        case "open":
            guard request.values.isEmpty else { reply(request, "error", ["code": "invalid_arguments"]); return }
            channel.send(Message("settings.open")); reply(request, "ok", ["state": "settings"])
            if !running { shutdown() }
        case "input-source.start":
            guard request.values.isEmpty else { reply(request, "error", ["code": "invalid_arguments"]); return }
            guard settings["automaticSwitching"] == "true" else { reply(request, "error", ["code": "disabled"]); shutdown(); return }
            guard loaded else { reply(request, "error", ["code": "invalid_settings", "message": "Could not read input source rules"]); shutdown(); return }
            start(); reply(request, "ok", status())
        case "input-source.status":
            guard request.values.isEmpty else { reply(request, "error", ["code": "invalid_arguments"]); return }
            reply(request, "ok", status()); if !running { shutdown() }
        case "prepareClose": reply(request, "close.prepared", ["allowed": "true"])
        case "stop": reply(request); shutdown()
        case "inspect": reply(request, "metrics", processMetrics().merging(status()) { _, new in new })
        default: reply(request, "error", ["code": "unknown_action"])
        }
    }
    func status() -> [String: String] {
        ["state": running ? (suspended ? "suspended" : "running") : "stopped", "sourceID": InputSourceCatalog.currentID() ?? "", "lastError": configurationError ? "invalid_settings" : lastError, "windows": "0"]
    }
    func reloadRules() {
        do { rules = try InputSourceStore(root: root).load(); loaded = true; configurationError = false }
        catch { configurationError = true } // Keep the last valid in-memory snapshot; never rewrite the damaged file.
    }
    func start() {
        guard !running else { return }; running = true
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.schedule() })
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.sleeping = true; self?.cancelPending() })
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.sessionActive = false; self?.cancelPending() })
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.sleeping = false; self?.schedule() })
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.sessionActive = true; self?.schedule() })
        sourceObservers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil, queue: .main) { [weak self] _ in
            // A changed source list invalidates a queued switch; next app activation uses a fresh catalog.
            self?.cancelPending()
        })
        sourceObservers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { [weak self] _ in
            // A source change while an activation is pending takes precedence. Never force it back.
            self?.cancelPending()
        })
        schedule()
    }
    func cancelPending() { pending?.cancel(); pending = nil; activation.invalidate() }
    func schedule() {
        cancelPending()
        guard running, !suspended, let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier else { return }
        let pid = app.processIdentifier, token = activation.begin()
        let work = DispatchWorkItem { [weak self] in
            guard let self, running, !suspended, activation.accepts(token),
                  let current = NSWorkspace.shared.frontmostApplication, current.processIdentifier == pid, current.bundleIdentifier == bundleID else { return }
            pending = nil
            let decision = InputSourceDecision.resolve(bundleID: bundleID, rules: rules, defaultID: settings["defaultInputSourceID"] ?? "", availableIDs: Set(InputSourceCatalog.available().map(\.id)))
            switch decision {
            case .keep: lastError = ""
            case .unavailable: lastError = "source_unavailable"
            case .select(let id):
                if InputSourceCatalog.currentID() != id {
                    let switched = InputSourceCatalog.select(id: id)
                    lastError = switched ? "" : "selection_failed"
                    if switched { channel.send(Message("usage.performed")) }
                }
                else { lastError = "" }
            }
        }
        pending = work; DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(80), execute: work)
    }
    func shutdown() { stop(); NSApp.terminate(nil) }
    func stop() {
        running = false; cancelPending()
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }; workspaceObservers.removeAll()
        sourceObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }; sourceObservers.removeAll()
    }
    func applicationWillTerminate(_ notification: Notification) { stop() }
}
