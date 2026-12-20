import AppKit
import HotNewsCore
import SwiftUI
import ToolboxCore
import ToolboxUI

@main @MainActor
final class HotNewsApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let connection = PluginConnection()
    private var window: LightAppWindow?
    private var chrome: LightAppWindowChrome?
    private var monitor: Any?
    private let model = NewsModel(root: ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"]
        .map { URL(fileURLWithPath: $0, isDirectory: true).deletingLastPathComponent() })

    static func main() {
        let app = NSApplication.shared, delegate = HotNewsApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.openSettings = { [weak self] in self?.connection.channel.send(Message("settings.open")) }
        connection.receive = { [weak self] message in self?.receive(message) }
        connection.inspect = { [weak self] in
            guard let self else { return [:] }
            return ["windows": window?.isVisible == true ? "1" : "0",
                    "windowNumber": window.map { String($0.windowNumber) } ?? "",
                    "feeds": model.enabled.map(\.rawValue).joined(separator: ","),
                    "loading": String(!model.loading.isEmpty),
                    "failed": model.failures.map(\.rawValue).sorted().joined(separator: ","),
                    "count": String(model.boards.values.reduce(0) { $0 + $1.items.count })]
        }
        connection.start()
    }

    private func receive(_ message: Message) {
        switch message.action {
        case "context":
            applyContext(message.values)
            model.skin = Style.skin
            model.english = message.values["language"] == "en"
            window?.title = model.t("热点新闻", "Trending News")
            chrome?.update(english: model.english)
            installMenu()
        case "settings": model.apply(message.values)
        case "open":
            guard message.values.isEmpty else {
                connection.reply(message, "error", ["code": "invalid_arguments"])
                return
            }
            open()
            connection.reply(message, "opened", ["state": "opened"])
            return
        case "prepareClose":
            connection.reply(message, "close.prepared", ["allowed": "true"])
            return
        case "hot-news.test" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
            guard let window else { connection.reply(message, "error"); return }
            if let layout = message.values["view"] {
                let feed = message.values["feed"].flatMap(FeedID.init(rawValue:))
                model.present(list: layout == "list", feed: feed)
            }
            if let query = message.values["query"] { model.query = query }
            let rows = model.visibleStories
            var result = ["visible": String(rows.count)]
            if let start = message.values["postsFrom"].flatMap(Int.init), rows.indices.contains(start), model.selected == .x {
                // X has no on-disk board. Page the test response to stay within the IPC message limit.
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                if let data = try? encoder.encode(rows.dropFirst(start).prefix(8).map(\.item)) {
                    result["posts"] = String(decoding: data, as: UTF8.self)
                }
            }
            connection.reply(message, "ok", result)
            if message.values["close"] == "true" { window.performClose(nil) }
            return
        case "stop":
            model.stop()
            connection.reply(message)
            NSApp.terminate(nil)
            return
        default:
            connection.reply(message, "error", ["code": "unknown_action"])
            return
        }
        connection.reply(message)
    }

    private func installMenu() {
        let menu = NSMenu(), item = NSMenuItem(), app = NSMenu()
        menu.addItem(item)
        item.submenu = app
        app.addItem(withTitle: model.t("关闭", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: model.t("退出热点新闻", "Quit Trending News"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: model.t("编辑", "Edit")), editItem = NSMenuItem()
        menu.addItem(editItem)
        editItem.submenu = edit
        edit.addItem(withTitle: model.t("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: model.t("复制", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: model.t("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: model.t("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = menu
    }

    private func open() {
        if window == nil {
            let view = NSHostingView(rootView: NewsView(model: model))
            view.sizingOptions = []
            view.frame = NSRect(x: 0, y: 0, width: 1152, height: 700)
            let value = LightAppWindow(contentRect: view.frame, styleMask: [.closable, .miniaturizable, .resizable, .titled],
                                       backing: .buffered, defer: false)
            value.title = model.t("热点新闻", "Trending News")
            value.contentMinSize = CGSize(width: 740, height: 478)
            value.isReleasedWhenClosed = false
            value.delegate = self
            window = value
            chrome = LightAppWindowChrome.install(in: value, content: view, english: model.english, settings: model.openSettings)
            WindowPlacement.remember(value)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window, self.handle(event) else { return event }
                return nil
            }
            model.open()
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let editor = window?.firstResponder as? NSTextView
        guard editor?.hasMarkedText() != true else { return false }
        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f":
                model.focusSearch = true
                editor?.selectAll(nil)
            case "r": model.refresh(model.enabled)
            default: return false
            }
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 53:
            if !model.query.isEmpty { model.query = "" }
            else if model.list { model.present(list: false) }
            else { model.cursor = nil; model.focusSearch = false }
        case 125, 126: model.move(event.keyCode == 125 ? 1 : -1, across: false)
        case 123, 124:
            guard !model.list, editor == nil || (model.query.isEmpty && model.cursor != nil) else { return false }
            model.move(event.keyCode == 124 ? 1 : -1, across: true)
        case 36, 76:
            guard model.cursor != nil || editor != nil else { return false }
            model.activate()
        default: return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        connection.channel.send(Message("usage.closed"))
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        model.stop()
    }
}
