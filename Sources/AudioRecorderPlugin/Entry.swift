import AppKit
import AVFoundation
import RecorderCore
import ToolboxCore
import ToolboxUI

@main @MainActor
final class RecorderApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let channel = Channel()
    var window: NSWindow?, view: RecorderView?
    var context: [String: String] = [:], values: [String: String] = [:]
    var source = "both", state = "idle", seconds = 0.0
    var activeMicrophoneID: String?
    var capture: AudioCapture?, activeSettings = RecorderSettings()
    var timer: Timer?, observers: [NSObjectProtocol] = []
    var startTask: Task<Void, Never>?, saveTask: Task<Bool, Never>?
    var temporary: URL?, saved: URL?, errorText = ""
    var ending = false, eof = false, closePrepared = false
    var finishingForExit = false
    var root: URL { ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"].map { URL(fileURLWithPath: $0).deletingLastPathComponent() } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/zBox/business/official.recorder") }
    var english: Bool { context["language"] == "en" }
    func t(_ zh: String, _ en: String) -> String { english ? en : zh }
    var active: Bool { ["authorizing", "recording", "paused", "saving"].contains(state) }
    static func main() {
        let app = NSApplication.shared, delegate = RecorderApp()
        app.delegate = delegate; app.setActivationPolicy(.accessory); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        if let data = try? Data(contentsOf: root.appendingPathComponent("settings.json")) { values = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:] }
        source = RecorderSettings(values).source
        let menu = NSMenu(), item = NSMenuItem(), submenu = NSMenu()
        submenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        submenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = submenu; menu.addItem(item); NSApp.mainMenu = menu
        channel.read(onMessage: { [weak self] in self?.receive($0) }, onEnd: { [weak self] in
            guard let self else { return }; eof = true
            Task { await self.finishForExit(); self.ending = true; NSApp.terminate(nil) }
        })
        channel.send(Message("ready", processMetrics()))
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.interrupted("录音因系统休眠而中断。", "Recording was interrupted by sleep.") } })
        observers.append(NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) { [weak self] note in
            guard (note.object as? AVCaptureDevice)?.hasMediaType(.audio) == true else { return }
            Task { @MainActor in self?.refresh() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] note in
            guard let device = note.object as? AVCaptureDevice, device.hasMediaType(.audio) else { return }
            Task { @MainActor in
                guard let self else { return }
                if !self.active { self.refresh(); return }
                guard self.activeSettings.source != "system", self.activeMicrophoneID == device.uniqueID else { return }
                self.interrupted("麦克风已断开，录音已中断。", "The microphone disconnected. Recording was interrupted.")
            }
        })
    }
    func reply(_ request: Message, _ action: String = "ok", _ values: [String: String] = [:]) { channel.send(Message(action, id: request.id, values)) }
    func receive(_ request: Message) {
        if LightAppWindows.handle(request, reply: reply) { return }
        if LightAppWindowChrome.handleTest(request, channel: channel) { return }
        switch request.action {
        case "context": context = request.values; applyContext(context); refresh(); reply(request)
        case "settings": values = request.values; if !active { source = RecorderSettings(values).source }; refresh(); reply(request)
        case "open":
            guard request.values.isEmpty else { reply(request, "error", ["code": "invalid_arguments"]); return }
            open(); reply(request, "opened")
        case "recorder.start", "recorder.pause-toggle", "recorder.stop":
            guard request.values.isEmpty else { reply(request, "error", ["code": "invalid_arguments"]); return }
            if request.action == "recorder.start" {
                if ["recording", "paused"].contains(state) { reply(request, "ok", ["state": state]); return }
                guard !active, temporary == nil else { reply(request, "error", ["code": "busy"]); return }
                let firstOpen = window == nil
                open()
                if firstOpen { channel.send(Message("usage.opened")) }
                start(); reply(request, "ok", ["state": state])
            } else {
                guard ["recording", "paused"].contains(state) else { reply(request, "error", ["code": "invalid_state"]); return }
                if request.action == "recorder.pause-toggle" { togglePause(); reply(request, "ok", ["state": state]) }
                else { stop(); reply(request, "ok", ["state": "saving"]) }
            }
        case "prepareClose":
            Task { let allowed = await prepareClose(decision: request.values["decision"]); self.reply(request, "close.prepared", ["allowed": String(allowed)]) }
        case "stop":
            Task { let allowed = closePrepared || eof || !active; if allowed { await finishForExit(); ending = true; reply(request); NSApp.terminate(nil) } else { reply(request, "error", ["code": "cancelled"]) } }
        case "recorder.test" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
            func buttons(_ content: NSView) -> [NSButton] { (content as? NSButton).map { [$0] } ?? content.subviews.flatMap(buttons) }
            let modal = NSApp.modalWindow
            if let width = request.values["width"].flatMap(Double.init) { window?.setContentSize(CGSize(width: max(440, width), height: 500 + LightAppWindowChrome.titlebarHeight)) }
            view?.layoutSubtreeIfNeeded()
            if request.values["clickTime"] == "true", let window, let view {
                for label in [view.time, view.subtitle] {
                    let point = label.convert(CGPoint(x: label.bounds.midX, y: label.bounds.midY), to: nil)
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: type == .leftMouseDown ? 1 : 0) { window.sendEvent(event) }
                    }
                }
            }
            if let path = request.values["export"], let view, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            reply(request, "ok", ["timeSelectable": String(view?.time.isSelectable ?? true), "subtitleSelectable": String(view?.subtitle.isSelectable ?? true), "textEditorActive": String(window?.firstResponder is NSTextView), "height": String(Double(view?.bounds.height ?? 0)), "modalTitle": modal?.title ?? "", "mainButtons": view.map(buttons)?.filter { !$0.isHidden }.map(\.title).joined(separator: ",") ?? ""])
        case "inspect": reply(request, "metrics", processMetrics().merging(capture?.sourceFrames ?? [:]) { _, new in new }.merging(["microphonePermission": String(AVCaptureDevice.authorizationStatus(for: .audio).rawValue), "systemAudioPermission": String(CGPreflightScreenCaptureAccess()), "state": state, "seconds": String(capture?.metrics.seconds ?? seconds), "path": saved?.path ?? "", "temporary": temporary?.path ?? "", "windows": window?.isVisible == true ? "1" : "0", "windowNumber": window.map { String($0.windowNumber) } ?? ""]) { _, new in new })
        default: reply(request, "error", ["code": "unknown_action"])
        }
    }
    func open() {
        if window == nil {
            let content = RecorderView(frame: CGRect(x: 0, y: 0, width: 560, height: 500))
            let window = LightAppWindow(contentRect: content.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.contentView = content; window.contentMinSize = CGSize(width: 440, height: 500); window.delegate = self; window.isReleasedWhenClosed = false
            self.window = window; view = content
            content.start.invoke = { [weak self] in self?.start() }; content.pause.invoke = { [weak self] in self?.togglePause() }; content.stop.invoke = { [weak self] in self?.stop() }
            content.sourceChanged = { [weak self] in self?.source = $0; self?.refresh() }
            content.retrySave = { [weak self] in self?.chooseRecoveryFolder() }
            let chrome = LightAppWindowChrome.install(in: window, content: content, english: english,
                settings: { [weak self] in self?.channel.send(Message("settings.open")) },
                folder: { [weak self] in self?.openRecordingFolder() })
            chrome.settingsButton.setAccessibilityIdentifier("recorder.settings")
            chrome.folderButton?.setAccessibilityIdentifier("recorder.open-folder")
            WindowPlacement.remember(window)
            recoverPending()
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil); refresh(); NSApp.activate(ignoringOtherApps: true)
    }
    func start() {
        guard !active, temporary == nil else { return }
        view?.wave.levels = [CGFloat](repeating: 0, count: 64); view?.wave.needsDisplay = true
        closePrepared = false; state = "authorizing"; saved = nil; errorText = ""; seconds = 0
        var snapshot = values; snapshot["source"] = source; activeSettings = RecorderSettings(snapshot)
        refresh()
        startTask = Task { [self] in
            do {
                let settings = activeSettings
                if settings.source != "system" {
                    guard await AVCaptureDevice.requestAccess(for: .audio) else { throw NSError(domain: "recorder", code: 1, userInfo: [NSLocalizedDescriptionKey: t("请在系统设置中允许麦克风权限。", "Allow microphone access in System Settings.")]) }
                    guard let device = settings.microphone == "default" ? AVCaptureDevice.default(for: .audio) : AVCaptureDevice(uniqueID: settings.microphone) else { throw RecorderFailure.discontinuity }
                    activeMicrophoneID = device.uniqueID
                }
                try Task.checkCancellation()
                if settings.source != "mic", !CGPreflightScreenCaptureAccess() {
                    CGRequestScreenCaptureAccess()
                    guard CGPreflightScreenCaptureAccess() else { throw NSError(domain: "recorder", code: 2, userInfo: [NSLocalizedDescriptionKey: t("请在系统设置中允许屏幕与系统音频录制，然后重新打开录音机。", "Allow Screen & System Audio Recording in System Settings, then reopen Voice Recorder.")]) }
                }
                try Task.checkCancellation()
                try FileManager.default.createDirectory(at: settings.directory, withIntermediateDirectories: true)
                let probe = settings.directory.appendingPathComponent(".zbox-write-" + UUID().uuidString)
                try Data().write(to: probe, options: .withoutOverwriting); try FileManager.default.removeItem(at: probe)
                let pending = root.appendingPathComponent("pending", isDirectory: true)
                try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true)
                let url = pending.appendingPathComponent(UUID().uuidString).appendingPathExtension("caf"); temporary = url
                let recording = AudioCapture(temporary: url); capture = recording
                recording.onFailure = { [weak self] error in
                    guard let self else { return }
                    if self.state == "authorizing" { self.errorText = error.localizedDescription; self.startTask?.cancel() }
                    else { self.interrupted(error.localizedDescription, error.localizedDescription) }
                }
                var captureValues = snapshot
                if settings.source != "system" { captureValues["microphone"] = activeMicrophoneID }
                try await recording.start(RecorderSettings(captureValues))
                try Task.checkCancellation()
                state = "recording"; refresh()
            } catch {
                if let capture { try? await capture.stop(); self.capture = nil }
                if let url = temporary, ((try? AVAudioFile(forReading: url).length) ?? 0) == 0 { try? FileManager.default.removeItem(at: url); temporary = nil }
                state = "error"; if !(error is CancellationError) { errorText = error.localizedDescription }; refresh()
                if !eof, !errorText.isEmpty {
                    let failure = error as NSError
                    showFailure(errorText, permissionCode: failure.domain == "recorder" ? failure.code : nil)
                }
            }
        }
    }
    func togglePause() {
        do {
            if state == "recording" { try capture?.pause(); seconds = capture?.metrics.seconds ?? seconds; state = "paused" }
            else if state == "paused" { capture?.resume(); state = "recording" }
            refresh()
        } catch { interrupted(error.localizedDescription, error.localizedDescription) }
    }
    func interrupted(_ zh: String, _ en: String) {
        guard ["recording", "paused"].contains(state) else { return }
        errorText = t(zh, en); stop()
    }
    func stop() {
        guard ["recording", "paused"].contains(state) else { return }
        _ = beginSave(directory: activeSettings.directory)
    }
    func beginSave(directory: URL) -> Task<Bool, Never> {
        if state == "saving", let saveTask { return saveTask }
        // Freeze at the user's stop action, before asynchronous saving is scheduled.
        if state == "recording" {
            do { try capture?.pause() } catch { errorText = error.localizedDescription }
        }
        state = "saving"; refresh()
        let task = Task { await saveRecording(directory: directory) }
        saveTask = task; return task
    }
    func saveRecording(directory: URL) async -> Bool {
        if let capture {
            seconds = capture.metrics.seconds
            do { try await capture.stop() } catch { errorText = error.localizedDescription }
            seconds = capture.metrics.seconds
            self.capture = nil
        }
        guard let url = temporary else { state = "idle"; refresh(); return true }
        let format = activeSettings.format
        do {
            let output = try await Task.detached(priority: .userInitiated) { try AudioFiles.export(url, directory: directory, format: format) }.value
            saved = output; try? FileManager.default.removeItem(at: url); temporary = nil; state = "saved"
            channel.send(Message("recorder.saved", ["path": output.path, "state": state])); refresh()
            if !errorText.isEmpty, !eof { showFailure(errorText) }
            if !eof, !finishingForExit { performAfterSave(output) }
            return true
        } catch {
            state = "error"; errorText = error.localizedDescription; refresh()
            if !eof { showFailure(t("保存未完成，录音暂存仍保留。可选择其他文件夹重试。\n", "Saving failed. Temporary audio is retained. Choose another folder to retry.\n") + errorText + "\n" + url.path) }
            return false
        }
    }
    func openRecordingFolder() {
        let directory = RecorderSettings(values).directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !NSWorkspace.shared.open(directory) {
                showFailure(t("无法打开录音保存目录：\n", "Unable to open the recording folder:\n") + directory.path)
            }
        } catch { showFailure(error.localizedDescription) }
    }
    func performAfterSave(_ output: URL) {
        switch RecorderSettings(values).afterSave {
        case "finder": NSWorkspace.shared.activateFileViewerSelecting([output])
        case "reminder":
            if presentReminder(title: t("录音已保存", "Recording saved"), message: t("录音已成功保存：\n", "Your recording was saved:\n") + output.lastPathComponent, primary: t("完成录音", "Done"), secondary: t("在 Finder 中显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([output]) }
        default: break
        }
    }
    func recoverPending() {
        let pending = root.appendingPathComponent("pending")
        temporary = (try? FileManager.default.contentsOfDirectory(at: pending, includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "caf" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.first
        if temporary != nil { state = "error"; activeSettings = RecorderSettings(values); errorText = t("发现未保存的录音，可选择文件夹恢复。", "An unsaved recording was found. Choose a folder to recover it.") }
    }
    func chooseRecoveryFolder() {
        guard !active, temporary != nil else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true; panel.directoryURL = activeSettings.directory
        if panel.runModal() == .OK, let directory = panel.url {
            errorText = ""
            let task = beginSave(directory: directory)
            Task { if await task.value { recoverPending(); refresh() } }
        }
    }
    func showFailure(_ text: String, permissionCode: Int? = nil) {
        let pane = permissionCode == 1 ? "Privacy_Microphone" : permissionCode == 2 ? "Privacy_ScreenCapture" : nil
        let openSettings = presentReminder(title: t("录音机提醒", "Voice Recorder"), message: text, primary: t("返回", "Back"), secondary: pane == nil ? nil : t("打开系统设置", "System Settings"))
        if openSettings, let pane, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) { NSWorkspace.shared.open(url) }
    }
    func prepareClose(decision: String? = nil) async -> Bool {
        if !active { closePrepared = true; return true }
        if RecorderSettings(values).confirmBeforeClosing, decision != "discard" {
            if decision == "cancel" { return false }
            guard presentReminder(title: t("结束当前录音？", "End this recording?"), message: t("停止后将保存到指定文件夹。返回录音可保留当前会话。", "Stopping saves to your folder. Return to keep this session."), primary: t("返回录音", "Return to recording"), secondary: t("停止并保存", "Stop & save")) else { return false }
        }
        finishingForExit = true
        defer { if !closePrepared { finishingForExit = false } }
        startTask?.cancel(); await startTask?.value
        if capture != nil || state == "saving" { closePrepared = await beginSave(directory: activeSettings.directory).value }
        else { closePrepared = temporary == nil }
        return closePrepared
    }
    func finishForExit() async {
        finishingForExit = true
        startTask?.cancel(); await startTask?.value
        if state == "saving" || capture != nil { _ = await beginSave(directory: activeSettings.directory).value }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if closePrepared || !active { return true }
        Task { if await prepareClose() { sender.close() } }; return false
    }
    func windowWillClose(_ notification: Notification) { channel.send(Message("usage.closed")); ending = true; NSApp.terminate(nil) }
    func windowDidChangeOcclusionState(_ notification: Notification) { updateDisplayTimer() }
    func windowDidMiniaturize(_ notification: Notification) { updateDisplayTimer(); channel.send(Message("usage.closed")) }
    func windowDidDeminiaturize(_ notification: Notification) { refresh(); channel.send(Message("usage.opened")) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if ending { return .terminateNow }
        Task { let allowed = await prepareClose(); if allowed { ending = true }; NSApp.reply(toApplicationShouldTerminate: allowed) }; return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { timer?.invalidate(); observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) } }
    private func updateDisplayTimer() {
        guard state == "recording", window?.occlusionState.contains(.visible) == true, window?.isMiniaturized == false else {
            timer?.invalidate(); timer = nil; return
        }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTime() }
        }
    }

    private func refreshTime() {
        guard let view else { return }
        if state == "recording", let capture {
            let metrics = capture.metrics
            seconds = metrics.seconds
            view.wave.update(metrics.level, recording: true)
        }
        let minutes = Int(seconds) / 60, remaining = Int(seconds) % 60, hundredths = Int(seconds * 100) % 100
        let time = NSMutableAttributedString(string: String(format: "%02d:%02d", minutes, remaining), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 62, weight: .regular), .foregroundColor: Style.ink])
        time.append(NSAttributedString(string: String(format: ".%02d", hundredths), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 30, weight: .regular), .foregroundColor: Style.muted]))
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
        time.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: time.length))
        view.time.attributedStringValue = time
    }

    func refresh() {
        guard let view else { return }
        updateDisplayTimer()
        refreshTime()
        window?.title = t("录音机", "Voice Recorder")
        view.subtitle.stringValue = state == "paused" ? t("已暂停 · 继续后录入同一文件", "Paused · Resume into the same file") : active ? t("音频仅保存在本机", "Audio stays on your Mac") : t("选择声音来源，开始一段录音", "Choose a source and start recording")
        view.sourceLabel.stringValue = t("声音来源", "AUDIO SOURCE")
        for (i, title) in [t("麦克风", "Microphone"), t("电脑内部声音", "System audio"), t("两者混录", "Both")].enumerated() { view.source.setLabel(title, forSegment: i) }
        view.source.selectedSegment = ["mic", "system", "both"].firstIndex(of: source) ?? 2; view.source.isEnabled = !active
        let settings = active ? activeSettings : RecorderSettings(values)
        let mic = settings.microphone == "default" ? t("系统默认麦克风", "Default microphone") : AVCaptureDevice(uniqueID: settings.microphone)?.localizedName ?? t("麦克风未连接", "Microphone disconnected")
        view.device.stringValue = source == "system" ? t("电脑内部声音", "System audio") : mic + (source == "both" ? t(" + 电脑内部声音", " + system audio") : "")
        view.startLabel.stringValue = t("开始录音", "Start recording"); view.pauseLabel.stringValue = state == "paused" ? t("继续录音", "Resume") : t("暂停 / 继续", "Pause / resume"); view.stopLabel.stringValue = t("停止并保存", "Stop & save")
        view.start.setAccessibilityLabel(view.startLabel.stringValue); view.pause.setAccessibilityLabel(view.pauseLabel.stringValue); view.stop.setAccessibilityLabel(view.stopLabel.stringValue)
        view.start.isEnabled = !active && temporary == nil; view.pause.isEnabled = ["recording", "paused"].contains(state); view.stop.isEnabled = view.pause.isEnabled
        view.pause.title = state == "paused" ? "▶" : "Ⅱ"
        view.retry.title = t("选择文件夹并恢复录音…", "Choose folder & recover…"); view.retry.isHidden = temporary == nil || active
        (window?.contentView as? LightAppWindowChrome)?.update(english: english)
        view.needsLayout = true
    }
}
