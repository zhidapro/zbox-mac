import AppKit
import ToolboxCore
import ToolboxUI
import ScreenshotSupport

enum ScreenshotExport {
    static func prepare(_ image: CGImage, action: String, settings: ScreenshotSettings, isLongCapture: Bool = false,
                        store: ScreenshotBackgroundStore = ScreenshotBackgroundStore()) throws -> (image: CGImage, png: Data) {
        let result: CGImage
        if action == "copy" || action == "save" {
            var settings = settings
            if isLongCapture { settings.background = nil }
            let background = try settings.backgroundFile.map { try store.load($0) }
            result = try ScreenshotComposition.render(image, settings: settings, background: background)
        } else { result = image }
        guard let png = ScreenshotPNG.data(result) else { throw ScreenshotCompositionError.allocationFailed }
        return (result, png)
    }
}

@main
final class ScreenshotApp: NSObject, NSApplicationDelegate {
    let connection = PluginConnection()
    let session = CaptureSession()
    var request: Message?
    var started = 0.0
    var pinAuthorized = false
    let capturePin = Bundle.main.bundleIdentifier == "com.zhida.prototype.capture-pin"
    var pins: [CapturePinWindow] = []
    var english = false
    var saveDirectory: String?
    var outputSettings = ScreenshotSettings()
    private var hintSavePending = false
    private var exportTask: Task<(image: CGImage, png: Data), Error>?

    static func main() {
        let app = NSApplication.shared; let delegate = ScreenshotApp(); app.delegate = delegate
        app.setActivationPolicy(.accessory); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        connection.receive = { [weak self] in self?.receive($0) }
        connection.inspect = { [weak self] in
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
            var values = ["panels": String(self?.session.panels.count ?? 0), "onScreenPanels": String(windows.filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid() }.count)]
            if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let editor = self?.session.editors.first {
                values.merge(editor.testingState()) { _, new in new }
            }
            values["pins"] = String(self?.pins.count ?? 0)
            values["visiblePins"] = String(self?.pins.filter(\.isVisible).count ?? 0)
            values["pinFrames"] = self?.pins.map { "\($0.frame.minX),\($0.frame.minY),\($0.frame.width),\($0.frame.height)" }.joined(separator: ";") ?? ""
            return values
        }
        session.onReady = { [weak self] in self?.ready() }
        session.onCancel = { [weak self] in
            if let self, !capturePin, let request = self.request { self.connection.reply(request, "cancelled") }
            self?.exportTask?.cancel(); self?.exportTask = nil
            self?.request = nil
            self?.pins.forEach { $0.orderFrontRegardless() }
            if self?.pins.isEmpty != false { NSApp.terminate(nil) }
            else { self?.pins.last?.makeKey() }
        }
        session.onOutput = { [weak self] image, action in self?.output(image, action: action) }
        session.onResultClosed = { [weak self] action in
            guard let self else { return }
            if let request { connection.reply(request, "completed", ["output": action]) }
            request = nil; NSApp.terminate(nil)
        }
        session.onError = { [weak self] error in self?.failed(error) }
        session.onEffectsError = { [weak self] error in self?.effectsFailed(error) }
        session.onScrollStep = { [weak self] rect in
            guard let self, !capturePin, let request else { return }
            connection.reply(request, "capture.scroll", ScreenRegion.encode(rect))
        }
        session.onHideHint = { [weak self] in
            guard let self, !hintSavePending else { return }
            hintSavePending = true; session.effects.settings.showToolbarHint = false
            session.effects.changed?()
            connection.channel.send(Message("settings.patch", ["showToolbarHint": "false"]))
        }
        connection.start()
    }
    func receive(_ message: Message) {
        switch message.action {
        case "context":
            applyContext(message.values); english = message.values["language"] == "en"; session.english = english
        case "settings":
            saveDirectory = message.values["saveDirectory"]
            outputSettings = ScreenshotSettings(message.values); session.translationProvider = outputSettings.translationProvider
            hintSavePending = false
            do { try session.effects.updateSettings(outputSettings) } catch { effectsFailed(error) }
        case "settings.error":
            guard hintSavePending else { return }; hintSavePending = false
            session.effects.settings.showToolbarHint = outputSettings.showToolbarHint; session.effects.changed?()
            session.setVisible(false)
            _ = presentReminder(title: english ? "Unable to save preference" : "无法保存设置",
                                message: message.values["message"] ?? (english ? "Please try again." : "请重试。"), primary: english ? "Back to capture" : "返回截图")
            session.setVisible(true)
        case "open" where capturePin:
            guard request == nil else {
                session.setVisible(true)
                connection.reply(message, "ok", ["state": session.panels.isEmpty ? "preparing" : "selecting"]); return
            }
            pins.forEach { $0.orderOut(nil) }
            request = message; started = monotonicMS(); session.pinOnSelection = true
            session.begin()
        case "capture", "exercise":
            guard request == nil else { connection.reply(message, "error", ["code": "busy"]); return }
            request = message; started = monotonicMS(); session.begin(mode: message.values["mode"] ?? "region")
        case "export": session.editors.first(where: { !$0.selection.isEmpty })?.finish(message.values["output"] ?? "pin")
        case "capture.scrollDenied":
            DispatchQueue.main.async { [weak self] in
                guard let self, let request, request.id == message.values["capture"] else { return }
                session.editors.first(where: { $0.longCapture != nil })?.longCapture?.scrollDenied()
            }
        case "pin.authorized":
            pinAuthorized = message.values["allowed"] == "true"
            if pinAuthorized { session.editors.first(where: { !$0.selection.isEmpty })?.finish("pin") }
        case "screenshot.test":
            guard ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let editor = session.editors.first else { connection.reply(message, "error"); return }
            if message.values["colorPanelMode"] == "rgb", NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.mode = .RGB }
            if let path = message.values["renderPath"], let image = editor.rendered() {
                do { try writePNG(image, to: URL(fileURLWithPath: path)) } catch { connection.reply(message, "error"); return }
            }
            connection.reply(message, "state", editor.testingState())
        case "stop":
            exportTask?.cancel(); exportTask = nil
            session.close(); pins.forEach { $0.onClose = nil; $0.close() }; pins.removeAll()
            connection.reply(message); NSApp.terminate(nil)
        case "cancel": session.cancel()
        default: connection.reply(message, "error", ["code": "unknown_action"])
        }
    }
    func ready() {
        guard let request else { return }
        if capturePin { connection.reply(request, "opened", ["state": "selecting"]); return }
        connection.reply(request, "overlay.ready", processMetrics().merging([
            "elapsedMS": String(monotonicMS() - started), "screens": String(session.editors.count),
            "bundleID": Bundle.main.bundleIdentifier ?? "unknown", "preflightGranted": String(CGPreflightScreenCaptureAccess()),
            "displayPixels": session.editors.map { "\($0.display.image.width)x\($0.display.image.height)" }.joined(separator: ",")
        ]) { _, new in new })
        if request.action == "exercise", let editor = session.editors.first {
            if request.values["mode"] == "window", let rawID = request.values["windowID"], let id = UInt32(rawID) {
                Task { @MainActor in
                    do {
                        let content = try await CaptureBackend.content()
                        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw WireError.invalid }
                        try await editor.selectWindow(window)
                        editor.finish(request.values["output"] ?? "pin")
                    } catch { self.failed(error) }
                }
                return
            }
            let mode = request.values["mode"] ?? "region"
            if mode == "display" { editor.selection = editor.bounds }
            else {
                editor.selection = CGRect(x: 120, y: 180, width: 640, height: 360).intersection(editor.bounds)
            }
            if request.values["annotate"] != "false" {
                let origin = editor.selection.origin
                editor.append(Annotation(tool: "rectangle", start: CGPoint(x: origin.x + 20, y: origin.y + 20), end: CGPoint(x: origin.x + 210, y: origin.y + 90)))
                editor.append(Annotation(tool: "arrow", start: CGPoint(x: origin.x + 40, y: origin.y + 120), end: CGPoint(x: origin.x + 220, y: origin.y + 160)))
                editor.append(Annotation(tool: "text", start: CGPoint(x: origin.x + 40, y: origin.y + 185), end: CGPoint(x: origin.x + 450, y: origin.y + 215), text: "ZBox · Screenshot → Pin", style: .defaults(for: "text")))
                editor.append(Annotation(tool: "mosaic", start: CGPoint(x: origin.x + 280, y: origin.y + 30), end: CGPoint(x: origin.x + 380, y: origin.y + 100)))
                editor.undoAnnotation(); editor.redoAnnotation()
            }
            editor.needsDisplay = true; editor.needsLayout = true
            if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", request.values["hold"] == "true" { return }
            // A display pass separates overlay readiness from the export path.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { editor.finish(request.values["output"] ?? "pin") }
        }
    }
    func output(_ image: CGImage, action: String) {
        guard let request, exportTask == nil else { return }
        if capturePin {
            guard let editor = session.editors.first(where: { !$0.selection.isEmpty }) else { return }
            let rect = editor.selection.offsetBy(dx: editor.display.screen.frame.minX, dy: editor.display.screen.frame.minY)
            session.close(); self.request = nil
            let pin = CapturePinWindow(image: image, rect: rect, english: english)
            pin.onClose = { [weak self, weak pin] in
                guard let self else { return }
                pins.removeAll { $0 === pin }
                if pins.isEmpty && self.request == nil { NSApp.terminate(nil) }
                else { pins.last?.makeKey() }
            }
            pins.append(pin); pins.forEach { $0.orderFrontRegardless() }
            pin.makeKey(); pin.makeFirstResponder(pin.contentView)
            return
        }
        if action == "pin", !pinAuthorized {
            connection.reply(request, "pin.request"); return
        }
        var destination: URL?
        if action == "save" {
            if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let path = request.values["testSavePath"] {
                destination = URL(fileURLWithPath: path)
            } else {
            let panel = NSSavePanel(); panel.allowedContentTypes = [.png]
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            do { panel.directoryURL = try session.effects.preferredSaveDirectory(fallback: saveDirectory) }
            catch {
                session.setVisible(false)
                _ = presentReminder(title: english ? "Unable to save image" : "无法保存图片", message: error.localizedDescription, primary: english ? "Back" : "返回")
                session.setVisible(true); return
            }
            if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let directory = request.values["testDialogDirectory"] {
                panel.directoryURL = URL(fileURLWithPath: directory)
            }
            panel.nameFieldStringValue = Self.defaultFilename()
            session.setVisible(false)
            let response = panel.runModal()
            session.setVisible(true)
            guard response == .OK else { return }; destination = panel.url
            }
        } else if action == "pin" { destination = request.values["artifact"].map { URL(fileURLWithPath: $0) } }
        let settings = session.effects.effectiveSettings, target = destination
        let isLongCapture = session.editors.contains { $0.longCapture != nil }
        // Returning to the paste target must mean the clipboard is ready, even for slow PNG exports.
        if action != "copy" { session.setVisible(false) }
        let job = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let result = try ScreenshotExport.prepare(image, action: action, settings: settings, isLongCapture: isLongCapture)
            try Task.checkCancellation()
            if let target { try result.png.write(to: target, options: .atomic) }
            return result
        }
        exportTask = job
        Task { @MainActor [weak self] in
            let result = await job.result
            guard let self, !job.isCancelled, self.request?.id == request.id else { return }
            exportTask = nil
            switch result {
            case .success(let output):
                if action == "save", let target {
                    do { try session.effects.rememberSavedFile(target) }
                    catch {
                        _ = presentReminder(title: english ? "Screenshot saved" : "截图已保存",
                                            message: english ? "The image was saved, but its folder could not be remembered: \(error.localizedDescription)" : "图片已保存，但无法记住此次保存目录：\(error.localizedDescription)",
                                            primary: english ? "Done" : "完成")
                    }
                }
                if action == "copy" {
                    let pasteboard = NSPasteboard.general; pasteboard.clearContents()
                    guard pasteboard.setData(output.png, forType: .png) else { outputFailed(WireError.invalid); return }
                }
                session.close()
                connection.reply(request, action == "pin" ? "artifact" : "completed", processMetrics().merging([
                    "output": action, "width": String(output.image.width), "height": String(output.image.height),
                    "elapsedMS": String(monotonicMS() - started)
                ]) { _, new in new })
                // Host acknowledges the pin handoff before this process exits.
                if action != "pin" { NSApp.terminate(nil) }
            case .failure(let error): outputFailed(error)
            }
        }
    }
    private func effectsFailed(_ error: Error) {
        session.setVisible(false)
        let missing = error is CaptureEffectsError
        _ = presentReminder(title: missing ? (english ? "Set a background first" : "请先设置背景") : (english ? "Unable to apply effects" : "无法应用特效"),
                            message: missing ? (english ? "Choose a background in Screen Capture → Appearance in light app settings, then enable this option." : "请先到轻应用设置中的“屏幕截图 → 外观界面”选择背景图片或纯色，再开启合成。") : ((error as? ScreenshotCompositionError)?.message(english: english) ?? error.localizedDescription),
                            primary: english ? "Back to capture" : "返回截图")
        session.setVisible(true)
    }
    private func outputFailed(_ error: Error) {
        session.setVisible(false)
        _ = presentReminder(title: english ? "Unable to output capture" : "无法输出截图",
                            message: (error as? ScreenshotCompositionError)?.message(english: english) ?? error.localizedDescription,
                            primary: english ? "Back to capture" : "返回截图")
        session.setVisible(true)
    }
    func applicationWillTerminate(_ notification: Notification) {
        exportTask?.cancel(); session.close(); pins.forEach { $0.onClose = nil; $0.close() }
    }
    static func defaultFilename(date: Date = Date()) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMddHHmmss"
        return "ZBox-" + formatter.string(from: date) + ".png"
    }
    func failed(_ error: Error) {
        if let request { connection.reply(request, "error", ["code": CGPreflightScreenCaptureAccess() ? "capture_failed" : "screen_capture_denied", "message": error.localizedDescription]) }
        session.close(); request = nil
        if capturePin {
            pins.forEach { $0.orderFrontRegardless() }
            if pins.isEmpty { NSApp.terminate(nil) }
            return
        }
        NSApp.terminate(nil)
    }
}
