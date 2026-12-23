import AppKit
import ToolboxCore
import ToolboxUI

extension HostApp {
    func quickAppName(_ id: String) -> String {
        guard PluginRuntime.isLocal(id) else { return runtime.names[id] ?? id }
        let language = context["language"] ?? "zh-CN"
        let name = runtime.manifests[id]?.localizedName(language) ?? id
        let short = name.count > 26 ? String(name.prefix(25)) + "…" : name
        return short + (language == "en" ? " · Local" : " · 本地")
    }

    func launchHomeTool(_ id: String) {
        guard runtime.states[id]?.installed == true else { return }
        if PluginRuntime.isLocal(id), runtime.manifests[id] == nil { showWindow(); window?.navigate("details:" + id); return }
        if HostTools.entry(id) == .settings { showWindow(); window?.navigate(id); return }
        guard runtime.states[id]?.enabled == true else { return }
        if id == "official.screenshot" { capture() }
        // 贴图展示 is a window entry: show clipboard images or focus the empty-state window.
        else if id == "official.pin" { pinClipboard() }
        else { openTool(id) }
    }
    func showRecentTools() {
        let usage: [String: Date]
        do { usage = try runtime.usage.lastUsedDates() }
        catch { showError(error.localizedDescription); return }
        let ids = preferences.order.filter { runtime.states[$0]?.installed == true && runtime.states[$0]?.enabled == true && usage[$0] != nil }
            .sorted { usage[$0]! > usage[$1]! }
        showQuickList(context["language"] == "en" ? "Recent light apps" : "最近使用的轻应用", rows: ids.map { id in
            (quickAppName(id), { [weak self] in self?.launchHomeTool(id) })
        })
    }
    func showOpenWindows() {
        let request = UUID(); windowListRequest = request
        let runs = runtime.runs.filter { $0.value.process.isRunning && !$0.value.stopping }
        guard !runs.isEmpty else { showQuickList("已打开的轻应用窗口", rows: []); return }
        var pending = runs.count, rows: [(String, () -> Void)] = []
        for (id, run) in runs {
            run.send(Message("windows.list"), timeout: 3) { [weak self, weak run] message in
                guard let self, windowListRequest == request else { return }
                if message.action == "windows", let raw = message.values["windows"]?.data(using: .utf8), let windows = try? JSONDecoder().decode([[String: String]].self, from: raw) {
                    for item in windows {
                        guard let number = item["id"] else { continue }
                        let name = quickAppName(id), title = item["title"] ?? ""
                        rows.append((title.isEmpty || title == name ? name : name + " · " + title, { [weak run] in run?.send(Message("windows.focus", ["id": number])) }))
                    }
                }
                pending -= 1
                if pending == 0 { showQuickList(context["language"] == "en" ? "Open light app windows" : "已打开的轻应用窗口", rows: rows.sorted { $0.0 < $1.0 }) }
            }
        }
    }
    private func showQuickList(_ title: String, rows: [(String, () -> Void)]) {
        toolListPanel?.close()
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: min(520, max(180, 90 + rows.count * 42))), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = title; panel.isReleasedWhenClosed = false
        let root = Surface(Style.canvas), list = stack([], spacing: 6), document = PageView()
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        document.translatesAutoresizingMaskIntoConstraints = false; fill(list, in: document, inset: 16); scroll.documentView = document
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true; fill(scroll, in: root)
        if rows.isEmpty { list.addArrangedSubview(label(context["language"] == "en" ? "No items yet" : "暂无记录", secondary: true)) }
        for (title, action) in rows {
            let button = ActionButton(title) { [weak panel] in panel?.orderOut(nil); action() }
            button.alignment = .left; button.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true; list.addArrangedSubview(button)
        }
        panel.contentView = root; panel.center(); panel.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); toolListPanel = panel
    }
    func synchronizeFloatingLauncher() {
        guard preferences.floatingLauncher == true else { floatingLauncher?.close(); floatingLauncher = nil; return }
        if floatingLauncher == nil { floatingLauncher = FloatingLauncher(host: self) }
        floatingLauncher?.orderFrontRegardless()
    }
}

final class FloatingLauncher: NSPanel {
    init(host: HostApp) {
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        super.init(contentRect: CGRect(x: screen.maxX - 56, y: screen.midY, width: 44, height: 44), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "ZBox"; level = .floating; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false; isReleasedWhenClosed = false; isOpaque = false; backgroundColor = .clear; hasShadow = true
        contentView = FloatingLauncherView(host: host)
        WindowPlacement.remember(self, key: "desktop-float", directory: host.runtime.dataRoot.appendingPathComponent("window-state"), centerOnFirstUse: false)
    }
}
private final class FloatingLauncherView: NSView {
    weak var host: HostApp?
    private var origin = CGPoint.zero, anchor = CGPoint.zero
    private var moved = false, held = false
    private var hold: DispatchWorkItem?
    init(host: HostApp) { self.host = host; super.init(frame: .zero); registerForDraggedTypes([.fileURL]); toolTip = "点击打开 ZBox · 拖动移动 · 长按截图 · 拖入文件"; setAccessibilityRole(.button); setAccessibilityLabel("打开 ZBox") }
    required init?(coder: NSCoder) { fatalError() }
    deinit { hold?.cancel() }
    override func draw(_ dirtyRect: NSRect) {
        Style.surface.setFill(); NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
        Assets.image("brand/logo-128.png")?.draw(in: bounds.insetBy(dx: 9, dy: 9))
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { host?.showWindow(); return true }
    override func mouseDown(with event: NSEvent) {
        origin = window?.frame.origin ?? .zero; anchor = NSEvent.mouseLocation; moved = false; held = false
        let work = DispatchWorkItem { [weak self] in
            guard let self, !moved else { return }; held = true; window?.orderOut(nil); host?.capture()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.window?.orderFrontRegardless() }
        }
        hold = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }
    override func mouseDragged(with event: NSEvent) {
        let point = NSEvent.mouseLocation
        guard hypot(point.x - anchor.x, point.y - anchor.y) > 4 else { return }
        moved = true; hold?.cancel(); window?.setFrameOrigin(CGPoint(x: origin.x + point.x - anchor.x, y: origin.y + point.y - anchor.y))
    }
    override func mouseUp(with event: NSEvent) {
        hold?.cancel()
        if !moved && !held { host?.showWindow() }
    }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for (title, action) in [("最近使用", #selector(recent)), ("已打开窗口", #selector(openWindows)), ("隐藏浮窗", #selector(hideLauncher))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func recent() { host?.showRecentTools() }
    @objc private func openWindows() { host?.showOpenWindows() }
    @objc private func hideLauncher() { host?.preferences.floatingLauncher = false; host?.savePreferences() }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        let menu = NSMenu()
        let actions: [(String, () -> Void)] = [
            ("打开文件", { urls.forEach { NSWorkspace.shared.open($0) } }),
            ("在访达中显示", { NSWorkspace.shared.activateFileViewerSelecting(urls) }),
            ("复制路径", { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string) })
        ]
        var handlers: [DropAction] = []
        for (title, action) in actions {
            let handler = DropAction(action); handlers.append(handler)
            let item = NSMenuItem(title: title, action: #selector(DropAction.runAction), keyEquivalent: ""); item.target = handler; menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: bounds.maxY), in: self)
        withExtendedLifetime(handlers) {}; return true
    }
}
private final class DropAction: NSObject {
    let invoke: () -> Void
    init(_ action: @escaping () -> Void) { invoke = action }
    @objc func runAction() { invoke() }
}
