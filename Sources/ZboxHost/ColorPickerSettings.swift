import AppKit
import ToolboxCore
import ToolboxUI

extension HostWindow {
    func colorPickerSettings(to base: NSStackView) {
        let id = "official.colorpicker", settings = ColorPickerSettings(readToolSettings("official.colorpicker"))
        pluginRows(t("屏幕取色", "Screen color picker"), [
            (t("开始取色", "Pick a color"), t("冻结当前屏幕，移动鼠标查看像素颜色；点击复制，Esc 或右键取消。", "Freeze the screen and inspect pixels. Click to copy; Esc or right-click to cancel."), ActionButton(t("开始取色", "Pick a color"), primary: true) { [weak self] in self?.host.openTool(id) }),
            (t("精确选点", "Precise selection"), t("方向键逐像素移动，Enter 复制；取色结束后自动退出。", "Move one pixel with arrow keys; press Enter to copy. The picker exits when finished."), badge("sRGB", neutral: true))
        ], to: base)
        pluginRows(t("复制格式", "Copy format"), [
            (t("颜色格式", "Color format"), t("选择复制到剪贴板的文本格式。", "Choose the text format copied to the clipboard."), Popup([("HEX", "hex"), ("RGB", "rgb"), ("HSL", "hsl")], selected: settings.format) { [weak self] in self?.saveToolSetting(id, key: "format", value: $0) }),
            (t("HEX 大写字母", "Uppercase HEX"), t("例如 #3B7BF8；关闭后为 #3b7bf8。", "For example, #3B7BF8; when off, #3b7bf8."), toggle(settings.uppercase) { [weak self] in self?.saveToolSetting(id, key: "uppercase", value: String($0)) }),
            (t("HEX 包含 #", "Include # in HEX"), t("仅影响 HEX 格式，不影响 RGB 和 HSL。", "Only affects HEX; RGB and HSL remain unchanged."), toggle(settings.prefix) { [weak self] in self?.saveToolSetting(id, key: "prefix", value: String($0)) })
        ], to: base)
        pluginRows(t("系统权限", "System permissions"), [
            (t("屏幕录制权限", "Screen recording permission"), t("首次取色时按需授权；屏幕图像只在本机内存中处理，不保存截图。", "Requested on first use. Screen images stay in local memory and are never saved."), ActionButton(t("打开系统设置", "System Settings")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) })
        ], to: base)
    }
}
