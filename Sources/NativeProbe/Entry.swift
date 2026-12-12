import AppKit
import ToolboxCore
import ToolboxUI

@main
final class ProbeApp: NSObject, NSApplicationDelegate {
    let connection = PluginConnection()
    var window: NSWindow?
    var otherWindow: NSWindow?
    let input = ProbeTextView(frame: .zero)
    let alternate = ProbeTextView(frame: .zero)
    let otherInput = ProbeTextView(frame: .zero)
    static func main() {
        let app = NSApplication.shared; let delegate = ProbeApp(); app.delegate = delegate
        app.setActivationPolicy(.accessory); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu(), root = NSMenuItem(), edit = NSMenuItem()
        root.submenu = NSMenu(); menu.addItem(root); edit.submenu = NSMenu(title: "Edit")
        for (title, action, key) in [("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] { edit.submenu?.addItem(withTitle: title, action: action, keyEquivalent: key) }
        menu.addItem(edit); NSApp.mainMenu = menu
        connection.receive = { [weak self] request in
            guard let self else { return }
            switch request.action {
            case "context": applyContext(request.values)
            case "open":
                let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
                window.title = "独立原生测试轻应用"; window.isReleasedWhenClosed = false
                input.isRichText = false; alternate.isRichText = false
                input.setAccessibilityIdentifier("zbox.synthetic.input"); alternate.setAccessibilityIdentifier("zbox.synthetic.alternate")
                func editor(_ text: NSTextView) -> NSScrollView {
                    let scroll = NSScrollView(); scroll.borderType = .bezelBorder; scroll.documentView = text; scroll.hasVerticalScroller = true
                    scroll.heightAnchor.constraint(equalToConstant: 70).isActive = true; text.isVerticallyResizable = true
                    text.autoresizingMask = [.width]; text.textContainer?.widthTracksTextView = true
                    return scroll
                }
                let first = editor(input), second = editor(alternate)
                let body = stack([
                    label("原生轻应用已就绪", size: 24, weight: .semibold),
                    label("此窗口属于独立进程，用于验证按需启动、故障隔离与退出回收。", secondary: true),
                    first, second,
                    ActionButton("关闭轻应用") { NSApp.terminate(nil) }
                ])
                first.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true; second.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
                fill(body, in: window.contentView!, inset: 28)
                self.window = window; window.center(); WindowPlacement.remember(window)
                window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
                connection.reply(request, "opened")
            case "crash": abort()
            case "window.info" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
                let window = request.values["other"] == "true" ? otherWindow : self.window
                let r = window?.frame ?? .zero
                let work = (window?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
                connection.reply(request, "window", ["x": String(Double(r.minX)), "y": String(Double(r.minY)), "width": String(Double(r.width)), "height": String(Double(r.height)), "minimized": String(window?.isMiniaturized ?? false), "active": String(NSApp.isActive), "text": input.string, "alternateText": alternate.string, "otherText": otherInput.string, "pastes": String(input.pastes), "alternatePastes": String(alternate.pastes), "otherPastes": String(otherInput.pastes), "sends": String(input.sends + alternate.sends + otherInput.sends), "workX": String(Double(work.minX)), "workY": String(Double(work.minY)), "workWidth": String(Double(work.width)), "workHeight": String(Double(work.height)), "screenCount": String(NSScreen.screens.count)])
            case "window.focus" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
                window?.deminiaturize(nil); NSApp.unhide(nil); window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(input); NSApp.activate(ignoringOtherApps: true); connection.reply(request)
            case "field.clear" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
                input.string = ""; alternate.string = ""; input.pastes = 0; alternate.pastes = 0; input.sends = 0; alternate.sends = 0; connection.reply(request)
            case "field.alternate" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
                window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(alternate); NSApp.activate(ignoringOtherApps: true); connection.reply(request)
            case "window.other" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
                var style: NSWindow.StyleMask = [.titled, .closable]
                if request.values["resizable"] == "true" { style.insert(.resizable) }
                let other = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 400, height: 240), styleMask: style, backing: .buffered, defer: false)
                other.isReleasedWhenClosed = false; other.title = "Synthetic alternate window"
                otherInput.frame = other.contentView!.bounds; otherInput.isRichText = false; otherInput.autoresizingMask = [.width, .height]; other.contentView = otherInput
                other.makeKeyAndOrderFront(nil); other.makeFirstResponder(otherInput); otherWindow = other; connection.reply(request)
            case "window.close" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1": window?.close(); window = nil; connection.reply(request)
            case "window.move" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
                window?.setFrameOrigin(NSPoint(x: 90, y: 130)); connection.reply(request)
            case "window.minimize" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1": window?.miniaturize(nil); connection.reply(request)
            case "stop": connection.reply(request); NSApp.terminate(nil)
            default: connection.reply(request, "error", ["code": "unknown_action"])
            }
        }
        connection.start()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

final class ProbeTextView: NSTextView {
    var pastes = 0
    var sends = 0
    override func paste(_ sender: Any?) { pastes += 1; super.paste(sender) }
    override func insertNewline(_ sender: Any?) { sends += 1; super.insertNewline(sender) }
}
