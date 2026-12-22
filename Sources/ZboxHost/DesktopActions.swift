import AppKit
import ApplicationServices
import ToolboxCore
import ToolboxUI

/// Binds each host action to the live, verified light app. There is no general AX bridge.
final class DesktopActions {
    private unowned let host: HostApp
    private var panels: [String: DesktopPanel] = [:]
    private let legacyMenu = LegacyDesktopMenu()
    private weak var layoutRun: PluginRun?
    private weak var switchRun: PluginRun?
    private var layoutTask: Task<Void, Never>?
    private var switchTask: Task<Void, Never>?
    private var permissionTimer: Timer?
    private var prompting = false
    private var language: String?
    private(set) var arranger = WindowArranger()
    private lazy var hover = LayoutHover(app: self)
    private static let layout = "official.layout"
    private static let appSwitch = "official.switch"

    init(host: HostApp) { self.host = host }

    deinit {
        permissionTimer?.invalidate()
        switchTask?.cancel()
        layoutTask?.cancel()
    }

    /// Older releases performed AX work as soon as they received layout/activate. Their
    /// configure handler also started a second hover monitor from settings.json.
    static func legacy(_ manifest: Manifest) -> Bool {
        let firstHostManaged: [Int]
        switch manifest.id {
        case layout: firstHostManaged = [3, 4, 19]
        case appSwitch: firstHostManaged = [3, 4, 17]
        default: return false
        }
        guard let version = manifest.version.flatMap(PluginCompatibility.version) else { return true }
        return version.lexicographicallyPrecedes(firstHostManaged)
    }

    static func configurationRoot(_ manifest: Manifest, business: URL, session: URL) -> URL {
        manifest.id == layout && legacy(manifest) ? session : business
    }

    var accessibilityGranted: Bool { host.pasteAccessibilityGranted }
    func t(_ zh: String, _ en: String) -> String { host.context["language"] == "en" ? en : zh }

    private func permits(_ run: PluginRun, _ id: String) -> Bool {
        guard host.runtime != nil, !host.runtime.stoppingForExit, run.ready else { return false }
        switch id {
        case Self.layout: return host.runtime.permits(run, id: id, capability: "window.arrange")
        case Self.appSwitch: return host.runtime.permits(run, id: id, capability: "app.activate")
        default: return false
        }
    }

    func languageChanged() {
        let next = host.context["language"]
        if language != nil, language != next { hover.dismiss() }
        language = next
    }

    func synchronize() {
        guard let runtime = host.runtime else { return }
        let nextSwitch = runtime.runs[Self.appSwitch].flatMap { permits($0, Self.appSwitch) ? $0 : nil }
        if nextSwitch == nil || nextSwitch !== switchRun {
            switchTask?.cancel()
            switchTask = nil
            switchRun = nextSwitch
            panels[Self.appSwitch] = nil
        }
        let nextLayout = runtime.runs[Self.layout].flatMap { permits($0, Self.layout) ? $0 : nil }
        if nextLayout == nil || nextLayout !== layoutRun {
            layoutTask?.cancel()
            layoutTask = nil
            hover.stop()
            arranger = WindowArranger()
            layoutRun = nextLayout
            panels[Self.layout] = nil
        }
        guard nextLayout != nil,
              (try? PluginSettingsFile(root: runtime.businessRoot(Self.layout)).values["hoverEnabled"]) == "true" else {
            permissionTimer?.invalidate()
            permissionTimer = nil
            hover.stop()
            return
        }
        // Keep only the permission check while access is denied or revoked.
        if permissionTimer == nil {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.refreshHoverPermission()
            }
        }
        refreshHoverPermission()
    }

    var hoverPermitted: Bool {
        guard permissionTimer != nil, let layoutRun else { return false }
        return permits(layoutRun, Self.layout)
    }

    private func refreshHoverPermission() {
        guard hoverPermitted else { synchronize(); return }
        if accessibilityGranted { hover.start() }
        else { hover.stop() }
    }

    func hoverUsage(open: Bool) {
        guard layoutRun?.windowPresented != true else { return }
        guard let runtime = host.runtime else { return }
        runtime.recordUsage {
            if open { try $0.opened(Self.layout, name: runtime.names[Self.layout] ?? Self.layout) }
            else { try $0.closed(Self.layout) }
        }
    }

    /// Called only from the enable toggle or an explicit layout action. Restoring preferences is silent.
    func requestLayoutAccess() {
        guard let run = host.runtime?.runs[Self.layout], host.testing == nil, !accessibilityGranted, !prompting else { return }
        if !run.ready {
            run.send(Message("inspect")) { [weak self, weak run] result in
                guard let self, result.action == "metrics", run === layoutRun, hoverPermitted else { return }
                requestLayoutAccess()
            }
            return
        }
        guard permits(run, Self.layout) else { return }
        prompting = true
        RunLoop.main.perform { [weak self, weak run] in
            guard let self else { return }
            defer { prompting = false }
            guard let run, permits(run, Self.layout), !accessibilityGranted else { return }
            let open = presentReminder(
                title: t("桌面排列需要辅助功能权限", "Window layout needs Accessibility"),
                message: t("请在系统设置中允许 ZBox 控制窗口的位置和大小。未授权时，排列快捷键和绿色按钮菜单不可用。",
                           "Allow ZBox to move and resize windows in System Settings. Layout shortcuts and the green button menu are unavailable without access."),
                primary: t("返回", "Back"), secondary: t("打开系统设置", "Open System Settings"))
            guard open, permits(run, Self.layout), !accessibilityGranted else { return }
            if let url = SystemPermission.accessibility.settingsURL { NSWorkspace.shared.open(url) }
        }
    }

    /// Host shortcuts supply their own arguments. A response can acknowledge the invocation
    /// but cannot replace the target or cause a second operation.
    func invoke(_ run: PluginRun, id: String, action: String, values: [String: String], reply: @escaping (Message) -> Void) -> Bool {
        guard id == Self.layout || id == Self.appSwitch else { return false }
        if action == "utility.test", host.testing != nil,
           (id == Self.layout && values["operation"] == "hover.inspect" ||
            id == Self.appSwitch && values["operation"] == "ax.inspect") {
            run.send(Message("inspect")) { [weak self, weak run] response in
                guard response.action == "metrics", let self, let run, permits(run, id) else { reply(Message("error")); return }
                if id == Self.appSwitch { reply(inspectForTesting(values)) }
                else { reply(Message("hover", (try? hover.inspectForTesting()) ?? [:])) }
            }
            return true
        }
        let front = NSWorkspace.shared.frontmostApplication
        let legacy = host.runtime?.manifests[id].map(Self.legacy) == true
        if action == "open" {
            let target = values["targetPID"].flatMap { pid_t($0) }.flatMap { NSRunningApplication(processIdentifier: $0) }
            let panel = DesktopPanel(target: target ?? front)
            if legacy {
                run.send(Message("inspect")) { [weak self, weak run] response in
                    guard response.action == "metrics" else { reply(response); return }
                    RunLoop.main.perform {
                        guard let self, let run, self.permits(run, id),
                              let selected = self.legacyMenu.select(id, paths: self.host.preferences.appPaths ?? [:], translate: self.t),
                              self.permits(run, id) else { reply(Message("cancelled")); return }
                        self.perform(run, id: id, value: selected, source: panel.target, reply: reply)
                    }
                }
                return true
            }
            var parameters = values
            parameters["panel"] = panel.token
            run.send(Message(action, parameters)) { [weak self, weak run] result in
                if let self, let run, permits(run, id), result.action == "opened" { panels[id] = panel }
                reply(result)
            }
            return true
        }
        let value: String
        let source: NSRunningApplication?
        switch (id, action) {
        case (Self.layout, "layout"):
            guard let layout = values["action"], OfficialTools.layouts.contains(layout),
                  let pid = pid_t(values["targetPID"] ?? ""), pid > 0,
                  host.testing != nil || pid == front?.processIdentifier else {
                reply(Message("error", ["code": "invalid_layout"]))
                return true
            }
            value = layout
            source = NSRunningApplication(processIdentifier: pid)
        case (Self.appSwitch, "activate"):
            guard let path = values["path"], host.testing != nil || host.preferences.appPaths?.values.contains(path) == true else {
                reply(Message("error", ["code": "invalid_app"]))
                return true
            }
            value = path
            source = front
        case (_, "layout"), (_, "activate"):
            reply(Message("error", ["code": "invalid_action"]))
            return true
        default: return false
        }
        let request = legacy ? Message("inspect") : Message(action, values)
        run.send(request) { [weak self, weak run] result in
            guard result.action == (legacy ? "metrics" : "desktop.prepared") else { reply(result); return }
            guard let self, let run, permits(run, id), host.testing != nil || NSWorkspace.shared.frontmostApplication == front else {
                reply(Message("cancelled"))
                return
            }
            perform(run, id: id, value: value, source: source, reply: reply)
        }
        return true
    }

    func receive(_ id: String, message: Message) {
        guard id == Self.layout || id == Self.appSwitch else { return }
        switch message.action {
        case "ready": synchronize()
        case "usage.closed": panels[id] = nil
        case "desktop.request":
            guard let run = host.runtime.runs[id], permits(run, id), run.windowPresented,
                  let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == run.process.processIdentifier,
                  let panel = panels[id], let value = panel.selection(message, id: id, appPaths: host.preferences.appPaths ?? [:]) else { return }
            perform(run, id: id, value: value, source: id == Self.layout ? panel.target : front) { _ in }
        default: break
        }
    }

    private func perform(_ run: PluginRun, id: String, value: String, source: NSRunningApplication?, reply: @escaping (Message) -> Void) {
        let permitted = { [weak self, weak run] in
            guard let self, let run else { return false }
            return !Task.isCancelled && permits(run, id)
        }
        let finish: (Message) -> Void = { [weak self, weak run] result in
            guard let self, let run, permitted() else { reply(Message("cancelled")); return }
            if result.action == "arranged" || result.action == "activated" {
                host.runtime.recordUsage { try $0.performed(id, name: self.host.runtime.names[id] ?? id) }
            }
            if let status = result.values["status"] ?? result.values["code"],
               host.runtime.manifests[id].map(Self.legacy) == false {
                run.send(Message("desktop.result", ["status": status]))
            }
            reply(result)
        }
        if id == Self.layout {
            guard let source, !source.isTerminated, source.processIdentifier != getpid() else {
                finish(Message("error", ["code": t("没有可操作的窗口。", "No target window.")]))
                return
            }
            guard accessibilityGranted else {
                requestLayoutAccess()
                finish(Message("cancelled", ["status": t("请在系统设置中为 ZBox 开启辅助功能权限。", "Allow Accessibility for ZBox in System Settings.")]))
                return
            }
            arrange { [weak self] in
                guard let self else { return }
                do {
                    let status = try await arranger.perform(value, app: source) {
                        permitted() && !source.isTerminated && self.accessibilityGranted
                    }
                    finish(status.map { Message("arranged", ["status": $0]) } ?? Message("ok"))
                } catch is CancellationError { finish(Message("cancelled")) }
                catch { finish(Message("error", ["code": error.localizedDescription])) }
            }
        } else {
            switchTask?.cancel()
            let url = URL(fileURLWithPath: value)
            guard url.pathExtension == "app", FileManager.default.fileExists(atPath: value) else {
                finish(Message("error", ["code": t("应用已移除，请在设置中重新关联。", "App missing. Relink it in settings.")]))
                return
            }
            switchTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let status = try await switchToApp(at: url, from: source, permitted: permitted)
                    finish(Message("activated", ["status": status]))
                } catch is CancellationError { finish(Message("cancelled")) }
                catch { finish(Message("error", ["code": t("应用启动失败", "Could not launch app")])) }
            }
        }
    }

    // Each operation commits its history before the next operation can restore it.
    func arrange(_ operation: @escaping @MainActor () async -> Void) {
        let previous = layoutTask
        layoutTask = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    private func inspectForTesting(_ values: [String: String]) -> Message {
        guard ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let pid = pid_t(values["pid"] ?? ""), pid > 0 else { return Message("error") }
        guard accessibilityGranted else { return Message("accessibility", ["trusted": "false"]) }
        let ax = AXUIElementCreateApplication(pid)
        let windows = AXAccess.elements(ax, kAXWindowsAttribute)
        var raw: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &raw)
        var resultValues = ["trusted": String(accessibilityGranted), "windows": String(windows.count), "status": String(result.rawValue), "focused": String(AXAccess.element(ax, kAXFocusedWindowAttribute) != nil), "rect": windows.first.flatMap { AXAccess.rect($0) }.map { String(describing: $0) } ?? "none"]
        if let window = windows.first {
            resultValues["role"] = AXAccess.value(window, kAXRoleAttribute) as? String ?? "none"
        }
        return Message("accessibility", resultValues)
    }
}
