import AppKit
import ApplicationServices
import ToolboxCore
import ToolboxUI

@main
final class UtilityApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSSearchFieldDelegate {
    let connection = PluginConnection()
    var id = ""
    var dataRoot: URL!
    private var permissionReminderPending = false
    private var clipboardCacheTimer: Timer?
    var window: NSWindow?
    var content: NSStackView?
    var status = label("")
    var query = ""
    var targetPID: pid_t = 0
    var context = [String: String]()
    var clipboard: ClipboardHistory?
    var clipboardPanel: ClipboardPanel?
    var replies: ReplyLibrary?
    var replyPanel: QuickReplyPanel?
    var replyPastePending = false
    let arranger = WindowArranger()
    var layoutHover: LayoutHover?
    var switchApps: [String: String] = [:]
    var clipboardKeys: Any?
    var english: Bool { context["language"] == "en" }
    func t(_ zh: String, _ en: String) -> String { english ? en : zh }
    static func main() {
        let app = NSApplication.shared; let delegate = UtilityApp(); app.delegate = delegate
        app.setActivationPolicy(.accessory); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        connection.receive = { [weak self] in self?.receive($0) }
        connection.inspect = { [weak self] in
            guard let self else { return [:] }
            var values = ["tool": id, "windows": window == nil ? "0" : "1", "records": String(clipboard?.records.count ?? 0), "phrases": String(replies?.phrases.count ?? 0), "dirty": "false", "targetPID": String(targetPID), "status": status.toolTip ?? status.stringValue, "active": String(NSApp.isActive), "visible": String(window?.isVisible == true), "query": query]
            values["reminderTitle"] = NSApp.modalWindow?.title ?? ""
            if let panel = clipboardPanel {
                values.merge(panel.layoutMetrics) { _, new in new }
                values["selection"] = String(panel.selectedIndex)
                values["selectedID"] = panel.selectedID ?? ""
                values["category"] = panel.category
                values["resultCount"] = String(panel.results.count)
                values["previewVisible"] = String(panel.previewVisible)
            }
            values["hoverEnabled"] = String(layoutHover?.enabled == true)
            values["hoverVisible"] = String(layoutHover?.visible == true)
            values["hoverTargetPID"] = String(layoutHover?.targetPID ?? 0)
            if let window, let screen = window.screen {
                values["keyWindow"] = String(window.isKeyWindow)
                values["firstResponder"] = window.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
                values.merge(["x": String(Double(window.frame.minX)), "y": String(Double(window.frame.minY)), "width": String(Double(window.frame.width)), "height": String(Double(window.frame.height)), "workX": String(Double(screen.visibleFrame.minX)), "workY": String(Double(screen.visibleFrame.minY)), "workWidth": String(Double(screen.visibleFrame.width)), "workHeight": String(Double(screen.visibleFrame.height))]) { _, new in new }
            }
            return values
        }
        // Native text controls need the standard responder-chain editing shortcuts.
        let menu = NSMenu(), application = NSMenuItem(), edit = NSMenuItem()
        application.submenu = NSMenu(); application.submenu?.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"); menu.addItem(application)
        edit.submenu = NSMenu(title: "Edit")
        for (name, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.submenu?.addItem(withTitle: name, action: action, keyEquivalent: key)
        }
        menu.addItem(edit); NSApp.mainMenu = menu
        clipboardKeys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            if let panel = replyPanel, event.window === window, window?.isKeyWindow == true, NSApp.modalWindow == nil {
                return panel.handleKey(event) ? nil : event
            }
            guard event.type == .keyDown, clipboard != nil, (window?.isKeyWindow == true || clipboardPanel?.previewVisible == true), NSApp.modalWindow == nil, window?.attachedSheet == nil else { return event }
            guard event.window === window || clipboardPanel?.previewVisible == true else { return event }
            return clipboardPanel?.handleKey(event) == true ? nil : event
        }
        connection.start()
    }
    func applicationWillTerminate(_ notification: Notification) { clipboard?.stop(); layoutHover?.stop() }
    func receive(_ request: Message) {
        do {
            switch request.action {
            case "context":
                let languageChanged = context["language"] != request.values["language"]
                context = request.values; applyContext(context)
                if languageChanged {
                    layoutHover?.dismiss()
                    if let replyPanel {
                        window?.title = t("快捷回复", "Quick replies")
                        (window?.contentView as? LightAppWindowChrome)?.update(english: english)
                        replyPanel.updateLanguage(); replyPanel.refresh()
                    }
                    else if window != nil { render() }
                }
                connection.reply(request)
            case "configure":
                guard OfficialTools.utilities.contains(request.values["tool"] ?? ""), let path = request.values["data"] else { throw WireError.invalid }
                id = request.values["tool"]!; dataRoot = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                if id == "official.clipboard" {
                    if let clipboard { try clipboard.reloadSettings() }
                    else {
                        let env = ProcessInfo.processInfo.environment
                        let board = env["TOOLBOX_TESTING"] == "1" ? env["TOOLBOX_TEST_CLIPBOARD"].map { NSPasteboard(name: .init($0)) } : nil
                        clipboard = try ClipboardHistory(app: self, root: dataRoot, pasteboard: board ?? .general)
                    }
                }
                if id == "official.layout" {
                    if layoutHover == nil { layoutHover = LayoutHover(app: self) }
                    layoutHover?.reload()
                }
                if id == "official.reply", replies == nil {
                    replies = try ReplyLibrary(root: dataRoot, translate: { [weak self] in self?.t($0, $1) ?? $0 })
                    replies?.copied = { [weak self] in self?.copied(paste: $0) }
                }
                if let json = request.values["apps"], let data = json.data(using: .utf8) { switchApps = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:] }
                connection.reply(request)
            case "open":
                guard !id.isEmpty else { throw WireError.invalid }
                if clipboard != nil, request.values["toggle"] == "true", window?.isVisible == true {
                    clipboardPanel?.dismiss(); connection.reply(request); return
                }
                if let replyPanel, request.values["refocus"] == "true", window?.isVisible == true {
                    replyPanel.focusSearch(); connection.reply(request); return
                }
                targetPID = pid_t(request.values["targetPID"] ?? "0") ?? 0
                if clipboard != nil { query = ""; clipboardPanel?.category = "all"; clipboardPanel?.selectedID = nil; clipboardPanel?.visibleLimit = 100 }
                try replies?.reload()
                let created = window == nil
                if created { createWindow() }
                if clipboard != nil { positionClipboard(request.values) }
                render()
                if created, clipboard == nil, let window { WindowPlacement.remember(window) }
                window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
                if clipboard != nil { window?.makeFirstResponder(nil) }
                replyPanel?.startSession(); replyPanel?.focusSearch()
                connection.reply(request, "opened")
            case "activate":
                guard let path = request.values["path"] else { throw WireError.invalid }; activate(path, request: request)
            case "layout":
                let pid = pid_t(request.values["targetPID"] ?? "0") ?? 0
                if let status = try arranger.perform(request.values["action"] ?? "", pid: pid) {
                    connection.reply(request, "arranged", ["status": status])
                } else {
                    connection.reply(request)
                }
            case "settings":
                let previous = clipboard?.settings
                try clipboard?.reloadSettings(); layoutHover?.reload(); try replies?.reload()
                if previous?["panelWidth"] != clipboard?.settings["panelWidth"] || previous?["panelHeight"] != clipboard?.settings["panelHeight"] {
                    positionClipboard([:], keepScreen: true)
                }
                if window != nil { render() }; connection.reply(request)
            case "prepareClose":
                connection.reply(request, "close.prepared", ["allowed": "true"])
            case "paste.result":
                let failed = request.values["failed"] == "true"
                let code = request.values["code"]
                if let replyPanel {
                    replyPastePending = false
                    replyPanel.pasteCompleted()
                    if failed {
                        status.stringValue = t("已复制，请手动粘贴。", "Copied. Paste manually.")
                        status.toolTip = request.values["status"]
                    }
                } else { status.stringValue = request.values["status"] ?? "" }
                if failed {
                    let wasVisible = window?.isVisible == true
                    window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
                    if !wasVisible { connection.channel.send(Message("usage.opened")) }
                    if replyPanel != nil, code != "accessibility_denied" {
                        RunLoop.main.perform { [weak self] in
                            guard let self, window?.isVisible == true else { return }
                            _ = presentReminder(title: t("未能粘贴，短语已复制", "Could not paste. Phrase copied."),
                                                message: request.values["status"] ?? t("请切回原输入框，按 ⌘V 手动粘贴。", "Switch to your input field and press ⌘V to paste."),
                                                primary: t("返回", "Back"))
                        }
                    }
                    if code == "accessibility_denied", !permissionReminderPending {
                        permissionReminderPending = true
                        let message = request.values["status"] ?? status.stringValue
                        // Leave the IPC dispatch callback before entering a modal run loop.
                        RunLoop.main.perform { [weak self] in
                            guard let self else { return }
                            defer { permissionReminderPending = false }
                            if presentReminder(title: self.t("需要辅助功能权限", "Accessibility permission required"), message: message,
                                               primary: self.t("返回", "Back"), secondary: self.t("打开系统设置", "Open System Settings")) {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                            }
                        }
                    }
                } else if clipboard != nil, let window, !window.isVisible {
                    releaseWindow(window)
                }
                connection.reply(request)
            case "stop": clipboard?.stop(); layoutHover?.stop(); window?.delegate = nil; window?.close(); connection.reply(request); NSApp.terminate(nil)
            case "utility.test" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
                try test(request)
            default: connection.reply(request, "error", ["code": "unknown_action"])
            }
        } catch { connection.reply(request, "error", ["code": error.localizedDescription]) }
    }
    func createWindow() {
        clipboardCacheTimer?.invalidate(); clipboardCacheTimer = nil
        if clipboard != nil {
            let panel = ClipboardWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 350), styleMask: [.borderless], backing: .buffered, defer: false)
            panel.title = t("多剪切板", "Clipboard"); panel.level = .floating; panel.hidesOnDeactivate = false
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false; panel.delegate = self; window = panel; return
        }
        let window = LightAppWindow(contentRect: CGRect(x: 0, y: 0, width: id == "official.reply" ? 660 : 860, height: id == "official.reply" ? 460 : 620), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.minSize = NSSize(width: id == "official.reply" ? 440 : 720, height: id == "official.reply" ? 320 : 500); window.isReleasedWhenClosed = false; window.delegate = self
        window.title = OfficialTools.names[id] ?? id; self.window = window; window.center()
    }
    func render() {
        if clipboard != nil { renderClipboard(); return }
        guard let window = window as? LightAppWindow else { return }
        if id == "official.reply" { renderReply(window); return }
        let root = Surface(Style.canvas)
        let body = stack([], spacing: 16); fill(body, in: root, inset: 24); content = body
        let titles = ["official.switch": ("应用快切", "App switch"), "official.layout": ("桌面排列", "Window layout"), "official.reply": ("快捷回复", "Quick replies")]
        let title = titles[id] ?? (id, id)
        window.title = t(title.0, title.1)
        body.addArrangedSubview(label(t(title.0, title.1), size: 24, weight: .semibold))
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        let list = stack([], spacing: 10); let document = FlippedView(); list.translatesAutoresizingMaskIntoConstraints = false; document.addSubview(list)
        scroll.documentView = document
        document.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor), list.leadingAnchor.constraint(equalTo: document.leadingAnchor), list.trailingAnchor.constraint(equalTo: document.trailingAnchor), list.topAnchor.constraint(equalTo: document.topAnchor), list.bottomAnchor.constraint(equalTo: document.bottomAnchor)])
        body.addArrangedSubview(scroll); scroll.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 250).isActive = true
        if id == "official.layout" {
            list.addArrangedSubview(label(t("操作打开面板前的应用窗口；全局快捷键可直接排列。", "Arrange the app window selected before opening this panel."), secondary: true))
            let actions = Array(zip(OfficialTools.layouts, OfficialTools.layoutNames))
            for start in stride(from: 0, to: actions.count, by: 3) {
                let row = stack([], vertical: false, spacing: 12); row.distribution = .fillEqually
                for index in start..<min(start + 3, actions.count) {
                    let (action, name) = actions[index]
                    let button = ActionButton(t(name, action)) { [weak self] in
                    guard let self else { return }
                    do { status.stringValue = try arranger.perform(action, pid: targetPID) ?? "" }
                    catch { status.stringValue = error.localizedDescription }
                    }
                    button.heightAnchor.constraint(equalToConstant: 48).isActive = true; row.addArrangedSubview(button)
                }
                while row.arrangedSubviews.count < 3 { row.addArrangedSubview(NSView()) }
                list.addArrangedSubview(row); row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            }
        } else {
            list.addArrangedSubview(label(t("在“我的 → 应用快切”中添加应用并设置独立快捷键。", "Add apps and assign individual shortcuts in My → App switch."), secondary: true))
            for (_, path) in switchApps.sorted(by: { $0.value < $1.value }) {
                list.addArrangedSubview(ActionButton(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent) { [weak self] in self?.activate(path, request: nil) })
            }
        }
        status = label(targetPID == 0 ? t("从管理入口打开：仅复制，不自动回填。", "Opened from Home: copy only.") : t("回填只尝试一次，发送由你完成。", "Paste is attempted once; send manually."), size: 12, secondary: true)
        if id == "official.layout" || id == "official.switch" { status.stringValue = "" }
        body.addArrangedSubview(status)
        LightAppWindowChrome.install(in: window, content: root, english: english, settings: { [weak self] in self?.showSettings() })
    }
    func showSettings() {
        if clipboard != nil { clipboardPanel?.dismiss(restoreFocus: false) }
        if replyPanel != nil {
            window?.orderOut(nil)
            targetPID = 0
            connection.channel.send(Message("usage.closed"))
        }
        connection.channel.send(Message("settings.open"))
    }
    func renderReply(_ window: LightAppWindow) {
        guard let replies else { return }
        if let replyPanel { replyPanel.refresh(); return }
        window.title = t("快捷回复", "Quick replies")
        let panel = QuickReplyPanel(app: self, library: replies)
        replyPanel = panel
        LightAppWindowChrome.install(in: window, content: panel, english: english, settings: { [weak self] in self?.showSettings() })
    }
    func controlTextDidBeginEditing(_ obj: Notification) { clipboardPanel?.updateSearchFocus(true) }
    func controlTextDidEndEditing(_ obj: Notification) { clipboardPanel?.updateSearchFocus(false) }
    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField else { return }
        query = field.stringValue
        clipboardPanel?.searchChanged()
    }
    func copied(paste: Bool) {
        clipboard?.ignoreCurrentChange()
        if paste {
            if replyPanel != nil { replyPastePending = true }
            if targetPID != 0 {
                clipboardPanel?.closePreview()
                if let target = NSRunningApplication(processIdentifier: targetPID) { NSApp.yieldActivation(to: target) }
                window?.orderOut(nil); connection.channel.send(Message("usage.closed"))
            }
            connection.channel.send(Message("paste.request")); targetPID = 0
        } else {
            status.stringValue = t("已复制到剪贴板。", "Copied to clipboard.")
            if replyPanel != nil { status.toolTip = nil }
        }
    }
    func activate(_ path: String, request: Message?) {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path), url.pathExtension == "app" else {
            if let request { connection.reply(request, "error", ["code": "应用已移除，请在设置中重新关联。 / App missing; relink in settings."]) }; return
        }
        let resolvedURL = url.resolvingSymlinksInPath()
        let running = NSWorkspace.shared.runningApplications.first { $0.bundleURL?.resolvingSymlinksInPath() == resolvedURL }
        let config = NSWorkspace.OpenConfiguration(); config.activates = true
        let activated: (NSRunningApplication?, Error?) -> Void = { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let app, error == nil else {
                    if let request { self.connection.reply(request, "error", ["code": "应用启动失败 / Could not launch app"]) }; return
                }
                app.unhide(); app.activate(options: [])
                // Warm apps need no delay; preserve the startup grace period for
                // new launches and apps that are still finishing launch.
                DispatchQueue.main.asyncAfter(deadline: .now() + (running?.isFinishedLaunching == true ? 0 : 0.7)) {
                    var message = self.t("已请求激活；如无可用窗口，请在目标应用中打开窗口。", "Activation requested. Open a window in the app if none is available.")
                    let trusted = ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1" ? AXIsProcessTrusted() : AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                    if trusted {
                        let application = AXUIElementCreateApplication(app.processIdentifier)
                        if let focused = AXAccess.element(application, kAXFocusedWindowAttribute) ?? AXAccess.elements(application, kAXWindowsAttribute).first {
                            let minimized = AXAccess.value(focused, kAXMinimizedAttribute) as? Bool
                            let restored = minimized != true || AXUIElementSetAttributeValue(focused, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success
                            let result = AXUIElementPerformAction(focused, kAXRaiseAction as CFString)
                            message = restored && result == .success ? self.t("已请求激活最近窗口。", "Recent window activation requested.") : self.t("系统限制了窗口激活，请手动切换。", "Window activation is restricted; switch manually.")
                        } else if running != nil {
                            NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
                        }
                    }
                    self.status.stringValue = message
                    if let request { self.connection.reply(request, "activated", ["status": message]) }

                }
            }
        }
        if let running { activated(running, nil) }
        else { NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: activated) }
    }
    func windowDidResignKey(_ notification: Notification) { replyPanel?.cancelPendingPaste() }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        clipboardPanel?.closePreview()
        sender.orderOut(nil)
        connection.channel.send(Message("usage.closed"))
        // Enabled clipboard collection and layout hovering survive closing the main window.
        if clipboard == nil && layoutHover?.enabled != true { NSApp.terminate(nil) }
        else { releaseWindow(sender) }
        return false
    }
    private func releaseWindow(_ window: NSWindow) {
        window.delegate = nil; window.close()
        self.window = nil; content = nil; clipboardPanel = nil
        guard clipboard != nil else { return }
        // Keep a short grace period for quick reopens, then trim thumbnails from older entries.
        let timer = Timer(timeInterval: 2, repeats: false) { [weak self] _ in
            self?.clipboardCacheTimer = nil
            self?.clipboard?.trimThumbnailsForReopen()
        }
        clipboardCacheTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func test(_ request: Message) throws {
        switch request.values["operation"] {
        case "hover.inspect":
            guard let layoutHover else { throw WireError.invalid }
            connection.reply(request, "hover", try layoutHover.inspectForTesting())
        case "search":
            query = request.values["query"] ?? ""; render(); replyPanel?.setQuery(query)
            if request.values["focus"] == "true", let panel = clipboardPanel {
                window?.makeFirstResponder(panel.search)
            } else if request.values["focus"] == "true", let replyPanel {
                replyPanel.focusSearch()
            } else if request.values["focus"] == "true", let field = content?.arrangedSubviews.compactMap({ $0 as? NSStackView }).first?.arrangedSubviews.compactMap({ $0 as? NSSearchField }).first {
                window?.makeFirstResponder(field)
            } else { window?.makeFirstResponder(nil) }
            connection.reply(request)
        case "key":
            guard let window, let code = UInt16(request.values["code"] ?? ""), let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) else { throw WireError.invalid }
            window.makeFirstResponder(nil)
            connection.reply(request, "key.handled", ["handled": String(clipboardPanel?.handleKey(event) == true)])
        case "poll":
            clipboard?.poll(); clipboard?.finishPending()
            connection.reply(request, "polled", ["records": String(clipboard?.records.count ?? 0)])
        case "clipboard.capture":
            guard let clipboard, clipboard.pasteboard.name != NSPasteboard.general.name else { throw WireError.invalid }
            let board = clipboard.pasteboard
            board.clearContents()
            if let path = request.values["png"] { board.setData(try Data(contentsOf: URL(fileURLWithPath: path)), forType: .png) }
            else { board.setString(request.values["text"] ?? "", forType: .string) }
            clipboard.poll(); connection.reply(request)
        case "clipboard.finish":
            guard let clipboard else { throw WireError.invalid }
            clipboard.finishPending(); connection.reply(request, "metrics", clipboard.testMetrics)
        case "clipboard.search", "clipboard.select":
            guard let panel = clipboardPanel else { throw WireError.invalid }
            if request.values["operation"] == "clipboard.search" {
                panel.search.stringValue = request.values["query"] ?? ""
                controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: panel.search))
            } else { panel.select(Int(request.values["index"] ?? "") ?? 0) }
            window?.contentView?.layoutSubtreeIfNeeded(); connection.reply(request)
        case "phrase.add":
            guard let replies else { throw WireError.invalid }
            replies.phrases.append(Phrase(group: replies.groups[0].id, title: request.values["title"] ?? "Test", text: request.values["text"] ?? "Synthetic phrase")); try replies.save(); connection.reply(request, "saved")
        case "copy.first": try clipboard?.copy(clipboard?.records.first, paste: request.values["paste"] == "true"); connection.reply(request, "copied")
        case "phrase.copy":
            guard let replies, let phrase = replies.phrases.first else { throw WireError.invalid }
            replies.copy(phrase, paste: request.values["paste"] == "true"); connection.reply(request, "copied")
        case "screenshot":
            guard let view = request.values["region"] == "reminder" ? NSApp.modalWindow?.contentView : request.values["region"] == "search" ? clipboardPanel?.search : window?.contentView,
                  let path = request.values["path"], let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw WireError.invalid }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)); connection.reply(request, "exported")
        case "window.close": window?.performClose(nil); connection.reply(request)
        case "ax.inspect":
            let ax = AXUIElementCreateApplication(pid_t(request.values["pid"] ?? "0") ?? 0)
            let windows = AXAccess.elements(ax, kAXWindowsAttribute)
            var raw: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &raw)
            var values = ["trusted": String(AXIsProcessTrusted()), "windows": String(windows.count), "status": String(result.rawValue), "focused": String(AXAccess.element(ax, kAXFocusedWindowAttribute) != nil), "rect": windows.first.flatMap { AXAccess.rect($0) }.map { String(describing: $0) } ?? "none"]
            if let window = windows.first {
                values["role"] = AXAccess.value(window, kAXRoleAttribute) as? String ?? "none"
            }
            connection.reply(request, "accessibility", values)
        default: throw WireError.invalid
        }
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }
