import AppKit
import PromptLibraryCore
import SwiftUI
import ToolboxCore
import ToolboxUI

@main @MainActor
final class PromptLibraryApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let connection = PluginConnection()
    private var window: LightAppWindow?
    private var chrome: LightAppWindowChrome?
    private var monitor: Any?
    private let model = LibraryModel(root: ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"]
        .map { URL(fileURLWithPath: $0, isDirectory: true).deletingLastPathComponent() })
    private var stopping = false

    static func main() {
        let app = NSApplication.shared, delegate = PromptLibraryApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.countChanged = { [weak self] in self?.connection.channel.send(Message("prompts.changed")) }
        connection.receive = { [weak self] message in self?.receive(message) }
        connection.inspect = { [weak self] in self?.metrics ?? [:] }
        connection.start()
    }

    private var metrics: [String: String] {
        ["windows": window?.isVisible == true ? "1" : "0", "windowNumber": window.map { String($0.windowNumber) } ?? "",
         "count": String(model.library.prompts.count), "visible": String(model.visible.count), "market": String(model.market),
         "start": model.startStarred ? "star" : "all", "dirty": String(model.dirty), "readFailed": String(model.readFailed)]
    }

    private func receive(_ message: Message) {
        switch message.action {
        case "context":
            applyContext(message.values)
            model.skin = Style.skin
            model.english = message.values["language"] == "en"
            window?.title = model.t("提示词库", "Prompt Library")
            chrome?.update(english: model.english)
            installMenu()
        case "settings":
            model.startStarred = message.values["start"] == "star"
        case "open":
            guard message.values.isEmpty else { connection.reply(message, "error", ["code": "invalid_arguments"]); return }
            open()
            connection.reply(message, "opened", ["state": "opened"])
            return
        case "prepareClose":
            let allowed = mayClose(decision: message.values["decision"])
            connection.reply(message, "close.prepared", ["allowed": String(allowed)])
            return
        case "prompt-library.test" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
            test(message)
            return
        case "stop":
            stopping = true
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
        app.addItem(withTitle: model.t("退出提示词库", "Quit Prompt Library"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: model.t("编辑", "Edit")), editItem = NSMenuItem()
        menu.addItem(editItem)
        editItem.submenu = edit
        edit.addItem(withTitle: model.t("撤销", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: model.t("重做", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: model.t("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: model.t("复制", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: model.t("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: model.t("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = menu
    }

    private func open() {
        if window == nil {
            model.load()
            let view = NSHostingView(rootView: LibraryView(model: model))
            view.sizingOptions = []
            view.frame = NSRect(x: 0, y: 0, width: 1152, height: 702)
            let value = LightAppWindow(contentRect: view.frame, styleMask: [.closable, .miniaturizable, .resizable, .titled],
                                       backing: .buffered, defer: false)
            value.title = model.t("提示词库", "Prompt Library")
            value.contentMinSize = CGSize(width: 900, height: 556)
            value.isReleasedWhenClosed = false
            value.delegate = self
            window = value
            chrome = LightAppWindowChrome.install(in: value, content: view, english: model.english) { [weak self] in
                self?.connection.channel.send(Message("settings.open"))
            }
            WindowPlacement.remember(value)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window, self.handle(event) else { return event }
                return nil
            }
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func handle(_ event: NSEvent) -> Bool {
        let editor = window?.firstResponder as? NSTextView
        guard !model.readFailed, model.editor == nil, editor?.hasMarkedText() != true else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f", "k":
                model.market = false
                model.searching = true
                DispatchQueue.main.async { [weak self] in (self?.window?.firstResponder as? NSTextView)?.selectAll(nil) }
            case "n": model.create()
            case "e" where !model.market:
                if let prompt = model.current { model.edit(prompt) }
            default:
                guard [36, 76].contains(event.keyCode), !model.market else { return false }
                model.copy()
            }
            return true
        }
        guard flags.isEmpty else { return false }
        if event.keyCode == 53 {
            if model.market { model.market = false }
            else if model.searching && model.filtering { model.clearFilters() }
            else if editor != nil || model.searching { model.searching = false; window?.makeFirstResponder(nil) }
            else if model.filtering { model.clearFilters() }
            else { window?.performClose(nil) }
            return true
        }
        guard !model.market, editor == nil || model.searching else { return false }
        switch event.keyCode {
        case 125, 126: model.move(event.keyCode == 125 ? 1 : -1)
        case 36, 76:
            guard model.searching else { return false }
            model.searching = false; window?.makeFirstResponder(nil)
        default: return false
        }
        return true
    }

    private func mayClose(decision: String? = nil) -> Bool {
        guard !stopping && model.dirty else { return true }
        if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let decision { return decision == "discard" }
        return presentReminder(title: model.t("放弃这次修改？", "Discard changes?"),
                               message: model.t("关闭窗口后，尚未保存的内容会丢失。", "If you close this window, your unsaved edits will be lost."),
                               primary: model.t("继续编辑", "Keep editing"), secondary: model.t("放弃并关闭", "Discard and close"))
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { mayClose() }
    func windowWillClose(_ notification: Notification) {
        stopping = true
        connection.channel.send(Message("usage.closed"))
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        mayClose() ? .terminateNow : .terminateCancel
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    private func test(_ request: Message) {
        guard let window else { connection.reply(request, "error"); return }
        let input = request.values
        if let scope = input["scope"] { model.show(scope == "star" ? .starred : scope == "recent" ? .recent : .all) }
        if let id = input["group"].flatMap(UUID.init(uuidString:)) { model.show(.group(id)) }
        if let tag = input["tag"] { model.toggle(tag) }
        if let query = input["query"] { model.query = query }
        if let step = input["move"].flatMap(Int.init) { model.move(step > 0 ? 1 : -1) }
        if let market = input["market"] { model.market = market == "true" }
        switch input["editor"] {
        case "new": model.create()
        case "edit": if let p = model.current { model.edit(p) }
        case "collect": model.create(source: "https://www.aishort.top/")
        case "group": model.editor = .group(nil)
        case "cancel": model.dismiss()
        default: break
        }
        if let dirty = input["dirty"], model.editor != nil { model.dirty = dirty == "true" }
        if let raw = input["save"] {
            guard let entry = try? JSONDecoder().decode(Prompt.self, from: Data(raw.utf8)), model.save(entry, group: nil) == nil else {
                connection.reply(request, "error"); return
            }
        }
        if let raw = input["fill"], let id = model.selection {
            model.values[id] = try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8))
        }
        var result = metrics
        if let mode = input["copy"] {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            model.copy(template: mode == "raw", to: board)
            result["copied"] = board.string(forType: .string) ?? ""
        }
        connection.reply(request, "ok", result)
        if input["close"] == "true" { window.performClose(nil) }
    }
}
