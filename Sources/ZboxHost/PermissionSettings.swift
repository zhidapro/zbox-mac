import AppKit
import ApplicationServices
import AVFoundation
import ToolboxUI

/// Only read the host's current access. Never prompt or launch a light app here.
enum SystemPermission: String, CaseIterable {
    case accessibility = "Accessibility"
    case inputMonitoring = "ListenEvent"
    case screenCapture = "ScreenCapture"
    case microphone = "Microphone"
    case camera = "Camera"
    case notesAutomation = "Automation"
    case notesData = "AllFiles"

    var apps: [String] {
        switch self {
        case .accessibility:
            return ["official.clipboard", "official.reply", "official.switch", "official.layout",
                    "official.screenshot", "official.recording"]
        case .inputMonitoring, .camera: return ["official.recording"]
        case .screenCapture:
            return ["official.screenshot", "official.capture-pin", "official.colorpicker", "official.recording", "official.recorder"]
        case .microphone: return ["official.recording", "official.recorder"]
        case .notesAutomation, .notesData: return ["official.notes-export"]
        }
    }

    @MainActor func hostAccess(_ host: HostApp) -> Bool? {
        switch self {
        case .accessibility: return host.pasteAccessibilityGranted
        case .inputMonitoring: return CGPreflightListenEventAccess()
        case .screenCapture: return CGPreflightScreenCaptureAccess()
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .camera: return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        case .notesAutomation, .notesData: return nil
        }
    }

    var settingsURL: URL? {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + rawValue)
    }
}

extension HostWindow {
    func permissionRows(for id: String? = nil) -> [(String, String, NSView)] {
        let permissions = SystemPermission.allCases.filter { permission in
            guard let id else { return true }
            return permission.apps.contains(id)
        }
        let rows = permissions.map { permission -> (String, String, NSView) in
            let (title, purpose) = permissionText(permission, for: id)
            let settings = ActionButton("") {
                if let url = permission.settingsURL { NSWorkspace.shared.open(url) }
            }
            settings.identifier = NSUserInterfaceItemIdentifier("permission.settings." + permission.rawValue)
            settings.tone = .text
            settings.font = .systemFont(ofSize: 12, weight: .medium)
            settings.glyphSize = 14
            permissionButtons[permission] = settings
            let control = stack([settings], spacing: 0)
            control.alignment = .trailing
            control.widthAnchor.constraint(equalToConstant: 136).isActive = true
            return (title, purpose, control)
        }
        refreshPermissionButtons()
        return rows
    }

    @objc func refreshPermissionButtons(_ notification: Notification? = nil) {
        updatePermissionButtons { $0.hostAccess(host) == true }
    }

    func updatePermissionButtons(isGranted: (SystemPermission) -> Bool) {
        for (permission, button) in permissionButtons {
            let granted = isGranted(permission)
            button.isEnabled = !granted
            button.title = granted ? t("已授权", "Granted") : t("系统设置", "System Settings")
            button.setAccessibilityLabel(button.title)
            button.glyph = granted ? nil : "external"
            button.backgroundTint = granted ? .clear : nil
            button.invalidateIntrinsicContentSize()
        }
    }

    private func permissionText(_ permission: SystemPermission, for id: String?) -> (String, String) {
        switch permission {
        case .accessibility:
            let use: String
            switch id {
            case "official.clipboard", "official.reply":
                use = t("由 ZBox 回填到原输入框。未授权时仍可复制。", "ZBox pastes into the original field. Copy remains available without access.")
            case "official.layout":
                use = t("由 ZBox 调整窗口大小和位置，包括通过悬停菜单排列窗口。", "ZBox moves and resizes windows, including from the hover menu.")
            case "official.switch":
                use = t("由 ZBox 恢复最小化窗口。仅启动或激活应用时无需授权。", "ZBox restores minimized windows. Launching and activating an app need no access.")
            case "official.screenshot":
                use = t("由 ZBox 在长截图时自动滚动。未授权时可手动滚动。", "ZBox scrolls during long captures. Manual scrolling remains available.")
            case "official.recording":
                use = t("仅在录屏时显示按键。关闭此选项仍可录屏。", "Used only to show keystrokes. You can still record with this option off.")
            default:
                use = t("ZBox 用于回填、排列和恢复窗口、长截图自动滚动及录屏显示按键。", "ZBox pastes, arranges and restores windows, scrolls during long captures and shows keystrokes while recording.")
            }
            return (t("辅助功能", "Accessibility"), use)
        case .inputMonitoring:
            return (t("输入监控", "Input Monitoring"),
                    t("ZBox 只在开启「显示按键」并录屏时监听。此权限与辅助功能分别核验。", "ZBox listens only while recording with Show Keystrokes enabled. This check is separate from Accessibility."))
        case .screenCapture:
            let use: String
            switch id {
            case "official.screenshot": use = t("屏幕截图在选区、窗口或整屏截图时请求。", "Screenshot requests access to capture a region, window or display.")
            case "official.capture-pin": use = t("截屏贴图在创建贴图时请求，不会自动保存到文件。", "Capture and Pin requests access to create a pin. Images are not saved automatically.")
            case "official.colorpicker": use = t("屏幕取色在取色时读取像素，不保存截图。", "Color Picker reads pixels on request without saving a screenshot.")
            case "official.recording": use = t("任意录屏请求录制所选范围的画面和可选系统声音。", "Screen Recorder captures the selected region and optional system audio.")
            case "official.recorder": use = t("录音机录制电脑内部声音时请求。只保存音频，不保存画面。", "Voice Recorder requests access for system audio. Only audio is saved.")
            default: use = t("截图、截屏贴图、取色、录屏和录制系统声音时，由对应轻应用请求。", "Each light app checks access to capture images, pick colors, record the screen or record system audio.")
            }
            return (t("屏幕与系统音频录制", "Screen & System Audio Recording"), use)
        case .microphone:
            let apps = id.map { marketName($0) } ?? t("任意录屏和录音机", "Screen Recorder and Voice Recorder")
            return (t("麦克风", "Microphone"), t("\(apps)仅在录制所选麦克风时请求。", "\(apps) · Requested only when recording a selected microphone."))
        case .camera:
            return (t("摄像头", "Camera"), t("任意录屏仅在选择摄像头叠加画面时请求。", "Screen Recorder requests access only when you select a camera overlay."))
        case .notesAutomation:
            return (t("备忘录自动化", "Notes automation"), t("导出备忘录通过自动化读取「备忘录」。授权仅针对该目标应用。", "Export Notes uses Automation to read Notes. This access applies only to that target."))
        case .notesData:
            return (t("备忘录数据访问", "Notes data access"), t("导出备忘录读取本机数据受阻时，可检查完全磁盘访问权限。", "If Export Notes cannot read local data, check Full Disk Access."))
        }
    }
}
