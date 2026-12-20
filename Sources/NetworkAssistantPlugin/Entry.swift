import AppKit
import WebKit
import ToolboxCore
import ToolboxUI
import NetworkAssistantCore

private final class NetworkView: WKWebView {
    var onAppearanceChange: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}

/// A native light app. Only the bundled renderer runs in WebKit. It has no direct network access.
@main @MainActor
final class NetworkAssistantApp: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    let connection = PluginConnection()
    private(set) var window: LightAppWindow?
    private(set) var web: WKWebView?
    private var catalog: NetworkCatalog?
    private var entry: URL?
    private var pendingOpens: [Message] = []
    private var rendererReady = false
    private var pageReady: Bool { rendererReady && pendingOpens.isEmpty }
    private var closing = false
    private var context: [String: String] = [:]
    private var preferences = NetworkPreferences([:])
    private var runs = [NetworkPage: Task<Void, Never>]()
    private var english: Bool { context["language"] == "en" }
    private func t(_ zh: String, _ en: String) -> String { english ? en : zh }

    static func main() {
        let app = NSApplication.shared, delegate = NetworkAssistantApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenu()
        connection.receive = { [weak self] in self?.receive($0) }
        connection.inspect = { [weak self] in
            guard let self else { return [:] }
            return ["windows": window == nil ? "0" : "1", "windowNumber": window.map { String($0.windowNumber) } ?? "",
                    "ready": String(pageReady), "busy": String(!runs.isEmpty), "title": window?.title ?? ""]
        }
        connection.start()
    }

    private func configureMenu() {
        let main = NSMenu(), app = NSMenuItem(), edit = NSMenuItem()
        app.submenu = NSMenu()
        for key in ["w", "q"] {
            app.submenu?.addItem(withTitle: t("关闭", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: key)
        }
        edit.submenu = NSMenu(title: t("编辑", "Edit"))
        for (title, selector, key) in [
            (t("剪切", "Cut"), #selector(NSText.cut(_:)), "x"),
            (t("复制", "Copy"), #selector(NSText.copy(_:)), "c"),
            (t("粘贴", "Paste"), #selector(NSText.paste(_:)), "v"),
            (t("全选", "Select All"), #selector(NSText.selectAll(_:)), "a")
        ] {
            edit.submenu?.addItem(withTitle: title, action: selector, keyEquivalent: key)
        }
        for (title, key) in [(t("检测", "Check"), "r"), (t("查找网站", "Find site"), "f")] {
            edit.submenu?.addItem(withTitle: title, action: #selector(shortcut(_:)), keyEquivalent: key).target = self
        }
        main.addItem(app)
        main.addItem(edit)
        NSApp.mainMenu = main
    }

    @objc private func shortcut(_ sender: NSMenuItem) {
        guard window?.isKeyWindow == true else { return }
        send(["type": "shortcut", "key": sender.keyEquivalent == "r" ? "run" : "search"])
    }

    private func receive(_ request: Message) {
        switch request.action {
        case "context":
            let wasEnglish = english
            context = request.values
            applyContext(context)
            if wasEnglish != english { configureMenu() }
            window?.title = t("网络助手", "Network Assistant")
            (window?.contentView as? LightAppWindowChrome)?.update(english: english)
            refreshSettings()
            connection.reply(request)
        case "settings":
            preferences = NetworkPreferences(request.values)
            refreshSettings()
            connection.reply(request)
        case "open":
            guard request.values.isEmpty, !closing else {
                connection.reply(request, "error", ["code": "invalid_arguments"])
                return
            }
            if !pageReady { pendingOpens.append(request) }
            do { try open() }
            catch { loadFailed(); return }
            if pageReady { connection.reply(request, "opened", ["state": "opened"]) }
        case "prepareClose":
            connection.reply(request, "close.prepared", ["allowed": "true"])
        case "stop":
            shutdown()
            connection.reply(request)
            NSApp.terminate(nil)
        default:
            #if DEBUG
            if handleTest(request) { return }
            #endif
            connection.reply(request, "error", ["code": "unknown_action"])
        }
    }

    private func open() throws {
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let root = Bundle.main.resourceURL else { throw WireError.invalid }
        let entry = root.appendingPathComponent("index.html").resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: entry.path) else { throw WireError.invalid }
        catalog = try NetworkCatalog(data: Data(contentsOf: root.appendingPathComponent("sites.json")))
        self.entry = entry

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "network")
        let view = NetworkView(frame: .zero, configuration: config)
        self.web = view
        view.navigationDelegate = self
        view.onAppearanceChange = { [weak self] in self?.refreshSettings() }
        let window = LightAppWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 731),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        window.title = t("网络助手", "Network Assistant")
        window.contentMinSize = NSSize(width: 780, height: 600)
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window
        LightAppWindowChrome.install(in: window, content: view, english: english, settings: { [weak self] in
            self?.connection.channel.send(Message("settings.open"))
        })
        WindowPlacement.remember(window)
        view.loadFileURL(entry, allowingReadAccessTo: root)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            if let self, !pageReady, !closing { loadFailed() }
        }
    }

    private func isEntry(_ url: URL?) -> Bool {
        guard let url, url.isFileURL, let entry else { return false }
        return url.resolvingSymlinksInPath().path == entry.path
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allowed = !rendererReady && navigationAction.targetFrame?.isMainFrame == true && isEntry(navigationAction.request.url)
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadFailed() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadFailed() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { loadFailed() }

    private func loadFailed() {
        guard !closing else { return }
        shutdown()
        NSApp.terminate(nil)
    }

    func windowWillClose(_ notification: Notification) {
        shutdown()
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) { shutdown() }

    private func shutdown() {
        guard !closing else { return }
        closing = true
        rendererReady = false
        for request in pendingOpens { connection.reply(request, "error", ["code": "load_failed"]) }
        pendingOpens.removeAll()
        cancelAll()
        web?.navigationDelegate = nil
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "network")
        web?.stopLoading()
        window?.delegate = nil
        window?.orderOut(nil)
        web = nil
        window = nil
    }

    private func configuration(_ type: String) -> [String: Any] {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return ["type": type, "language": english ? "en" : "zh", "theme": dark ? "dark" : "light",
                "skin": context["skin"] ?? "clear-sky", "autoCheck": preferences.autoCheck,
                "hideIP": preferences.hideIP, "timeout": preferences.timeout]
    }

    private func refreshSettings() {
        if rendererReady { send(configuration("settings")) }
    }

    private func send(_ event: [String: Any]) {
        guard rendererReady, !closing else { return }
        let initializing = event["type"] as? String == "init"
        web?.callAsyncJavaScript("window.networkEvent(event)", arguments: ["event": event], in: nil, in: .page) { [weak self] result in
            guard initializing, let self, !closing else { return }
            if case .failure = result { loadFailed(); return }
            for request in pendingOpens { connection.reply(request, "opened", ["state": "opened"]) }
            pendingOpens.removeAll()
        }
    }

    private func jsonObject<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !closing, message.webView === web, message.frameInfo.isMainFrame,
              isEntry(message.frameInfo.request.url), let catalog,
              let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
        if action == "ready", !rendererReady {
            var event = configuration("init")
            do {
                event["sites"] = try jsonObject(catalog.sites)
                event["timingOnly"] = catalog.timingOnlyIDs
                event["connectivity"] = try jsonObject(NetworkCatalog.connectivity)
            } catch { loadFailed(); return }
            rendererReady = true
            send(event)
            return
        }
        guard rendererReady else { return }
        switch action {
        case "run", "cancel":
            guard let raw = body["page"] as? String, let page = NetworkPage(rawValue: raw) else { return }
            if action == "cancel" { cancel(page); return }
            guard runs[page] == nil else { return }
            guard let ids = body["ids"] as? [String], let jobs = try? catalog.jobs(page: page, ids: ids) else {
                send(["type": "finish", "page": raw, "cancelled": true])
                return
            }
            start(page, jobs: jobs)
        case "copy":
            guard let text = body["text"] as? String, !text.isEmpty, text.utf8.count <= 256_000 else {
                send(["type": "copied", "success": false]); return
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            send(["type": "copied", "success": pasteboard.setString(text, forType: .string)])
        case "help":
            _ = presentReminder(title: t("检测说明", "About network checks"),
                message: t("本机 IP、子网掩码和网关从当前 Wi-Fi 或有线网卡读取。公网查询和连通性检测会访问第三方服务，查询归属地时会将公网 IP 发给 IP.SB。\n\n网站分流只检测筛选出的网站，按网站返回的完整 IPv4 或 IPv6 地址分组。代理可能使用不同的出口协议。响应时间为 HTTPS 请求耗时。隐藏信息仅影响显示和复制。", "Local IP, subnet mask and gateway come from your Wi-Fi or Ethernet adapter. Internet checks contact third-party services. Public IPs are sent to IP.SB for location lookup.\n\nSplit routing tests the filtered sites and groups the exact IPv4 or IPv6 addresses they report. A proxy can use a different IP version. Times measure HTTPS requests. Hiding affects display and copying only."),
                primary: t("知道了", "OK"))
        default: break
        }
    }

    private func start(_ page: NetworkPage, jobs: [ProbeJob]) {
        let probe = makeProbe()
        runs[page] = Task { [weak self] in
            await ProbeBatch.run(jobs, probe: probe) { [weak self] id, result in
                guard let self, !Task.isCancelled else { return }
                var event = (try? jsonObject(result) as? [String: Any]) ?? ["error": "failed"]
                event["type"] = "result"
                event["page"] = page.rawValue
                event["id"] = id
                send(event)
            }
            guard let self, !Task.isCancelled else { return }
            runs[page] = nil
            send(["type": "finish", "page": page.rawValue, "cancelled": false])
        }
    }

    private func makeProbe() -> ProbeBatch.Probe {
        #if DEBUG
        if let fixture = testProbe() { return fixture }
        #endif
        let engine = ProbeEngine(timeout: preferences.timeout, english: english)
        return { job in try await engine.probe(job.target) }
    }

    private func cancel(_ page: NetworkPage) {
        guard let running = runs.removeValue(forKey: page) else { return }
        running.cancel()
        send(["type": "finish", "page": page.rawValue, "cancelled": true])
    }

    private func cancelAll() { NetworkPage.allCases.forEach { cancel($0) } }
}
