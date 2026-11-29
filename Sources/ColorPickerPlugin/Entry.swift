import AppKit
import ScreenCaptureKit
import ToolboxCore
import ToolboxUI

@main
final class ColorPickerApp: NSObject, NSApplicationDelegate {
    let connection = PluginConnection()
    var settings = ColorPickerSettings()
    var context: [String: String] = [:]
    var panels: [PickerPanel] = []
    var state = "idle"
    var displayObserver: NSObjectProtocol?

    static func main() {
        let app = NSApplication.shared, delegate = ColorPickerApp()
        app.delegate = delegate; app.setActivationPolicy(.accessory); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        connection.receive = { [weak self] in self?.receive($0) }
        connection.inspect = { [weak self] in
            guard let self else { return [:] }
            let view = (panels.first(where: { $0.isKeyWindow }) ?? panels.first)?.contentView as? PickerView
            return ["state": state, "panels": String(panels.count), "hex": view?.color.hex ?? "", "format": settings.format,
                    "pixel": view.map { "\(Int($0.pixel.x)),\(Int($0.pixel.y))" } ?? ""]
        }
        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.finish() }
        connection.start()
    }
    func receive(_ message: Message) {
        switch message.action {
        case "context":
            context = message.values; applyContext(context)
            panels.compactMap { $0.contentView as? PickerView }.forEach { $0.english = context["language"] == "en"; $0.needsDisplay = true }
        case "settings":
            settings = ColorPickerSettings(message.values)
            panels.compactMap { $0.contentView as? PickerView }.forEach { $0.settings = settings; $0.needsDisplay = true }
        case "open":
            guard message.values.isEmpty else { connection.reply(message, "error", ["code": "invalid_arguments"]); return }
            guard state == "idle" else { connection.reply(message, "ok", ["state": state]); return }
            begin(message)
        case "prepareClose": connection.reply(message, "close.prepared", ["allowed": "true"])
        case "stop": connection.reply(message); finish()
        default: connection.reply(message, "error", ["code": "unknown_action"])
        }
    }
    func begin(_ request: Message) {
        state = "preparing"
        Task { @MainActor [self] in
            do {
                // Allow the host settings window to leave the compositor before taking the snapshot.
                try await Task.sleep(nanoseconds: 150_000_000)
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                var captures: [(NSScreen, CGImage)] = []
                for screen in NSScreen.screens {
                    let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                    guard let display = content.displays.first(where: { $0.displayID == id }) else { throw WireError.invalid }
                    let filter = SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID == getpid() }, exceptingWindows: [])
                    let config = SCStreamConfiguration()
                    config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
                    config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
                    config.showsCursor = false; config.captureResolution = .best
                    config.colorSpaceName = CGColorSpace.sRGB
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    captures.append((screen, image))
                }
                guard state == "preparing", !captures.isEmpty else { return }
                for (screen, image) in captures {
                    let view = try PickerView(screen: screen, image: image, settings: settings, english: context["language"] == "en")
                    view.pick = { [weak self] color in self?.copy(color) }
                    view.cancel = { [weak self] in self?.finish() }
                    let panel = PickerPanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                    panel.level = .screenSaver; panel.hidesOnDeactivate = false; panel.hasShadow = false
                    panel.isReleasedWhenClosed = false; panel.acceptsMouseMovedEvents = true
                    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                    panel.contentView = view; panel.makeFirstResponder(view); panels.append(panel)
                }
                panels.forEach { $0.orderFrontRegardless() }
                let panel = panels.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? panels[0]
                panel.makeKey(); NSApp.activate(ignoringOtherApps: true)
                if let view = panel.contentView as? PickerView { view.update(at: panel.mouseLocationOutsideOfEventStream) }
                state = "picking"; connection.reply(request, "opened", ["state": state])
            } catch {
                guard state == "preparing" else { return }
                let message = context["language"] == "en"
                    ? "Could not read the screen. Allow Screen Recording for ColorPickerPlugin in System Settings and retry."
                    : "无法读取屏幕。请在系统设置的“屏幕录制”中允许 ColorPickerPlugin 后重试。"
                connection.reply(request, "error", ["code": "capture_failed", "message": message])
                finish()
            }
        }
    }
    func copy(_ color: ScreenColor) {
        guard state == "picking" else { return }
        let text = color.text(settings)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        connection.channel.send(Message("color.copied", ["text": text, "hex": color.hex, "rgb": color.rgb, "hsl": color.hsl]))
        finish()
    }
    func finish() {
        state = "closed"
        panels.forEach { $0.orderOut(nil); $0.close() }; panels.removeAll()
        connection.channel.send(Message("usage.closed")); NSApp.terminate(nil)
    }
    func applicationWillTerminate(_ notification: Notification) {
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        panels.forEach { $0.orderOut(nil) }
    }
}

final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func becomeKey() { super.becomeKey(); contentView?.needsDisplay = true }
    override func resignKey() { super.resignKey(); contentView?.needsDisplay = true }
}
