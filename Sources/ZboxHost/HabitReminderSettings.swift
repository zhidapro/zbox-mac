import AppKit
import ToolboxUI

extension HostWindow {
    func habitReminderSettings(to base: NSStackView) {
        let id = "official.daily-reminder", values = readToolSettings(id)
        func rows(_ title: String, _ items: [(String, String, NSView)], group: String) {
            let filtered = items.filter { matches(title + " " + $0.0 + " " + $0.1) || containsMatch($0.2) }
            if !filtered.isEmpty { add(rowGroup(filtered), to: group == t("基础设置", "Basic settings") ? base : pluginGroup(group)) }
        }
        let background = toggle(values["backgroundReminders"] == "true") { [weak self] in self?.saveToolSetting(id, key: "backgroundReminders", value: String($0)) }; background.identifier = NSUserInterfaceItemIdentifier("habit.background")
        let sounds = [(t("轻铃 · Glass", "Glass"), "Glass"), (t("清响 · Ping", "Ping"), "Ping"), (t("轻点 · Pop", "Pop"), "Pop"), (t("水滴 · Bottle", "Bottle"), "Bottle")]
        var soundName = sounds.contains(where: { $0.1 == values["soundName"] }) ? values["soundName"]! : "Glass"
        var previewSound: NSSound?
        let soundChoice = Popup(sounds, selected: soundName) { [weak self] value in
            previewSound?.stop(); soundName = value; self?.saveToolSetting(id, key: "soundName", value: value)
        }; soundChoice.identifier = NSUserInterfaceItemIdentifier("habit.soundName")
        let preview = ActionButton(t("试听", "Preview"), symbol: "play") {
            previewSound?.stop(); previewSound = NSSound(named: NSSound.Name(soundName)); previewSound?.play()
        }; preview.identifier = NSUserInterfaceItemIdentifier("habit.soundPreview")
        let soundControls = stack([soundChoice, preview], vertical: false, spacing: 10)
        let soundEnabled = toggle(values["sound"] != "false") { [weak self] in self?.saveToolSetting(id, key: "sound", value: String($0)) }; soundEnabled.identifier = NSUserInterfaceItemIdentifier("habit.sound")
        rows(t("使用方式", "Usage"), [(t("习惯与提醒", "Habits & reminders"), t("设置重复习惯、记录完成量，按日期或习惯查看统计。首页直接打开同一个窗口。", "Create repeating habits, record progress and view statistics by date or habit. Home opens the same window."), ActionButton(t("打开习惯提醒", "Open Habit Reminders"), primary: true) { [weak self] in self?.host.openTool(id) })], group: t("基础设置", "Basic settings"))
        rows(t("基础设置", "Basic settings"), [(t("后台提醒", "Background reminders"), t("开启后，关闭轻应用窗口仍会提醒。停用轻应用或退出 zbox 后停止。", "When enabled, reminders continue after you close the light app window. Disabling the app or quitting zbox stops them."), background)], group: t("基础设置", "Basic settings"))
        rows(t("应用提醒", "App reminders"), [
            (t("安静时段", "Quiet hours"), t("时段内不弹窗，不会记为忽略。", "No popups during quiet hours; they do not count as skips."), toggle(values["quietEnabled"] != "false") { [weak self] in self?.saveToolSetting(id, key: "quietEnabled", value: String($0)) }),
            (t("开始时间", "Start time"), t("默认 22:00。", "Default: 22:00."), Popup((0..<24).map { (String(format: "%02d:00", $0), String(format: "%02d:00", $0)) }, selected: values["quietStart"] ?? "22:00") { [weak self] in self?.saveToolSetting(id, key: "quietStart", value: $0) }),
            (t("结束时间", "End time"), t("默认 08:00，允许跨午夜。", "Default: 08:00; overnight intervals are supported."), Popup((0..<24).map { (String(format: "%02d:00", $0), String(format: "%02d:00", $0)) }, selected: values["quietEnd"] ?? "08:00") { [weak self] in self?.saveToolSetting(id, key: "quietEnd", value: $0) }),
            (t("提醒声音", "Reminder sound"), t("弹窗出现时播放，关闭后保持静音。", "Play when a reminder appears. Turn off for silent reminders."), soundEnabled),
            (t("提示音", "Sound"), t("选择喜欢的提示音，可先试听。", "Choose a sound and preview it."), soundControls),
            (t("关闭编辑前提醒", "Protect unsaved edits"), t("返回时保留未保存的习惯。", "Return safely to unsaved habit edits."), toggle(values["closeReminder"] != "false") { [weak self] in self?.saveToolSetting(id, key: "closeReminder", value: String($0)) })
        ], group: t("应用提醒", "App reminders"))
        rows(t("应用数据", "App data"), [(t("习惯、记录与备份", "Habits, history & backups"), t("SQLite 保存在本机，默认一直保留。主窗口提供分组管理、CSV、完整备份与恢复。", "Stored locally in SQLite and retained until you remove it. The main window provides groups, CSV export and full backup/restore."), ActionButton(t("管理数据", "Manage data")) { [weak self] in self?.host.openTool(id) })], group: t("应用数据", "App data"))
    }
}
