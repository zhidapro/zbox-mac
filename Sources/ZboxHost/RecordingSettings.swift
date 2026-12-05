import AppKit
import AVFoundation
import ToolboxCore
import ToolboxUI

extension HostWindow {
    func recordingSettings(to base: NSStackView) {
        let id = "official.recording", values = readToolSettings("official.recording")
        let settings = RecordingSettings(values)
        func choice(_ key: String, _ options: [(String, String)], _ fallback: String) -> NSView {
            let control = Popup(options, selected: values[key] ?? fallback) { [weak self] in self?.saveToolSetting(id, key: key, value: $0) }
            control.setAccessibilityIdentifier("recording." + key); return control
        }
        func flag(_ key: String, _ value: Bool) -> NSView {
            let control = toggle(value) { [weak self] in self?.saveToolSetting(id, key: key, value: String($0)) }
            control.setAccessibilityIdentifier("recording." + key); return control
        }
        func devices(_ media: AVMediaType, selected: String) -> [(String, String)] {
            let types: [AVCaptureDevice.DeviceType] = media == .audio ? [.microphone, .external] : [.builtInWideAngleCamera, .external]
            let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: media, position: .unspecified).devices
            var items = [(t("无", "None"), "none")] + found.map { ($0.localizedName, $0.uniqueID) }
            if selected != "none", !items.contains(where: { $0.1 == selected }) { items.append((t("设备未连接", "Device disconnected"), selected)) }
            return items
        }
        let duration = RecordingDurationField(settings.durationMinutes == 0 ? "" : String(settings.durationMinutes)) { [weak self] value in
            self?.saveToolSetting(id, key: "durationMinutes", value: value)
        }
        duration.placeholderString = t("不限时", "Unlimited"); duration.setAccessibilityLabel(t("录屏时长（分钟）", "Duration (minutes)"))
        duration.widthAnchor.constraint(equalToConstant: 140).isActive = true
        pluginRows(t("系统权限", "System permissions"), [(t("录制权限", "Capture permissions"), t("录屏、麦克风、摄像头与按键显示按需申请系统权限。", "Screen, microphone, camera and keystroke permissions are requested when needed."), ActionButton(t("打开系统设置", "System Settings")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) })], to: base)
        pluginRows(t("录制画面", "Video"), [
            (t("开始录屏", "Start recording"), t("圈选范围后点击开始，倒计时结束即录制。", "Select a region, click Start, then record after the countdown."), ActionButton(t("选择范围", "Select region"), primary: true) { [weak self] in self?.host.openTool(id) }),
            (t("清晰度", "Quality"), t("按选区比例输出，最长边上限 1280 / 1920 / 3840 像素。", "Preserve aspect ratio, up to 1280 / 1920 / 3840 pixels on the longest edge."), choice("quality", [(t("标清", "Standard"), "standard"), (t("高清", "High"), "high"), (t("超清", "Ultra"), "ultra")], "high")),
            (t("帧率", "Frame rate"), t("每秒帧数，实际帧率受设备性能影响。", "Frames per second; actual rate depends on device performance."), choice("fps", stride(from: 5, through: 60, by: 5).map { ("\($0) fps", String($0)) }, "25")),
            (t("格式", "Format"), t("MP4 / MOV 包含声音；GIF 为无声动图。", "MP4 / MOV support audio; GIF is silent."), choice("format", [("MP4", "mp4"), ("MOV", "mov"), ("GIF", "gif")], "mp4")),
            (t("摄像头", "Camera"), t("在选区右下角叠加摄像头画面，仅录制期间启用。", "Overlay camera video at the bottom right, active only during recording."), choice("camera", devices(.video, selected: settings.camera), "none"))
        ], to: base)
        pluginRows(t("声音与计时", "Audio & timing"), [
            (t("麦克风", "Microphone"), t("开始前按需请求系统授权。GIF 不录音。", "Permission is requested on Start. GIF does not record audio."), choice("microphone", devices(.audio, selected: settings.microphone), "none")),
            (t("录制系统声音", "Record system audio"), t("使用 macOS 原生录制，无需安装驱动。", "Uses native macOS capture; no driver required."), flag("systemAudio", settings.systemAudio)),
            (t("开始倒计时", "Countdown"), t("点击开始后等待的秒数；Esc 可取消。", "Delay after Start; press Esc to cancel."), choice("countdown", [0, 3, 5, 10].map { ("\($0) s", String($0)) }, "3")),
            (t("录屏时长", "Duration"), t("分钟，留空或 0 不限时；到时自动停止并保存。最多 1440 分钟。", "Minutes; blank or 0 is unlimited. Stops and saves automatically, up to 1440 minutes."), duration)
        ], to: base)
        pluginRows(t("显示与保存", "Display & saving"), [
            (t("显示鼠标点击", "Show mouse clicks"), t("录入鼠标点击圆圈提示。", "Include click highlights in the recording."), flag("clicks", settings.clicks)),
            (t("显示光标", "Show cursor"), t("在录制画面中包含鼠标指针。", "Include the mouse pointer."), flag("cursor", settings.cursor)),
            (t("显示按键", "Show keystrokes"), t("选区下方显示按键，需要辅助功能授权；安全输入期间不显示。", "Show keys at the bottom of the region; requires Accessibility. Hidden during secure input."), flag("keys", settings.keys)),
            (t("保存位置", "Save location"), settings.saveDirectory.path, ActionButton(t("选择目录", "Choose folder")) { [weak self] in
                let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true; panel.directoryURL = settings.saveDirectory
                if panel.runModal() == .OK, let url = panel.url { self?.saveToolSetting(id, key: "saveDirectory", value: url.path) }
            }),
            (t("关闭前提醒", "Confirm before closing"), t("录制期间停用轻应用或退出 ZBox 时先确认。关闭提醒后自动停止并保存。", "Confirm when disabling the light app or quitting ZBox during capture. If off, stop and save automatically."), flag("confirmBeforeClosing", settings.confirmBeforeClosing))
        ], to: base)
    }
}

private final class RecordingDurationField: NSTextField, NSTextFieldDelegate {
    let commit: (String) -> Void
    var previous: String
    init(_ value: String, commit: @escaping (String) -> Void) {
        self.commit = commit; previous = value; super.init(frame: .zero)
        stringValue = value; delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    func controlTextDidEndEditing(_ obj: Notification) {
        let raw = stringValue.trimmingCharacters(in: .whitespaces)
        guard raw.isEmpty || Double(raw).map({ $0.isFinite && $0 >= 0 && $0 <= 1440 }) == true else {
            stringValue = previous; NSSound.beep(); return
        }
        if raw != previous { previous = raw; commit(raw) }
    }
}
