import AppKit
import AVFoundation
import RecorderCore
import ToolboxCore
import ToolboxUI

extension HostApp {
    func invokeRecorderAction(_ action: String) {
        guard ["recorder.start", "recorder.pause-toggle", "recorder.stop"].contains(action) else { return }
        // Pause/stop never launch an idle process or request capture permissions.
        if action != "recorder.start", runtime.runs["official.recorder"] == nil { return }
        runtime.invokeAction(PluginInvocation(pluginID: "official.recorder", action: action), forAgent: false) { [weak self] result in
            guard let self, !result.ok, result.code != "updating" else { return }
            lastStatus = result.message ?? result.code ?? "录音操作未完成"
            if result.code != "invalid_state" { _ = presentReminder(title: context["language"] == "en" ? "Voice Recorder" : "录音机提醒", message: lastStatus, primary: context["language"] == "en" ? "Back" : "返回") }
        }
    }
}
extension HostWindow {
    func recorderSettings(to base: NSStackView) {
        let id = "official.recorder", values = readToolSettings("official.recorder"), settings = RecorderSettings(readToolSettings("official.recorder"))
        func choice(_ key: String, _ options: [(String, String)], _ fallback: String) -> NSView {
            let control = Popup(options, selected: values[key] ?? fallback) { [weak self] in self?.saveToolSetting(id, key: key, value: $0) }
            control.setAccessibilityIdentifier("recorder." + key); control.identifier = NSUserInterfaceItemIdentifier("recorder." + key); return control
        }
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
        var microphones = [(t("跟随系统默认", "System default"), "default")] + devices.map { ($0.localizedName, $0.uniqueID) }
        if !microphones.contains(where: { $0.1 == settings.microphone }) { microphones.append((t("设备未连接", "Device disconnected"), settings.microphone)) }
        pluginRows(t("基础设置", "Basic settings"), [
            (t("使用方式", "Usage"), t("打开窗口后开始录音。支持麦克风、电脑内部声音和混录。混录建议使用耳机。", "Open the window to start. Record microphone, system audio, or both. Headphones are recommended for mixing."), ActionButton(t("打开录音机", "Open recorder")) { [weak self] in self?.host.openTool(id) }),
            (t("默认来源", "Default source"), t("下次录音生效。", "Applies to the next recording."), choice("source", [(t("麦克风", "Microphone"), "mic"), (t("电脑内部声音", "System audio"), "system"), (t("两者混录", "Both"), "both")], "both")),
            (t("麦克风设备", "Microphone"), t("指定设备断开时停止录音，不自动替换。", "Stops if the selected device disconnects; never silently switches."), choice("microphone", microphones, "default")),
            (t("录音格式", "Recording format"), t("M4A 较小；WAV 无压缩。48 kHz 立体声，下次录音生效。", "M4A is smaller; WAV is uncompressed. 48 kHz stereo; applies next time."), choice("format", [("M4A · AAC", "m4a"), ("WAV · PCM", "wav")], "m4a"))
        ], to: base)
        pluginRows(t("应用提醒", "App reminders"), [
            (t("关闭前提醒", "Confirm before closing"), t("关闭提醒后，关闭窗口会自动停止并保存。", "When off, closing automatically stops and saves."), toggle(settings.confirmBeforeClosing) { [weak self] in self?.saveToolSetting(id, key: "confirmBeforeClosing", value: String($0)) })
        ], to: base)
        if matches(t("应用提醒 保存录音后的动作 不做任何动作 在 Finder 中显示 弹框提醒已保存", "App reminders After saving a recording Do nothing Show in Finder Show saved reminder")) {
            add(rowGroup([(t("保存录音后的动作", "After saving a recording"), t("停止录音或恢复录音并保存成功后执行。退出应用时不弹出提醒。", "Runs after stopping or recovering a recording and saving successfully. No reminder on exit."), choice("afterSave", [(t("不做任何动作", "Do nothing"), "none"), (t("在 Finder 中显示", "Show in Finder"), "finder"), (t("弹框提醒已保存", "Show saved reminder"), "reminder")], "none"))]), to: pluginGroup(t("应用提醒", "App reminders")))
        }
        pluginRows(t("系统权限", "System permissions"), [
            (t("麦克风", "Microphone"), t("点击开始麦克风录音时，按需申请授权。", "Requested when you start recording the microphone."), ActionButton(t("打开系统设置", "System Settings")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!) }),
            (t("屏幕与系统音频录制", "Screen & system audio recording"), t("录制内部声音时需要；仅保存音频，不保存画面。", "Needed for internal audio. Saves audio only, never screen images."), ActionButton(t("打开系统设置", "System Settings")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) })
        ], to: base)
        let data = pluginGroup(t("应用数据", "App data"))
        let rows = [(t("保存路径", "Save location"), settings.directory.path, ActionButton(t("选择文件夹…", "Choose folder…")) { [weak self] in
            let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true; panel.directoryURL = settings.directory
            if panel.runModal() == .OK, let url = panel.url { self?.saveToolSetting(id, key: "saveDirectory", value: url.path) }
        } as NSView)]
        if matches(t("应用数据 保存路径", "App data Save location") + settings.directory.path) { add(rowGroup(rows), to: data) }
        else { pluginGroups[t("应用数据", "App data")] = nil }
    }
}
