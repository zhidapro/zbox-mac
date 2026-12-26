import AppKit
import ServiceManagement
import ToolboxCore
import ToolboxUI
import ApplicationServices

struct Preferences: Codable {
    var background = true
    var menuBar = true
    var automaticUpdateChecks: Bool? = true
    var lastAutomaticUpdateCheck: Date?
    var floatingLauncher: Bool? = false
    var showHomeShortcuts: Bool? = true
    var theme = "system"
    var language = "auto"
    var order = HostTools.defaultOrder + ["dev.native", "dev.web"]
    var appPaths: [String: String]?
    var jsonIndent: String?
    var translatorShortcutDefaultsApplied: Bool? = true
    var shortcuts: [String: Binding] = [
        "host": Binding(code: 49, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ Space"),
        "official.screenshot": Binding(code: 0, flags: NSEvent.ModifierFlags([.command, .control]).rawValue, display: "⌃ ⌘ A"),
        "official.pin": Binding(code: 35, flags: NSEvent.ModifierFlags([.command, .control]).rawValue, display: "⌃ ⌘ P"),
        "official.recording": Binding(code: 9, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ V"),
        "official.clipboard": Binding(code: 7, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ X"),
        "official.colorpicker": Binding(code: 8, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ C"),
        "official.json": Binding(code: 38, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ J"),
        "official.diff": Binding(code: 2, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ D"),
        "official.translator": Binding(code: 17, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ T"),
        "official.capture-pin": Binding(code: 35, flags: NSEvent.ModifierFlags.option.rawValue, display: "⌥ P"),
        "official.layout:center": Binding(code: 8, flags: NSEvent.ModifierFlags([.control, .option]).rawValue, display: "⌃ ⌥ C"),
        "official.layout:maximize": Binding(code: 46, flags: NSEvent.ModifierFlags([.control, .option]).rawValue, display: "⌃ ⌥ M"),
        "official.layout:top": Binding(code: 32, flags: NSEvent.ModifierFlags([.control, .option]).rawValue, display: "⌃ ⌥ U"),
        "official.layout:bottom": Binding(code: 2, flags: NSEvent.ModifierFlags([.control, .option]).rawValue, display: "⌃ ⌥ D"),
        "official.layout:left": Binding(code: 37, flags: NSEvent.ModifierFlags([.control, .option]).rawValue, display: "⌃ ⌥ L"),
        "official.layout:right": Binding(code: 15, flags: NSEvent.ModifierFlags([.control, .option]).rawValue, display: "⌃ ⌥ R"),
        "official.layout:previous": Binding(code: 126, flags: NSEvent.ModifierFlags([.control, .option, .command]).rawValue, display: "⌃ ⌥ ⌘ ↑"),
        "official.layout:next": Binding(code: 125, flags: NSEvent.ModifierFlags([.control, .option, .command]).rawValue, display: "⌃ ⌥ ⌘ ↓")
    ]
    mutating func applyTranslatorShortcutDefaults() {
        guard translatorShortcutDefaultsApplied != true else { return }
        translatorShortcutDefaultsApplied = true
        let option = NSEvent.ModifierFlags.option.rawValue
        func available(_ code: UInt16) -> Bool { !shortcuts.values.contains { $0.code == code && $0.flags == option } }
        if let old = shortcuts["official.diff"], old.code == 17, old.flags == option, available(2) {
            shortcuts["official.diff"] = Binding(code: 2, flags: option, display: "⌥ D")
        }
        if shortcuts["official.translator"] == nil, available(17) {
            shortcuts["official.translator"] = Binding(code: 17, flags: option, display: "⌥ T")
        }
    }
}
struct Binding: Codable { var code: UInt16; var flags: UInt; var display: String }

private final class StatusMenuSeparator: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 12, y: floor(bounds.midY), width: max(0, bounds.width - 24), height: 1).fill()
    }
}

@main @preconcurrency @MainActor
final class HostApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    var runtime: PluginRuntime!
    private var launchWindow: NSWindow?
    private var showAfterLaunch = false
    private var terminateAfterLaunch = false
    lazy var updater = AppUpdater(host: self)
    lazy var desktopActions = DesktopActions(host: self)
    lazy var recordingKeys = RecordingKeyDisplay(host: self)
    let captureScroll = CaptureScroll()
    lazy var market = LightAppMarket(runtime: runtime)
    var pendingPackageImports: [URL] = []
    var importingPackage = false
    private var devPackage: URL? {
        let env = ProcessInfo.processInfo.environment
        guard env["TOOLBOX_DATA_ROOT"] != nil, let path = env["ZBOX_DEV_PACKAGE"], path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path)
    }
    private var authorizingPin = false
    var window: HostWindow?
    var status: NSStatusItem?
    var floatingLauncher: FloatingLauncher?
    var toolListPanel: NSPanel?
    var windowListRequest = UUID()
    var hotkeys: Hotkeys!
    var preferences = Preferences()
    var quitting = false
    var exitApproved = false
    var testing: Channel?
    var testingAccessibilityDenied = false
    var fixture: NSWindow?
    var captureStarted: [String: Double] = [:]
    var lastStatus = ""
    var shortcutNumbers: [String: UInt32] = [:]
    var shortcutFailures: [String: String] = [:]
    var captureReminderVisible = false
    var pasteTargets: [String: PasteTarget] = [:]
    var lastExternalPID: pid_t = 0
    var activationObserver: NSObjectProtocol?
    var preferencesURL: URL { runtime.dataRoot.appendingPathComponent("preferences.json") }
    var context: [String: String] {
        let language = preferences.language == "auto"
            ? (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh-CN" : "en") : preferences.language
        return ["theme": preferences.theme, "skin": "classic", "language": language, "jsonIndent": preferences.jsonIndent ?? "2"]
    }
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        // WindowPlacement owns the host window. AppKit's crash recovery can otherwise
        // block startup with a second, unrelated window restoration prompt.
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
        let app = NSApplication.shared; let delegate = HostApp(); app.delegate = delegate; app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        showAfterLaunch = !CommandLine.arguments.contains("--background")
        // Restoring a large library can outlive the first screen refresh.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, runtime == nil, showAfterLaunch, !terminateAfterLaunch else { return }
            showLaunchWindow()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try PluginRuntime(startUsageTimer: false) }
            DispatchQueue.main.async { [self] in
                launchWindow?.close(); launchWindow = nil
                if terminateAfterLaunch { NSApp.reply(toApplicationShouldTerminate: true); return }
                do { runtime = try result.get() }
                catch { exitApproved = true; showError("初始化失败：\(error.localizedDescription)"); NSApp.terminate(nil); return }
                runtime.scheduleUsageCheckpoints()
                finishLaunching()
            }
        }
    }
    private func showLaunchWindow() {
        if launchWindow == nil {
            let shell = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 360, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
            shell.isRestorable = false
            shell.isReleasedWhenClosed = false; shell.title = "ZBox"
            let indicator = NSProgressIndicator()
            indicator.style = .spinning; indicator.startAnimation(nil)
            let title = Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "正在准备轻应用…" : "Preparing light apps…"
            let content = stack([indicator, hostLabel(title)], vertical: false, spacing: 12)
            if let root = shell.contentView {
                root.addSubview(content); content.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([content.centerXAnchor.constraint(equalTo: root.centerXAnchor), content.centerYAnchor.constraint(equalTo: root.centerYAnchor)])
            }
            shell.center(); launchWindow = shell
        }
        launchWindow?.makeKeyAndOrderFront(nil)
    }
    private func finishLaunching() {
        if let data = try? Data(contentsOf: preferencesURL), let saved = try? JSONDecoder().decode(Preferences.self, from: data) { preferences = saved }
        preferences.applyTranslatorShortcutDefaults()
        for id in ["host.recent", "host.windows", "official.layout", "official.switch"] {
            preferences.shortcuts[id] = nil
        }
        synchronizePluginOrder()
        market.changed = { [weak self] in self?.window?.marketChanged() }
        if let devPackage {
            pendingPackageImports.append(devPackage)
        } else { market.refresh() }
        runtime.forceLocalClose = { [weak self] id in
            guard let self, testing == nil else { return false }
            let en = context["language"] == "en"
            let name = runtime.names[id] ?? id
            return presentReminder(title: en ? "“\(name)” is not responding" : "「\(name)」没有响应",
                                   message: en ? "Force closing may discard unsaved changes." : "强制关闭可能丢失尚未保存的内容。",
                                   primary: en ? "Keep waiting" : "继续等待", secondary: en ? "Force close" : "强制关闭")
        }
        runtime.changed = { [weak self] in self?.window?.invalidateHomeIcons(); self?.refresh() }
        runtime.processChanged = { [weak self] id in self?.refresh(processID: id) }
        runtime.usageChanged = { [weak self] in self?.window?.refreshStatistics() }
        hotkeys = Hotkeys(); updateHotkeys(); savePreferences()
        lastExternalPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != getpid(), !(app.bundleIdentifier?.hasPrefix("com.zhida.prototype.") ?? false) else { return }
            self?.lastExternalPID = app.processIdentifier
        }
        runtime.event = { [weak self] id, message in
            self?.desktopActions.receive(id, message: message)
            if id == "official.recording" { self?.recordingKeys.receive(message) }
            if message.action == "settings.open", message.values.isEmpty, self?.runtime.states[id]?.installed == true {
                self?.showWindow()
                if self?.window?.page != id { self?.window?.navigate(id) }
            }
            if message.action == "error" { self?.lastStatus = "\(id)：\(message.values["code"] ?? "异常")" }
            if let self, testing == nil, PluginRuntime.isLocal(id), runtime.manifests[id]?.runtime == "web",
               message.action == "web.session.failed" || message.action == "web.policy.failed" {
                _ = presentLocalLaunchFailure(id, message: message.values["message"] ?? "请重新打开轻应用。")
            }
            if message.action == "settings.patch", let self {
                do { try self.runtime.patchNativeSettings(id, values: message.values) }
                catch { self.runtime.runs[id]?.send(Message("settings.error", ["message": error.localizedDescription])) }
            }
            if id == "official.reply", message.action == "replies.changed", self?.window?.page == id { self?.window?.refreshReplies(reload: true) }
            if id == "official.prompt-library", message.action == "prompts.changed", self?.window?.page == id { self?.window?.refreshPromptLibraryData() }
            if message.action == "paste.request", ["official.clipboard", "official.reply"].contains(id) { self?.pasteToTarget(id) }
        }
        synchronizeClipboard()
        synchronizeLayoutHover()
        runtime.restoreBackgroundApps()
        if let data = try? Data(contentsOf: updateSessionsURL),
           let sessions = try? JSONDecoder().decode([String: Bool].self, from: data) {
            do {
                try FileManager.default.removeItem(at: updateSessionsURL)
                runtime.resumeUpdateSessions(sessions)
            } catch { showError(error.localizedDescription) }
        }
        if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1" {
            let channel = Channel(); testing = channel
            channel.read(onMessage: { [weak self] in self?.testCommand($0) }, onEnd: { [weak self] in self?.quit() })
            channel.send(Message("host.ready", processMetrics()))
        }
        updater.changed = { [weak self] in self?.window?.refreshUpdate() }
        if showAfterLaunch { showWindow() }
        processNextImport()
        if devPackage == nil, ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] != "1" {
            updater.synchronizeAutomaticChecks()
            let errorFile = runtime.dataRoot.appendingPathComponent("update-error.txt")
            if let message = try? String(contentsOf: errorFile, encoding: .utf8) {
                try? FileManager.default.removeItem(at: errorFile)
                _ = presentReminder(title: "ZBox 更新 / Update", message: message, primary: context["language"] == "en" ? "Back" : "返回")
            }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if exitApproved { return .terminateNow }
        if runtime == nil { terminateAfterLaunch = true; return .terminateLater }
        quit(); return .terminateCancel
    }
    func showWindow() {
        guard runtime != nil else { showAfterLaunch = true; showLaunchWindow(); return }
        let start = monotonicMS()
        if window == nil { window = HostWindow(host: self); window?.delegate = self }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        if window?.pendingRuntimeRender == true { window?.render() }
        window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        window?.displayIfNeeded(); lastStatus = String(format: "主窗口 %.1f ms", monotonicMS() - start)
    }
    func windowDidDeminiaturize(_ notification: Notification) {
        if window?.pendingRuntimeRender == true { window?.render() }
    }
    func windowDidResize(_ notification: Notification) {
        window?.contentView?.layoutSubtreeIfNeeded(); window?.windowHeader?.centerWindowButtons()
        DispatchQueue.main.async { [weak self] in self?.window?.windowHeader?.centerWindowButtons() }
    }
    func windowDidExitFullScreen(_ notification: Notification) { windowDidResize(notification) }
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        window = nil

    }
    func synchronizePluginOrder() {
        for id in (HostTools.defaultOrder + runtime.states.keys.sorted()) where !preferences.order.contains(id) { preferences.order.append(id) }
    }
    func refresh(processID: String? = nil) {
        let oldShortcutFailures = shortcutFailures
        synchronizePluginOrder(); updateHotkeys()
        let showingLocalDetails = processID.map { PluginRuntime.isLocal($0) && window?.page == "details:" + $0 } ?? false
        if let window, processID == nil || window.page == processID || showingLocalDetails || shortcutFailures != oldShortcutFailures {
            if window.isMiniaturized || !window.isVisible { window.pendingRuntimeRender = true }
            else { window.render() }
        }
        recordingKeys.reconcile()
        synchronizeClipboard(); synchronizeLayoutHover()
        if !quitting { runtime.restoreBackgroundApps() }
    }
    func synchronizeClipboard() {
        guard !quitting, !runtime.changingPackages.contains("official.clipboard"), runtime.states["official.clipboard"]?.installed == true, runtime.states["official.clipboard"]?.enabled == true,
              runtime.clipboardCollectionApproved, runtime.runs["official.clipboard"] == nil, runtime.launchFailures["official.clipboard"] == nil else { return }
        do { _ = try runtime.start("official.clipboard") } catch { lastStatus = "多剪切板启动失败：\(error.localizedDescription)" }
    }
    func synchronizeLayoutHover() {
        defer { desktopActions.synchronize() }
        let id = "official.layout"
        guard !quitting, !runtime.changingPackages.contains(id), runtime.states[id]?.installed == true, runtime.states[id]?.enabled == true,
              runtime.runs[id] == nil, runtime.launchFailures[id] == nil,
              let data = try? Data(contentsOf: runtime.businessRoot(id).appendingPathComponent("settings.json")),
              let settings = try? JSONDecoder().decode([String: String].self, from: data), settings["hoverEnabled"] == "true" else { return }
        do { _ = try runtime.start(id) } catch { runtime.launchFailures[id] = error.localizedDescription; lastStatus = "桌面排列启动失败：\(error.localizedDescription)" }
    }
    func savePreferences() {
        try? JSONEncoder().encode(preferences).write(to: preferencesURL, options: .atomic)
        applyContext(context); runtime.broadcast(context); synchronizeFloatingLauncher()
        desktopActions.languageChanged()
        // Finish synchronous window layout before Control Center begins hosting the item.
        RunLoop.main.perform { [weak self] in self?.setupMenu() }
    }
    func setupMenu() {
        let appMenu = NSMenu(); let root = NSMenuItem(); root.submenu = NSMenu()
        root.submenu?.addItem(withTitle: "最小化", action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m")
        root.submenu?.addItem(withTitle: "收起窗口", action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "w")
        root.submenu?.addItem(.separator())
        let quit = NSMenuItem(title: context["language"] == "en" ? "Quit ZBox" : "退出 ZBox", action: #selector(quitMenu), keyEquivalent: "q")
        quit.keyEquivalentModifierMask = .command; quit.target = self
        root.submenu?.addItem(quit)
        appMenu.addItem(root)
        let edit = NSMenuItem(); edit.submenu = NSMenu(title: "编辑")
        for (title, action, key) in [("剪切", #selector(NSText.cut(_:)), "x"), ("复制", #selector(NSText.copy(_:)), "c"), ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")] {
            edit.submenu?.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        appMenu.addItem(edit); NSApp.mainMenu = appMenu
        guard preferences.menuBar else {
            if let status { NSStatusBar.system.removeStatusItem(status); self.status = nil }
            return
        }
        // Replacing a live item can disconnect its Control Center scene mid-creation.
        if let menu = status?.menu {
            menuNeedsUpdate(menu)
            return
        }
        let menu = NSMenu(); menu.delegate = self
        menuNeedsUpdate(menu)
        var image: NSImage?
        if let glyph = Assets.image("brand/menubar-44.png") {
            let mark = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { bounds in
                NSColor.white.setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
                glyph.draw(in: bounds, from: .zero, operation: .destinationOut, fraction: 1)
                return true
            }
            mark.isTemplate = false
            image = mark
        }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = image
        status.menu = menu; self.status = status
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        menu.showsStateColumn = false
        menu.minimumWidth = 140
        let english = context["language"] == "en"
        func separateGroup() {
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.isEnabled = false
            let view = StatusMenuSeparator(frame: NSRect(x: 0, y: 0, width: 140, height: 17))
            view.autoresizingMask = [.width]
            item.view = view; menu.addItem(item)
        }
        let website = NSMenuItem(title: english ? "ZBox Website" : "ZBox官网", action: #selector(openWebsite), keyEquivalent: "")
        website.target = self; menu.addItem(website)
        separateGroup()
        let openHostTitle = english ? "Open ZBox" : "打开ZBox"
        let toolIDs = preferences.order.filter { runtime?.states[$0]?.installed == true }
        let font = menu.font ?? NSFont.menuFont(ofSize: 0)
        let titleWidth = ([openHostTitle] + toolIDs.map(quickAppName)).map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let shortcutWidth = (["host"] + toolIDs).compactMap { preferences.shortcuts[$0]?.displayTitle as NSString? }.map { $0.size(withAttributes: [.font: font]).width }.max() ?? 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: max(180, ceil(titleWidth + 32 + shortcutWidth)))]
        for (title, action) in [(openHostTitle, #selector(openHost)), (english ? "Preferences" : "偏好设置", #selector(showHostPreferences)), (english ? "Check for updates" : "检测更新", #selector(checkForUpdates))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            if action == #selector(openHost), let shortcut = preferences.shortcuts["host"]?.displayTitle, !shortcut.isEmpty {
                item.attributedTitle = NSAttributedString(string: item.title + "\t" + shortcut, attributes: [.font: font, .paragraphStyle: paragraph])
            }
            item.target = self; menu.addItem(item)
        }
        if !toolIDs.isEmpty { separateGroup() }
        for id in toolIDs {
            let item = NSMenuItem(title: quickAppName(id), action: #selector(openMenuTool(_:)), keyEquivalent: "")
            item.isEnabled = HostTools.entry(id) == .settings || runtime.states[id]?.enabled == true
            if let shortcut = preferences.shortcuts[id]?.displayTitle, !shortcut.isEmpty {
                // Show the binding without registering a second shortcut for the home-entry action.
                item.attributedTitle = NSAttributedString(string: item.title + "\t" + shortcut, attributes: [.font: font, .paragraphStyle: paragraph])
            }
            item.target = self; item.representedObject = id; menu.addItem(item)
        }
        separateGroup()
        let quit = NSMenuItem(title: english ? "Quit ZBox" : "退出ZBox", action: #selector(quitMenu), keyEquivalent: "")
        quit.target = self; menu.addItem(quit)
        // Keep the status menu text-only.
        for item in menu.items { item.image = nil }
    }
    @objc func openWebsite() { NSWorkspace.shared.open(URL(string: "https://zbox.zhida.pro")!) }
    @objc func openHost() { showWindow() }
    // Avoid openSettings: AppKit infers a gear image for that selector even after image = nil.
    @objc func showHostPreferences() { showWindow(); window?.navigate("general") }
    @objc func checkForUpdates() { showWindow(); window?.navigate("about"); updater.check(manual: true) }
    @objc func openMenuTool(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        launchHomeTool(id)
    }
    @objc func pinClipboard() { invoke("official.pin", action: "pin.clipboard") }
    @objc func pinFile() { invoke("official.pin", action: "pin.file") }
    @objc func togglePins() { runtime.runs["official.pin"]?.send(Message("pin.toggle")) }
    @objc func quitMenu() { quit() }
    func updateHotkeys() {
        guard hotkeys != nil, devPackage == nil else { return }
        for id in Set(preferences.shortcuts.keys).union(shortcutNumbers.keys) {
            let number = shortcutNumber(id)
            let plugin = id.components(separatedBy: ":")[0]
            guard preferences.shortcuts[id] != nil, id == "host" || runtime.states[plugin]?.enabled == true && runtime.states[plugin]?.installed == true else { hotkeys.unbind(number); shortcutFailures[id] = nil; continue }
            // Re-register only when a binding actually changes; existing valid registrations stay live.
            if hotkeys.refs[number] != nil { continue }
            guard let binding = preferences.shortcuts[id] else { continue }
            let success = hotkeys.bind(id: number, code: UInt32(binding.code), flags: NSEvent.ModifierFlags(rawValue: binding.flags)) { [weak self] in
                self?.performShortcut(id)
            }
            if !success { lastStatus = "快捷键 \(binding.display) 注册失败，请在设置中修改。"; shortcutFailures[id] = lastStatus }
            else { shortcutFailures[id] = nil }
        }
    }
    func shortcutNumber(_ id: String) -> UInt32 {
        if let number = shortcutNumbers[id] { return number }
        let number = UInt32(shortcutNumbers.count + 1); shortcutNumbers[id] = number; return number
    }
    func performShortcut(_ id: String) {
        if id == "host" { showWindow() }
        else if id == "official.screenshot" { capture() }
        else if id == "official.pin" { pinClipboard() }
        else if id.hasPrefix("official.switch:"), let path = preferences.appPaths?[id] { invoke("official.switch", action: "activate", values: ["path": path]) }
        else if id.hasPrefix("official.recorder:") { invokeRecorderAction(String(id.dropFirst("official.recorder:".count))) }
        else if id.hasPrefix("official.layout:") {
            let action = String(id.dropFirst("official.layout:".count))
            invoke("official.layout", action: "layout", values: ["action": action, "targetPID": String(layoutTargetPID)])
        }
        else { openTool(id, fromShortcut: true) }
    }
    private var layoutTargetPID: pid_t { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }
    var externalPID: pid_t {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != getpid(), !(front.bundleIdentifier?.hasPrefix("com.zhida.prototype.") ?? false) { return front.processIdentifier }
        return lastExternalPID
    }
    func openTool(_ id: String, fromShortcut: Bool = false) {
        guard !quitting else { return }
        if handleLocalAdoption(id) { return }
        // Web apps use the declared action route without native pointer/paste arguments.
        // Screen tools dispatch business actions here; their home routes remain independent.
        if runtime.manifests[id]?.runtime == "web" || runtime.manifests[id]?.background != nil || ["official.recording", "official.colorpicker", "official.capture-pin", "official.calendar", "official.recorder", "official.notes-export", "official.network-assistant", "official.computer-info", "official.hot-news", "official.prompt-library"].contains(id) || (!HostTools.ids.contains(id) && runtime.states[id]?.packagePath != nil) {
            if id == "official.colorpicker", runtime.states[id]?.enabled == true { window?.orderOut(nil) }
            runtime.invokeAction(PluginInvocation(pluginID: id, action: "open"), forAgent: false, userInitiated: true) { [weak self] result in
                guard let self, !result.ok, result.code != "updating" else { return }
                lastStatus = result.message ?? "打开失败"
                if testing == nil {
                    if presentLocalLaunchFailure(id, message: lastStatus) { return }
                    if id == "official.capture-pin" {
                        let english = context["language"] == "en"
                        _ = presentReminder(title: english ? "Unable to capture and pin" : "暂时无法截屏贴图", message: lastStatus, primary: english ? "Back" : "返回")
                    } else if id == "official.colorpicker" {
                        let english = context["language"] == "en"
                        _ = presentReminder(title: english ? "Unable to pick a color" : "暂时无法开始取色", message: lastStatus, primary: english ? "Back" : "返回")
                    } else if id == "official.recording" {
                        let english = context["language"] == "en"
                        _ = presentReminder(title: english ? "Unable to start recording" : "暂时无法开始录屏", message: lastStatus, primary: english ? "Back" : "返回")
                    } else { showError(lastStatus) }
                }
            }
            return
        }
        // A second clipboard shortcut closes the active panel without replacing its paste target.
        if id == "official.clipboard", fromShortcut,
           let run = runtime.runs[id], NSWorkspace.shared.frontmostApplication?.processIdentifier == run.process.processIdentifier {
            invoke(id, values: ["toggle": "true"]); return
        }
        if id == "official.reply", fromShortcut,
           let run = runtime.runs[id], NSWorkspace.shared.frontmostApplication?.processIdentifier == run.process.processIdentifier {
            invoke(id, values: ["refocus": "true"]); return
        }
        if id == "official.reply", !fromShortcut {
            pasteTargets[id] = nil
        } else if id == "official.clipboard" || id == "official.reply" {
            pasteTargets[id] = pasteAccessibilityGranted ? (fromShortcut ? PasteTarget.capture(trackInput: id == "official.reply") : PasteTarget.capture(pid: externalPID)) : nil
        }
        let pid = id == "official.layout" ? externalPID : pasteTargets[id]?.pid ?? 0
        let mouse = NSEvent.mouseLocation
        let values = ["targetPID": String(pid), "mouseX": String(Double(mouse.x)), "mouseY": String(Double(mouse.y))]
        if id == "official.clipboard", runtime.states[id]?.enabled == true, !runtime.clipboardCollectionApproved {
            let english = context["language"] == "en"
            guard presentReminder(title: english ? "Start clipboard collection?" : "开始采集剪切板？",
                                  message: english ? "Clipboard history saves copied text, images, and file references on this Mac, including when its panel is closed." : "多剪切板会将复制的文本、图片和文件引用保存在本机，关闭面板后仍会继续采集。",
                                  primary: english ? "Cancel" : "取消", secondary: english ? "Start collection" : "开始采集") else { return }
            do { try runtime.approveClipboardCollection() }
            catch { showError(error.localizedDescription); return }
        }
        invoke(id, values: values)
    }
    func clearShortcut(_ id: String) {
        preferences.shortcuts[id] = nil
        hotkeys.unbind(shortcutNumber(id)); shortcutFailures[id] = nil
        savePreferences(); window?.render()
    }
    func bind(_ id: String, code: UInt16, flags: NSEvent.ModifierFlags, display: String) -> Bool {
        if preferences.shortcuts.contains(where: { $0.key != id && $0.value.code == code && $0.value.flags == flags.rawValue }) {
            if testing == nil { showError("此组合键已用于其他动作，原快捷键已保留。") }; return false
        }
        let number = shortcutNumber(id)
        let old = preferences.shortcuts[id]
        let plugin = id.components(separatedBy: ":")[0]
        if devPackage != nil || (id != "host" && runtime.states[plugin]?.enabled != true) {
            preferences.shortcuts[id] = Binding(code: code, flags: flags.rawValue, display: display)
            savePreferences(); window?.render(); return true
        }
        // Same binding is a successful no-op. Avoid conflicting with our own registration.
        if old?.code == code && old?.flags == flags.rawValue { window?.render(); return true }
        guard hotkeys.bind(id: number, code: UInt32(code), flags: flags, action: { [weak self] in
            self?.performShortcut(id)
        }) else { if testing == nil { showError("系统未接受此快捷键，原快捷键已保留。") }; return false }
        shortcutFailures[id] = nil
        preferences.shortcuts[id] = Binding(code: code, flags: flags.rawValue, display: display)
        savePreferences(); window?.render(); return true
    }
    func invoke(_ id: String, action: String = "open", values: [String: String] = [:], reply: ((Message) -> Void)? = nil) {
        guard !quitting else { return }
        do {
            let run = try runtime.start(id)
            var values = values
            if runtime.manifests[id]?.runtime == "web" { values["root"] = runtime.package(id).path }
            if id == "official.switch", let data = try? JSONEncoder().encode(preferences.appPaths ?? [:]), let apps = String(data: data, encoding: .utf8) {
                run.send(Message("configure", ["tool": id, "data": runtime.businessRoot(id).path, "apps": apps]))
            }
            let callback: (Message) -> Void = { [weak self] message in
                reply?(message)
                if message.action == "error" {
                    self?.lastStatus = message.values["code"] ?? "轻应用动作失败"
                    if self?.testing == nil { showError(self?.lastStatus ?? "轻应用动作失败") }
                }
            }
            if desktopActions.invoke(run, id: id, action: action, values: values, reply: callback) { return }
            run.send(Message(action, values), timeout: action == "pin.file" ? nil : 15, reply: callback)
        } catch { reply?(Message("error", ["code": "unavailable"])); if testing == nil { showError("轻应用未安装或未启用。请在“我的”中管理。") } }
    }
    func capture(exercise: Bool = false, values: [String: String] = [:], reply: ((Message) -> Void)? = nil) {
        guard !quitting, !captureReminderVisible else { return }
        let triggerMS = monotonicMS()
        do {
            let run = try runtime.start("official.screenshot")
            // Keep the host visible so its own windows can be selected and captured.
            var input = values; input["artifact"] = run.directory.appendingPathComponent("result.png").path
            let request = Message(exercise ? "exercise" : "capture", input)
            captureStarted[request.id] = triggerMS
            run.send(request, timeout: nil) { [weak self, weak run] message in
                guard let self, let run else { return }
                if message.action == "overlay.ready" {
                    var response = message
                    response.values["hostElapsedMS"] = String(monotonicMS() - triggerMS)
                    reply?(response); return
                }
                if message.action == "capture.scroll" {
                    captureScroll.step(message, from: run, host: self)
                    return
                }
                if message.action == "pin.request" {
                    guard !authorizingPin else { return }
                    guard !quitting, runtime.permits(run, id: "official.screenshot", capability: "screen.capture") else {
                        run.send(Message("pin.authorized", ["allowed": "false"]))
                        return
                    }
                    authorizingPin = true
                    authorizePin { [weak self, weak run] allowed in
                        self?.authorizingPin = false
                        guard let self, let run, run.replies[request.id] != nil else { return }
                        let proceed = allowed && !quitting && runtime.permits(run, id: "official.screenshot", capability: "screen.capture")
                        run.send(Message("pin.authorized", ["allowed": String(proceed)]))
                        if !proceed { reply?(Message("pin.unavailable")) }
                    }
                    return
                }
                if message.action == "artifact" {
                    handoff(run: run, request: request, artifact: message, reply: reply)
                } else {
                    reply?(message); captureStarted[request.id] = nil
                    if message.action == "error", message.values["code"] != "busy", testing == nil, !captureReminderVisible {
                        captureReminderVisible = true
                        RunLoop.main.perform { [weak self] in
                            guard let self else { return }; defer { captureReminderVisible = false }
                            let english = context["language"] == "en"
                            let denied = message.values["code"] == "screen_capture_denied"
                            let text = denied ? (english ? "Allow Screen Recording for Screen capture in System Settings, then retry." : "请在系统设置的“屏幕与系统音频录制”中允许屏幕截图，然后重试。") : message.values["message"] ?? "截图失败 / Capture failed"
                            if presentReminder(title: english ? "Unable to capture screen" : "暂时无法捕获屏幕", message: text,
                                               primary: english ? "Back" : "返回", secondary: denied ? (english ? "Open System Settings" : "打开系统设置") : nil) {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                            }
                        }
                    }
                }
            }
        } catch { reply?(Message("error", ["code": "unavailable"])); if testing == nil { showError("截图未安装或未启用。") } }
    }
    func handoff(run: PluginRun, request: Message, artifact: Message, reply: ((Message) -> Void)?) {
        guard !quitting, runtime.runs["official.screenshot"] === run,
              runtime.states["official.pin"]?.enabled == true, runtime.states["official.pin"]?.installed == true else {
            captureStarted[request.id] = nil
            reply?(Message("error", ["code": "pin_unavailable"]))
            run.stop {}
            return
        }
        let file = run.directory.appendingPathComponent("result.png")
        invoke("official.pin", action: "pin.open", values: ["path": file.path]) { [weak self] response in
            guard let self else { return }
            var result = response
            result.values["endToEndMS"] = String(monotonicMS() - (captureStarted[request.id] ?? monotonicMS()))
            result.values["captureMS"] = artifact.values["elapsedMS"]
            result.values["screenshotPeakFootprintBytes"] = artifact.values["peakFootprintBytes"]
            captureStarted[request.id] = nil
            reply?(result); lastStatus = response.action == "pin.shown" ? "截图已交给贴图" : "贴图未能打开"
            run.stop {}; refresh()
        }
    }
    private func authorizePin(completion: @escaping (Bool) -> Void) {
        let id = "official.pin"
        let installed = runtime.states[id]?.installed == true
        if installed, runtime.states[id]?.enabled == true { completion(true); return }
        guard testing == nil else { completion(false); return }
        let en = context["language"] == "en"
        let size = market.info(id).map { ByteCountFormatter.string(fromByteCount: Int64($0.bytes), countStyle: .file) }
        let message = installed
            ? (en ? "Enable Pin Display to keep this screenshot on your desktop." : "启用贴图展示后，可将截图放在桌面上继续参考。")
            : (en ? "Download Pin Display to keep this screenshot on your desktop." : "需要下载「贴图展示」才能将截图放在桌面上。") + (size.map { " (\($0))" } ?? "")
        let action = installed ? (en ? "Enable and Pin" : "启用并创建贴图") : (en ? "Install and Pin" : "安装并创建贴图")
        guard presentReminder(title: en ? "Pin Display" : "贴图展示", message: message,
                              primary: en ? "Back to Capture" : "返回截图", secondary: action) else { completion(false); return }
        if installed {
            runtime.setEnabled(id, true, completion: completion)
        } else {
            market.install(id) { result in
                switch result {
                case .success: completion(true)
                case .failure(let error):
                    completion(false)
                    if !(error is CancellationError) { showError(error.localizedDescription) }
                }
            }
        }
    }
    private var updateSessionsURL: URL { runtime.dataRoot.appendingPathComponent("update-sessions.json") }
    func quit(forUpdate: Bool = false, beforeExit: (() throws -> Void)? = nil, cancelled: (() -> Void)? = nil, failed: ((Error) -> Void)? = nil) {
        guard !quitting else { return }
        guard window?.leaveUserModelEditor() != false else { cancelled?(); return }
        quitting = true
        let ids = Array(runtime.runs.keys)
        let sessions = forUpdate ? runtime.updateSessions() : [:]
        // Restoring windows after an update does not preserve unsaved edits.
        // Stop pending replacements before asking each editor for its own decision.
        market.cancelAll()
        func prepare(_ index: Int) {
            if index == ids.count { stopAll(); return }
            runtime.prepare(ids[index]) { [weak self] allowed in
                guard let self else { return }
                if allowed { prepare(index + 1) }
                else {
                    quitting = false
                    synchronizeClipboard()
                    synchronizeLayoutHover()
                    cancelled?()
                }
            }
        }
        func stopAll() {
            runtime.stoppingForExit = true
            recordingKeys.stop()
            desktopActions.synchronize()
            let active = Array(runtime.runs.values)
            guard !active.isEmpty else { finish(); return }
            var remaining = active.count
            for run in active {
                run.stop { remaining -= 1; if remaining == 0 { finish() } }
            }
        }
        func finish() {
            do {
                if forUpdate { try JSONEncoder().encode(sessions).write(to: updateSessionsURL, options: .atomic) }
                try beforeExit?()
            } catch {
                quitting = false
                runtime.stoppingForExit = false
                if forUpdate { try? FileManager.default.removeItem(at: updateSessionsURL); runtime.resumeUpdateSessions(sessions) }
                synchronizeClipboard(); synchronizeLayoutHover(); failed?(error); return
            }
            updater.stopAutomaticChecks()
            fixture?.close(); exitApproved = true; NSApp.terminate(nil)
        }
        prepare(0)
    }
}
