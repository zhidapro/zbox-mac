import AppKit
import ComputerInfoCore
import ToolboxCore
import ToolboxUI
import WebKit

private final class InfoView: WKWebView {
    var appearanceChanged: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        appearanceChanged?()
    }
}

// Sections fail independently. Only the local renderer receives the snapshot.
struct Snapshot: Codable, Sendable {
    let hardware: HardwareInfo?
    let storage: StorageInfo?
    let network: NetworkInfo?

    static func read() async -> Snapshot {
        #if DEBUG
        if let fixture = testSnapshot() { return fixture }
        #endif
        async let hardware = try? HardwareInfo.read()
        async let storage = try? StorageInfo.read()
        async let network = try? NetworkInfo.read()
        return await Snapshot(hardware: hardware, storage: storage, network: network)
    }
}

@main @MainActor
final class ComputerInfoApp: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    let connection = PluginConnection()
    private(set) var window: LightAppWindow?
    private(set) var web: WKWebView?
    private var loading: Task<Void, Never>?
    private var pending: [Message] = []
    private var ready = false
    private var closing = false
    private var english = false
    private var hideSensitive = false
    private let entry = Bundle.main.url(forResource: "index", withExtension: "html")?.resolvingSymlinksInPath()
    private var title: String { english ? "Computer Info" : "电脑信息" }

    static func main() {
        let app = NSApplication.shared, delegate = ComputerInfoApp()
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
                    "ready": String(ready), "busy": String(loading != nil), "title": title]
        }
        connection.start()
    }

    private func configureMenu() {
        let main = NSMenu(), item = NSMenuItem(), menu = NSMenu()
        menu.addItem(withTitle: english ? "Refresh" : "刷新", action: #selector(refresh), keyEquivalent: "r").target = self
        for key in ["w", "q"] {
            menu.addItem(withTitle: english ? "Close" : "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: key)
        }
        item.submenu = menu
        main.addItem(item)
        NSApp.mainMenu = main
    }

    private func receive(_ message: Message) {
        switch message.action {
        case "context":
            english = message.values["language"] == "en"
            applyContext(message.values)
            configureMenu()
            window?.title = title
            (window?.contentView as? LightAppWindowChrome)?.update(english: english)
            updateAppearance()
        case "settings":
            // The preference applies to new windows. Never reveal an already masked window.
            hideSensitive = message.values["hideSensitive"] == "true"
        case "open":
            guard !closing, message.values.isEmpty, let entry else {
                connection.reply(message, "error", ["code": "invalid_arguments"])
                return
            }
            if !ready { pending.append(message) }
            if window == nil { createWindow(entry) }
            if window?.isMiniaturized == true { window?.deminiaturize(nil) }
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if ready { connection.reply(message, "opened", ["state": "opened"]) }
            return
        case "prepareClose":
            connection.reply(message, "close.prepared", ["allowed": "true"])
            return
        case "stop":
            shutdown()
            connection.reply(message)
            NSApp.terminate(nil)
            return
        default:
            #if DEBUG
            if handleTest(message) { return }
            #endif
            connection.reply(message, "error", ["code": "unknown_action"])
            return
        }
        connection.reply(message)
    }

    private func createWindow(_ url: URL) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "computer")
        let view = InfoView(frame: .zero, configuration: config)
        web = view
        view.navigationDelegate = self
        view.appearanceChanged = { [weak self] in self?.updateAppearance() }
        let window = LightAppWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 653),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        window.title = title
        window.contentMinSize = NSSize(width: 780, height: 530)
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window
        LightAppWindowChrome.install(in: window, content: view, english: english, settings: { [weak self] in
            self?.connection.channel.send(Message("settings.open"))
        })
        WindowPlacement.remember(window)
        window.makeFirstResponder(view)
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            if let self, !ready { terminate() }
        }
    }

    private func isEntry(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        return url.resolvingSymlinksInPath().standardizedFileURL == entry?.standardizedFileURL
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allowed = !ready && navigationAction.targetFrame?.isMainFrame == true && isEntry(navigationAction.request.url)
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { terminate() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { terminate() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { terminate() }
    func windowWillClose(_ notification: Notification) { terminate() }
    func applicationWillTerminate(_ notification: Notification) { shutdown() }

    private func terminate() {
        guard !closing else { return }
        shutdown()
        NSApp.terminate(nil)
    }

    private func shutdown() {
        guard !closing else { return }
        closing = true
        #if DEBUG
        if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1" { testPasteboard.releaseGlobally() }
        #endif
        loading?.cancel()
        loading = nil
        for request in pending { connection.reply(request, "error", ["code": "load_failed"]) }
        pending.removeAll()
        web?.navigationDelegate = nil
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "computer")
        window?.delegate = nil
        window?.orderOut(nil)
        web = nil
        window = nil
    }

    private func updateAppearance() {
        if ready { send(configuration("appearance")) }
    }

    private func configuration(_ type: String) -> [String: Any] {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return ["type": type, "language": english ? "en" : "zh-CN", "theme": dark ? "dark" : "light"]
    }

    private func send(_ event: [String: Any], completion: (() -> Void)? = nil) {
        web?.callAsyncJavaScript("window.computerEvent(event)", arguments: ["event": event], in: nil, in: .page) {
            [weak self] result in
            guard let self, !closing else { return }
            if case .failure = result { terminate(); return }
            completion?()
        }
    }

    @objc private func refresh() {
        guard ready, !closing, loading == nil else { return }
        send(["type": "loading"])
        loading = Task { [weak self] in
            let snapshot = await Snapshot.read()
            guard !Task.isCancelled, let self, !closing else { return }
            let data = try? JSONEncoder().encode(snapshot)
            let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            send(["type": "snapshot", "data": object ?? [:]]) { [weak self] in self?.loading = nil }
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !closing, message.webView === web, message.frameInfo.isMainFrame, isEntry(message.frameInfo.request.url),
              let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
        switch action {
        case "ready" where !ready:
            var event = configuration("init")
            event["hideSensitive"] = hideSensitive
            send(event) { [weak self] in
                guard let self, !ready else { return }
                ready = true
                refresh()
                for request in pending { connection.reply(request, "opened", ["state": "opened"]) }
                pending.removeAll()
            }
        case "refresh" where ready:
            refresh()
        case "copy" where ready && loading == nil:
            guard let text = body["text"] as? String, !text.isEmpty, text.utf8.count <= 64_000 else {
                send(["type": "copied", "success": false])
                return
            }
            var pasteboard = NSPasteboard.general
            #if DEBUG
            if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1" { pasteboard = testPasteboard }
            #endif
            pasteboard.clearContents()
            send(["type": "copied", "success": pasteboard.setString(text, forType: .string)])
        default: break
        }
    }

    #if DEBUG
    lazy var testPasteboard = NSPasteboard.withUniqueName()
    #endif
}
