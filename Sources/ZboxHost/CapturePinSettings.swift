import AppKit
import ToolboxUI

extension HostWindow {
    func capturePinSettings(to base: NSStackView) {
        let start = ActionButton(t("开始截屏贴图", "Capture and pin"), symbol: "capture", primary: true) { [weak self] in
            self?.host.openTool("official.capture-pin")
        }
        start.isEnabled = host.runtime.states["official.capture-pin"]?.enabled == true
        pluginRows(t("截屏贴图", "Capture and pin"), [
            (t("截取屏幕区域", "Capture a region"), t("拖动框选，松手后立即生成置顶贴图。", "Drag to select a region. Release to pin it above other windows."), start),
            (t("移动与缩放", "Move and zoom"), t("拖动图片移动，滚轮缩放；右键可复制图片。", "Drag to move, scroll to zoom; right-click to copy the image."), label(t("原比例显示", "Keep aspect ratio"), size: 12, secondary: true)),
            (t("退出贴图", "Close a pin"), t("贴图获得焦点时按 Esc 关闭，多张贴图可分别关闭。", "Press Esc with the pin focused. Each pin closes separately."), badge("Esc", neutral: true))
        ], to: base)
        pluginRows(t("系统权限", "System permission"), [
            (t("屏幕录制权限", "Screen recording permission"), t("首次使用时按需请求；不自动保存图片或修改剪贴板。", "Requested on first use. Images are not automatically saved or copied."), ActionButton(t("打开系统设置", "System Settings"), symbol: "external") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            })
        ], to: base)
    }
}
