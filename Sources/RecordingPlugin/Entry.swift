import AppKit
import AVFoundation
import ScreenCaptureKit
import ToolboxCore
import ToolboxUI

@main
final class RecordingApp: NSObject, NSApplicationDelegate, NSWindowDelegate, SCRecordingOutputDelegate, SCStreamDelegate {
    let connection = PluginConnection()
    let overlays = RecordingOverlays()
    var settings = RecordingSettings()
    var activeSettings = RecordingSettings()
    var context: [String: String] = [:]
    var panels: [RecordingPanel] = []
    var selections: [RecordingSelection] = []
    var selection: RecordingSelection?
    var control: RecordingPanel?
    var timeLabel: NSTextField?
    var status: NSStatusItem?
    var stream: SCStream?
    var output: SCRecordingOutput?
    var outputURL: URL?
    var finalURL: URL?
    var timer: Timer?
    var state = "idle"
    var generation = 0
    var recordedAt = Date()
    private var keySession: String?
    private var waitingForKeys = false
    var closeWaiters: [Message] = []
    var terminating = false
    var stopWaiters: [Message] = []
    var english: Bool { context["language"] == "en" }
    func t(_ zh: String, _ en: String) -> String { english ? en : zh }

    static func main() {
        let app = NSApplication.shared, delegate = RecordingApp()
        app.delegate = delegate; app.setActivationPolicy(.accessory); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        connection.receive = { [weak self] in self?.receive($0) }
        connection.inspect = { [weak self] in self?.inspect() ?? [:] }
        connection.start()
    }
    func receive(_ message: Message) {
        switch message.action {
        case "context": context = message.values; applyContext(message.values)
        case "settings": settings = RecordingSettings(message.values)
        case "open":
            guard message.values.isEmpty else { connection.reply(message, "error", ["code": "invalid_arguments"]); return }
            let opening = state == "idle"
            if opening { showSelection() }
            else { (control ?? panels.first)?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
            connection.reply(message, opening ? "opened" : "ok", ["state": state])
        case "recording.keys.access":
            guard waitingForKeys, state == "preparing", message.id == keySession else { return }
            waitingForKeys = false
            if message.values["allowed"] != "true" { keySession = nil }
            countdown(token: generation)
        case "recording.stop":
            guard message.values.isEmpty else { connection.reply(message, "error", ["code": "invalid_arguments"]); return }
            if state == "recording" { stopRecording(); connection.reply(message, "ok", ["state": state]) }
            else { connection.reply(message, "error", ["code": "not_recording", "message": t("当前没有正在录制的内容。", "No recording is active.")]) }
        case "prepareClose": prepareClose(message)
        case "stop":
            if ["recording", "starting", "finishing", "exporting"].contains(state) { stopWaiters.append(message); if state == "recording" { stopRecording() } }
            else { cleanup(); connection.reply(message); NSApp.terminate(nil) }
        default: connection.reply(message, "error", ["code": "unknown_action"])
        }
    }
    func showSelection() {
        state = "selecting"
        let screens = NSScreen.screens
        let windows = RecordingSelection.visibleWindowFrames(mainHeight: screens.first?.frame.maxY ?? 0)
        for screen in screens {
            let panel = RecordingPanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false; panel.isMovable = false
            panel.level = .screenSaver; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.isReleasedWhenClosed = false
            panel.acceptsMouseMovedEvents = true
            let view = RecordingSelection(screen: screen, english: english, windows: windows)
            view.selected = { [weak self, weak view] _ in
                guard let self, let view else { return }; self.selection = view
                for other in self.selections where other !== view { other.rect = .zero; other.toolbar.isHidden = true; other.needsDisplay = true }
            }
            view.start = { [weak self, weak view] in if let view { self?.begin(view) } }
            view.cancel = { [weak self] in self?.cancelSelection() }
            panel.escape = view.cancel; panel.contentView = view; panel.makeFirstResponder(view)
            selections.append(view); panels.append(panel); panel.orderFrontRegardless()
        }
        let index = selections.firstIndex(where: { $0.screen.frame.contains(NSEvent.mouseLocation) }) ?? 0
        if panels.indices.contains(index) {
            let panel = panels[index]
            panel.makeKeyAndOrderFront(nil)
            selections[index].updateHover(at: panel.mouseLocationOutsideOfEventStream)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
    func cancelSelection() {
        guard ["selecting", "preparing", "countdown"].contains(state) else { return }
        generation += 1; cleanup(); state = "idle"; NSApp.terminate(nil)
    }
    func begin(_ view: RecordingSelection) {
        guard state == "selecting", view.rect.width >= 16, view.rect.height >= 16 else { return }
        selection = view; activeSettings = settings; state = "preparing"; generation += 1
        let token = generation
        selections.forEach { $0.locked = true; $0.toolbar.isHidden = true }
        Task { @MainActor [self] in
            do {
                // Request permissions before countdown; no recording or device capture is started here.
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard generation == token, state == "preparing" else { return }
                if activeSettings.microphone != "none", activeSettings.format != "gif" {
                    guard AVCaptureDevice(uniqueID: activeSettings.microphone) != nil else { throw failure(t("所选麦克风已断开，请重新选择设备。", "The selected microphone is disconnected.")) }
                    guard await AVCaptureDevice.requestAccess(for: .audio) else { throw failure(t("麦克风权限未授权，请在系统设置中允许后重试。", "Allow microphone access in System Settings, then retry.")) }
                    guard generation == token, state == "preparing" else { return }
                }
                if activeSettings.camera != "none" {
                    guard AVCaptureDevice(uniqueID: activeSettings.camera) != nil else { throw failure(t("所选摄像头已断开，请重新选择设备。", "The selected camera is disconnected.")) }
                    guard await AVCaptureDevice.requestAccess(for: .video) else { throw failure(t("摄像头权限未授权，请在系统设置中允许后重试。", "Allow camera access in System Settings, then retry.")) }
                }
                guard generation == token, state == "preparing" else { return }
                let id = (view.screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                guard content.displays.contains(where: { $0.displayID == id }) else { throw failure(t("所选显示器已断开。", "The selected display is disconnected.")) }
                if activeSettings.keys {
                    let request = Message("recording.keys.prepare")
                    keySession = request.id
                    waitingForKeys = true
                    connection.channel.send(request)
                    // A missing permission reply must never block ordinary recording.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                        guard let self, waitingForKeys, generation == token, state == "preparing" else { return }
                        endKeyDisplay()
                        countdown(token: token)
                    }
                } else { countdown(token: token) }
            } catch { if generation == token { fail(error) } }
        }
    }
    func countdown(token: Int) {
        state = "countdown"; var remaining = activeSettings.countdown
        if remaining == 0 { startRecording(token: token); return }
        selection?.countdown = remaining
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, self.generation == token else { timer.invalidate(); return }
            remaining -= 1
            if remaining == 0 { timer.invalidate(); self.timer = nil; self.startRecording(token: token) }
            else { self.selection?.countdown = remaining }
        }
    }
    func startRecording(token: Int) {
        guard generation == token, let selection, state == "countdown" else { return }
        state = "starting"; selection.countdown = nil
        panels.forEach { $0.orderOut(nil) }
        selection.recording = true; selection.needsDisplay = true
        selection.window?.ignoresMouseEvents = true; selection.window?.orderFrontRegardless()
        Task { @MainActor in
            do {
                let region = selection.rect.offsetBy(dx: selection.screen.frame.minX, dy: selection.screen.frame.minY)
                if activeSettings.camera != "none", let device = AVCaptureDevice(uniqueID: activeSettings.camera) { try overlays.startCamera(device, in: region) }
                showControls(region: region)
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard generation == token else { return }
                let id = (selection.screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                guard let display = content.displays.first(where: { $0.displayID == id }) else { throw failure(t("所选显示器已断开。", "The selected display is disconnected.")) }
                let excludedIDs = Set(panels.map { UInt32($0.windowNumber) } + [UInt32(control?.windowNumber ?? 0)])
                let filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { excludedIDs.contains($0.windowID) })
                let config = SCStreamConfiguration()
                config.sourceRect = RecordingSettings.sourceRect(selection.rect, screenHeight: selection.screen.frame.height)
                let size = activeSettings.outputSize(points: selection.rect.size, scale: selection.screen.backingScaleFactor)
                config.width = Int(size.width); config.height = Int(size.height)
                config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(activeSettings.fps))
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.showsCursor = activeSettings.cursor; config.showMouseClicks = activeSettings.clicks
                config.capturesAudio = activeSettings.systemAudio && activeSettings.format != "gif"
                config.captureMicrophone = activeSettings.microphone != "none" && activeSettings.format != "gif"
                if config.captureMicrophone { config.microphoneCaptureDeviceID = activeSettings.microphone }
                config.sampleRate = 48000; config.channelCount = 2
                let directory = activeSettings.saveDirectory
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let stamp = DateFormatter(); stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                let base = directory.appendingPathComponent("录屏-\(stamp.string(from: Date()))-\(UUID().uuidString.prefix(8))")
                finalURL = base.appendingPathExtension(activeSettings.format)
                outputURL = activeSettings.format == "gif" ? base.appendingPathExtension("mov") : finalURL
                let recording = SCRecordingOutputConfiguration(); recording.outputURL = outputURL!
                recording.outputFileType = activeSettings.format == "mp4" ? .mp4 : .mov; recording.videoCodecType = .h264
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                let output = SCRecordingOutput(configuration: recording, delegate: self)
                self.stream = stream; self.output = output
                try stream.addRecordingOutput(output)
                try await stream.startCapture()
            } catch { fail(error) }
        }
    }
    func showControls(region: CGRect) {
        let screen = selection!.screen.visibleFrame
        let frame = CGRect(x: max(screen.minX + 8, min(screen.maxX - 360, region.midX - 176)), y: max(screen.minY + 8, min(screen.maxY - 64, region.minY - 70)), width: 352, height: 56)
        let panel = RecordingPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.level = .floating; panel.backgroundColor = .clear; panel.isOpaque = false; panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = Surface(Style.surface, border: Style.line, radius: 12)
        let time = label(t("正在启动…", "Starting…"), size: 13, weight: .medium); timeLabel = time
        let stop = ActionButton(t("停止并保存", "Stop & save"), primary: true) { [weak self] in self?.stopRecording() }
        stop.setAccessibilityIdentifier("recording.stop")
        fill(stack([time, NSView(), stop], vertical: false, spacing: 12), in: surface, inset: 10)
        panel.contentView = surface; panel.orderFrontRegardless(); control = panel
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "● 00:00"; item.button?.toolTip = t("任意录屏：停止并保存", "Region recording: stop and save")
        item.button?.target = self; item.button?.action = #selector(stopFromMenu)
        status = item
    }
    @objc func stopFromMenu() { stopRecording() }
    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.output === recordingOutput, self.state == "starting" else { return }
            self.state = "recording"; self.recordedAt = Date(); self.updateTime()
            if let keySession = self.keySession, let view = self.selection {
                let rect = view.rect.offsetBy(dx: view.screen.frame.minX, dy: view.screen.frame.minY)
                self.connection.channel.send(Message("recording.keys.started", id: keySession, ScreenRegion.encode(rect)))
            }
            self.timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.updateTime() }
            if self.terminating || !self.stopWaiters.isEmpty || !self.closeWaiters.isEmpty { self.stopRecording() }
        }
    }
    func updateTime() {
        let elapsed = max(0, Int(Date().timeIntervalSince(recordedAt)))
        let text = String(format: "%02d:%02d:%02d", elapsed / 3600, elapsed / 60 % 60, elapsed % 60)
        timeLabel?.stringValue = "● " + text; status?.button?.title = "● " + text
        if activeSettings.durationMinutes > 0, Double(elapsed) >= activeSettings.durationMinutes * 60 { stopRecording() }
    }
    private func endKeyDisplay() {
        if let keySession { connection.channel.send(Message("recording.keys.stopped", id: keySession)) }
        keySession = nil
        waitingForKeys = false
    }
    func stopRecording() {
        guard state == "recording", let stream else { return }
        state = "finishing"; timer?.invalidate(); timer = nil; timeLabel?.stringValue = t("正在保存…", "Saving…")
        selection?.window?.orderOut(nil)
        endKeyDisplay(); overlays.close()
        Task { @MainActor in do { try await stream.stopCapture() } catch { fail(error) } }
    }
    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.output === recordingOutput else { return }
            self.stream = nil; self.output = nil; self.timer?.invalidate(); self.timer = nil; self.endKeyDisplay(); self.overlays.close()
            self.selection?.window?.orderOut(nil)
            guard let source = self.outputURL, let destination = self.finalURL else { return }
            if self.activeSettings.format == "gif" {
                self.state = "exporting"; self.timeLabel?.stringValue = self.t("正在生成 GIF…", "Exporting GIF…")
                let fps = self.activeSettings.fps
                Task.detached { [self] in
                    do {
                        try await exportRecordingGIF(from: source, to: destination, fps: fps)
                        try? FileManager.default.removeItem(at: source)
                        await MainActor.run { self.saved(destination) }
                    } catch { await MainActor.run { self.fail(error) } }
                }
            } else {
                self.state = "exporting"; self.timeLabel?.stringValue = self.t("正在优化文件大小…", "Optimizing file size…")
                Task.detached { [self] in
                    await optimizeRecording(at: source)
                    await MainActor.run { self.saved(destination) }
                }
            }
        }
    }
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in if self?.output === recordingOutput { self?.fail(error) } }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in if self?.stream === stream { self?.fail(error) } }
    }
    func saved(_ url: URL) {
        cleanup(); state = "saved"
        connection.channel.send(Message("recording.saved", ["path": url.path]))
        if terminating { NSApp.terminate(nil); return }
        if !closeWaiters.isEmpty || !stopWaiters.isEmpty {
            resetAfterClosePreparation()
            finishClose(allowed: true)
            if !stopWaiters.isEmpty { stopWaiters.forEach { connection.reply($0) }; stopWaiters.removeAll(); NSApp.terminate(nil) }
            return
        }
        let panel = RecordingPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 180), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.delegate = self
        panel.title = t("录屏已保存", "Recording saved"); panel.isReleasedWhenClosed = false; panel.backgroundColor = Style.surface
        panel.escape = { NSApp.terminate(nil) }
        let name = label(url.lastPathComponent, secondary: true); name.preferredMaxLayoutWidth = 352
        name.allowsEditingTextAttributes = true; name.isSelectable = true
        name.attributedStringValue = NSAttributedString(string: url.lastPathComponent, attributes: [.link: url, .font: NSFont.systemFont(ofSize: 13)])
        name.toolTip = t("点击文件名播放", "Click the filename to play")
        let reveal = ActionButton(t("在访达中显示", "Show in Finder")) { [weak panel] in
            panel?.orderOut(nil)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            NSApp.terminate(nil)
        }
        let done = ActionButton(t("完成", "Done"), primary: true) { NSApp.terminate(nil) }
        let width = ceil(max(112, reveal.intrinsicContentSize.width, done.intrinsicContentSize.width))
        for button in [reveal, done] {
            button.widthAnchor.constraint(equalToConstant: width).isActive = true
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        }
        let actions = stack([NSView(), reveal, done], vertical: false, spacing: 10)
        let heading = label(t("录屏已保存", "Recording saved"), size: 17, weight: .semibold)
        let content = stack([heading, name, actions], spacing: 8); content.setCustomSpacing(20, after: name)
        fill(content, in: panel.contentView!, inset: 24)
        for text in [heading, name] {
            text.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            text.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        actions.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        panel.defaultButtonCell = done.cell as? NSButtonCell
        panel.setContentSize(CGSize(width: 400, height: content.fittingSize.height + 48))
        panel.center(); panel.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); control = panel
    }
    func prepareClose(_ request: Message) {
        if ["recording", "starting", "finishing", "exporting"].contains(state) {
            if ["recording", "starting"].contains(state), settings.confirmBeforeClosing {
                let allowed: Bool
                if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let decision = request.values["decision"] { allowed = decision == "discard" || decision == "save" }
                else { allowed = presentReminder(title: t("结束当前录屏？", "End this recording?"), message: t("录屏将停止并保存到设置的目录。继续录制可保留当前会话。", "The recording will stop and save to the selected directory. Continue to keep recording."), primary: t("继续录制", "Keep recording"), secondary: t("停止并保存", "Stop & save")) }
                guard allowed else { connection.reply(request, "close.prepared", ["allowed": "false"]); return }
            }
            closeWaiters.append(request)
            if state == "recording" { stopRecording() }
        } else {
            cleanup()
            resetAfterClosePreparation()
            connection.reply(request, "close.prepared", ["allowed": "true"])
        }
    }
    // Another app can still veto quit after our panels have been closed.
    private func resetAfterClosePreparation() {
        generation += 1
        outputURL = nil
        finalURL = nil
        if state != "idle" { connection.channel.send(Message("usage.closed")) }
        state = "idle"
    }
    func finishClose(allowed: Bool) {
        closeWaiters.forEach { connection.reply($0, "close.prepared", ["allowed": String(allowed)]) }; closeWaiters.removeAll()
    }
    func failure(_ text: String) -> Error { NSError(domain: "Recording", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
    func fail(_ error: Error) {
        guard state != "error" else { return }
        state = "error"; generation += 1
        if let stream { Task { try? await stream.stopCapture() } }; stream = nil; output = nil
        cleanup(); finishClose(allowed: false)
        let message = t("录屏未能完成。请检查屏幕录制、麦克风或摄像头权限后重试。", "Recording could not finish. Check screen, microphone and camera permissions and retry.") + "\n" + error.localizedDescription + (outputURL.map { "\n" + t("已有文件保留在：", "Existing file retained at: ") + $0.path } ?? "")
        connection.channel.send(Message("recording.error", ["message": message]))
        if terminating { NSApp.terminate(nil); return }
        if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] != "1" { _ = presentReminder(title: t("录屏失败", "Recording failed"), message: message, primary: t("关闭", "Close")) }
        NSApp.terminate(nil)
    }
    func cleanup() {
        timer?.invalidate(); timer = nil; endKeyDisplay(); overlays.close()
        panels.forEach { $0.close() }; panels.removeAll(); selections.removeAll(); selection = nil
        control?.close(); control = nil; timeLabel = nil
        if let status { NSStatusBar.system.removeStatusItem(status) }; status = nil
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if ["starting", "recording", "finishing", "exporting"].contains(state) {
            // Keep the normal run loop alive while ScreenCaptureKit finishes asynchronously.
            terminating = true; if state == "recording" { stopRecording() }; return .terminateCancel
        }
        generation += 1; cleanup(); return .terminateNow
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if state == "saved" { NSApp.terminate(nil) }; return true
    }
    func inspect() -> [String: String] {
        var result = ["state": state, "countdown": String(selection?.countdown ?? 0), "output": finalURL?.path ?? "", "screenCount": String(panels.count)]
        if let selection {
            let rect = selection.rect; result["selection"] = "\(rect.minX),\(rect.minY),\(rect.width),\(rect.height)"
        }
        if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1" {
            var buttons: [[String: String]] = []
            func walk(_ view: NSView) {
                if let button = view as? NSButton, !button.isHiddenOrHasHiddenAncestor, let window = button.window {
                    let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
                    let x = Double(rect.midX)
                    let y = Double((NSScreen.screens.first?.frame.maxY ?? 0) - rect.midY)
                    buttons.append(["title": button.title, "x": String(x), "y": String(y)])
                }
                view.subviews.forEach(walk)
            }
            for window in panels + (control.map { [$0] } ?? []) { if let view = window.contentView { walk(view) } }
            result["controls"] = String(data: (try? JSONEncoder().encode(buttons)) ?? Data(), encoding: .utf8)
        }
        return result
    }
}
