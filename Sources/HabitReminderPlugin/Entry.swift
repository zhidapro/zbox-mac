import AppKit
import SwiftUI
import UniformTypeIdentifiers
import HabitReminderCore
import ToolboxCore
import ToolboxUI

@main @MainActor
final class HabitApp: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    let channel = Channel()
    var store: HabitStore!
    var window: NSWindow?, chrome: LightAppWindowChrome?, hosting: NSHostingView<HabitRoot>?
    var reminder: NSPanel?, reminderID: String?, reminderOperation = UUID().uuidString
    var reminderSound: NSSound?
    var timer: Timer?, observers: [NSObjectProtocol] = [], stopping = false, busy = false
    var activity: NSObjectProtocol?
    var sessionActive = true
    var testNow: Date?
    @Published var context: [String: String] = [:]
    @Published var settings: [String: String] = [:]
    @Published var habits: [Habit] = []
    @Published var groups: [HabitGroup] = []
    var progress = HabitProgress([], calendar: .current)
    @Published var records: [HabitOccurrence] = [] { didSet { progress = HabitProgress(records, calendar: calendar) } }
    @Published var todayRecords: [HabitOccurrence] = []
    @Published var tab = "calendar"
    @Published var anchor = Date()
    @Published var selected: Date? = Date()
    @Published var week = false
    @Published var showHandled = true
    @Published var showExpired = false
    @Published var groupFilter = "all"
    @Published var search = ""
    @Published var habitFilter = "all"
    @Published var statsDimension = "date"
    @Published var statsHabit = ""
    @Published var statsRange = "7"
    @Published var statsDate = Date()
    @Published var recordDirty = false
    @Published var groupsDirty = false
    @Published var editing: Habit?
    @Published var editingDirty = false
    @Published var detail: HabitOccurrence?
    @Published var habitDetail: Habit?
    @Published var managingGroups = false
    @Published var pausedToday = false
    @Published var status = ""
    var now: Date { testNow ?? Date() }
    var calendar: Calendar { var c = Calendar.current; c.firstWeekday = 2; return c }
    var today: String { HabitCalendar.day(now, calendar: calendar) }
    var english: Bool { context["language"] == "en" }
    var preferences: HabitPreferences { HabitPreferences(settings) }
    var root: URL { ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"].map { URL(fileURLWithPath: $0).deletingLastPathComponent() } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/zBox/business/official.daily-reminder") }
    func t(_ zh: String, _ en: String) -> String { english ? en : zh }
    static func main() { signal(SIGPIPE, SIG_IGN); let app = NSApplication.shared, delegate = HabitApp(); app.delegate = delegate; app.setActivationPolicy(.accessory); app.run() }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do { store = try HabitStore(root: root); settings = (try? Data(contentsOf: root.appendingPathComponent("settings.json"))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]; try load() }
        catch { status = error.localizedDescription }
        Assets.observeAppearance()
        let menu = NSMenu(), item = NSMenuItem(), submenu = NSMenu()
        submenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"); item.submenu = submenu; menu.addItem(item); NSApp.mainMenu = menu
        channel.read(onMessage: { [weak self] in self?.receive($0) }, onEnd: { [weak self] in self?.shutdown() })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.sessionActive = false; self?.timer?.invalidate(); self?.dismissReminder() } })
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] { observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.sessionActive = true; self?.reschedule() } }) }
        for name in [Notification.Name.NSSystemClockDidChange, Notification.Name.NSSystemTimeZoneDidChange] { observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.reschedule() } }) }
        channel.send(Message("ready", processMetrics()))
    }
    func reply(_ request: Message, _ action: String = "ok", _ values: [String: String] = [:]) { channel.send(Message(action, id: request.id, values)) }
    func receive(_ request: Message) {
        if LightAppWindows.handle(request, reply: reply) { return }
        if LightAppWindowChrome.handleTest(request, channel: channel) { return }
        switch request.action {
        case "context": context = request.values; applyContext(context); objectWillChange.send(); window?.title = t("习惯提醒", "Habit Reminders"); chrome?.update(english: english); if reminderID != nil { renderReminder() }; reply(request)
        case "settings":
            let wasBackground = preferences.background
            settings = request.values; if !preferences.sound { reminderSound?.stop(); reminderSound = nil }; reschedule(); reply(request)
            if wasBackground, !preferences.background, window == nil { shutdown() }
        case "settings.error": showError(request.values["message"] ?? t("设置未能保存。", "Could not save settings."))
        case "open": guard request.values.isEmpty else { reply(request, "error", ["code": "invalid_arguments"]); return }; open(); reply(request, "opened", ["state": "opened"])
        case "reminders.start", "reminders.pauseToday", "reminders.resume":
            guard request.values.isEmpty, store != nil else { reply(request, "error", ["code": "invalid_arguments"]); return }
            if request.action == "reminders.pauseToday" { pause(true) }; if request.action == "reminders.resume" { pause(false) }
            reschedule(); reply(request, "ok", ["state": preferences.background ? "running" : "paused"])
        case "prepareClose": reply(request, "close.prepared", ["allowed": String(prepareClose(decision: request.values["decision"]))])
        case "stop": if prepareClose() { reply(request); shutdown() } else { reply(request, "cancelled", ["code": "cancelled"]) }
        case "inspect": reply(request, "metrics", processMetrics().merging(["habits": String(habits.count), "records": String((try? store?.allOccurrences().count) ?? 0), "windows": window?.isVisible == true ? "1" : "0", "windowNumber": window.map { String($0.windowNumber) } ?? "", "background": String(preferences.background), "reminder": reminderID ?? "", "database": root.appendingPathComponent("rituals.sqlite").path]) { _, new in new })
        case "habit.test" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1": test(request)
        default: reply(request, "error", ["code": "unknown_action"])
        }
    }
    func open() {
        if store == nil { showError(status); return }
        if window == nil {
            let content = NSHostingView(rootView: HabitRoot(app: self)); hosting = content
            let window = LightAppWindow(contentRect: CGRect(x: 0, y: 0, width: 1120, height: 816), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = t("习惯提醒", "Habit Reminders"); window.contentMinSize = CGSize(width: 840, height: 636); window.isReleasedWhenClosed = false; window.delegate = self
            self.window = window
            chrome = LightAppWindowChrome.install(in: window, content: content, english: english, settings: { [weak self] in self?.channel.send(Message("settings.open")) })
            window.center(); WindowPlacement.remember(window, key: "main")
        }
        window?.deminiaturize(nil); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); perform { try self.load() }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { prepareClose() }
    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }; channel.send(Message("usage.closed")); window = nil; hosting = nil; chrome = nil
        if !preferences.background { shutdown() }
    }
    func prepareClose(decision: String? = nil) -> Bool {
        if editingDirty || recordDirty || groupsDirty, preferences.closeReminder {
            if decision == "cancel" { return false }
            if decision != "discard", !presentReminder(title: t("放弃本次编辑？", "Discard these edits?"), message: t("尚未保存的修改会被丢弃。", "Unsaved changes will be discarded."), primary: t("返回编辑", "Back to editing"), secondary: t("放弃编辑", "Discard edits")) { return false }
        }
        editing = nil; detail = nil; managingGroups = false; editingDirty = false; recordDirty = false; groupsDirty = false; return true
    }
    func shutdown() {
        guard !stopping else { return }; stopping = true; if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }; timer?.invalidate(); timer = nil; dismissReminder()
        observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }; observers.removeAll(); NSApp.terminate(nil)
    }
    func applicationWillTerminate(_ notification: Notification) { timer?.invalidate(); dismissReminder() }
    func showError(_ message: String) { _ = presentReminder(title: t("操作未完成", "Could not finish"), message: message, primary: t("返回", "Back")) }
    func perform(_ body: () throws -> Void) { do { try body() } catch { showError(error.localizedDescription) } }
    func range() -> (String, String) {
        let date = tab == "stats" ? statsDate : anchor
        if tab == "stats", statsDimension == "date" { let day = HabitCalendar.day(date, calendar: calendar); return (day, day) }
        if tab == "stats", statsDimension == "habit" {
            let end = HabitCalendar.day(date, calendar: calendar)
            if statsRange == "all" { return ((try? store.firstDay(for: statsHabit)) ?? end, end) }
            return (HabitCalendar.adding(statsRange == "30" ? -29 : -6, to: end, calendar: calendar), end)
        }
        let interval = calendar.dateInterval(of: week ? .weekOfYear : .month, for: date)!
        return (HabitCalendar.day(interval.start, calendar: calendar), HabitCalendar.day(interval.end.addingTimeInterval(-1), calendar: calendar))
    }
    func load() throws {
        guard store != nil else { return }
        habits = try store.habits(); groups = try store.groups(); if !habits.contains(where: { $0.id == statsHabit }) { statsHabit = habits.first?.id ?? "" }
        if groupFilter != "all", !groups.contains(where: { $0.id == groupFilter }) { groupFilter = "all" }
        if !["all", "archived"].contains(habitFilter), !groups.contains(where: { $0.id == habitFilter }) { habitFilter = "all" }
        let r = range(), date = tab == "stats" ? statsDate : now
        let firstMonth = HabitCalendar.day(calendar.dateInterval(of: .month, for: date)!.start, calendar: calendar)
        let recent = HabitCalendar.adding(-7, to: today, calendar: calendar), tomorrow = HabitCalendar.adding(1, to: today, calendar: calendar)
        if statsRange != "all" || tab != "stats" { try store.ensure(from: r.0, through: r.1, calendar: calendar, now: now) }
        try store.ensure(from: recent, through: tomorrow, calendar: calendar, now: now)
        let monthEnd = HabitCalendar.day(calendar.dateInterval(of: .month, for: date)!.end.addingTimeInterval(-1), calendar: calendar)
        let primary = try store.occurrences(from: r.0, through: r.1), month = try store.occurrences(from: firstMonth, through: monthEnd), recentRows = try store.occurrences(from: recent, through: tomorrow)
        records = Array(Dictionary((primary + month + recentRows).map { ($0.id, $0) }, uniquingKeysWith: { _, new in new }).values); todayRecords = records.filter { $0.day == today }
        pausedToday = try store.metadata("pausedDay") == today
    }
    func refresh() { perform { try load() }; reschedule() }
    func changeTab(_ value: String) { tab = value; perform { try load() } }
    func changeAnchor(_ count: Int) { anchor = calendar.date(byAdding: week ? .weekOfYear : .month, value: count, to: anchor)!; selected = nil; perform { try load() } }
    func chooseDate(_ date: Date) { selected = selected.map { calendar.isDate($0, inSameDayAs: date) } == true ? nil : date; anchor = date; perform { try load() } }
    func openEditor(_ habit: Habit? = nil) { editingDirty = false; editing = habit ?? template("water") }
    func template(_ kind: String) -> Habit {
        var h = Habit(); h.kind = kind; h.startDay = today; h.effectiveAt = calendar.startOfDay(for: now)
        switch kind {
        case "stand": h.name = t("起身活动", "Stand & stretch"); h.goal = "each"; h.target = 1; h.increment = 1; h.unit = t("次", "times"); h.frequency = "weekdays"; h.times = ["10:00", "11:00", "15:00", "16:00"]; h.note = t("站起来，轻轻舒展肩颈。", "Stand up and gently stretch your shoulders.")
        case "run": h.name = t("轻快地动一动", "Move a little"); h.target = 30; h.increment = 30; h.unit = t("分钟", "min"); h.times = ["12:30"]
        case "meditate": h.name = t("静心十分钟", "A moment of calm"); h.target = 10; h.increment = 10; h.unit = t("分钟", "min"); h.times = ["18:00"]
        case "book": h.name = t("读几页好书", "Read a few pages"); h.target = 20; h.increment = 20; h.unit = t("分钟", "min"); h.times = ["20:30"]; h.group = "growth"
        case "words": h.name = t("认识新单词", "Learn new words"); h.target = 20; h.increment = 20; h.unit = t("个", "words"); h.times = ["21:00"]; h.group = "growth"
        default: h.name = t("喝杯水", "Drink water"); h.note = t("慢慢喝一杯水，让身体补充一点能量。", "Take a gentle water break and recharge.")
        }; return h
    }
    func save(_ h: Habit) {
        perform {
            let first = habits.isEmpty
            try store.save(h, now: now); editing = nil; editingDirty = false; try load(); reschedule()
            if first, !preferences.background {
                if presentReminder(title: t("开启后台提醒？", "Enable background reminders?"), message: t("ZBox 运行时，关闭习惯窗口仍会按计划提醒。退出 ZBox 后停止。", "Remind while ZBox is running, even with the habit window closed. Quitting ZBox stops reminders."), primary: t("暂不开启", "Keep off"), secondary: t("开启提醒", "Enable reminders")) { channel.send(Message("settings.patch", ["backgroundReminders": "true"])) }
            }
        }
    }
    @discardableResult func update(_ o: HabitOccurrence, _ action: String, amount: Double? = nil, note: String? = nil, minutes: Int = 0, operation: String = UUID().uuidString) -> Bool {
        do { try store.update(o.id, action: action, amount: amount, note: note, minutes: minutes, now: now, operation: operation, calendar: calendar); try load(); reschedule(); return true }
        catch { showError(error.localizedDescription); return false }
    }
    func pause(_ value: Bool) { perform { try store.setMetadata("pausedDay", value ? today : ""); if value { dismissReminder() }; try load(); reschedule() } }
    func reschedule() {
        timer?.invalidate(); timer = nil; guard store != nil, !stopping else { return }
        if !preferences.background { dismissReminder(); if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }; return }
        guard sessionActive else { dismissReminder(); return }
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "User-enabled habit reminders") }
        if preferences.isQuiet(now, calendar: calendar) { dismissReminder() }
        if let id = reminderID, let o = try? store.occurrence(id), !habits.contains(where: { $0.id == o.habit.id && !$0.paused && !$0.archived }) { dismissReminder() }
        do {
            let schedule = try HabitSchedule(store: store, preferences: preferences, now: now, calendar: calendar)
            if reminder == nil, let first = schedule.due.first { try showReminder(first) }
            else if reminder == nil, !schedule.missed.isEmpty {
                try store.setMetadata("lastSummary", String(now.timeIntervalSince1970)); showMissed(schedule.missed.count)
            }
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
            let boundaries = [today, HabitCalendar.adding(1, to: today, calendar: calendar)].flatMap { day in [preferences.quietStart, preferences.quietEnd].compactMap { HabitCalendar.instant(day: day, time: $0, calendar: calendar) } }.filter { $0 > now }
            let next = min(schedule.next ?? tomorrow, preferences.quiet ? boundaries.min() ?? tomorrow : tomorrow, tomorrow)
            timer = Timer.scheduledTimer(withTimeInterval: max(1, next.timeIntervalSince(now)), repeats: false) { [weak self] _ in Task { @MainActor in
                guard let self else { return }; self.perform { try self.load() }; self.reschedule()
            } }
        } catch { status = error.localizedDescription }
    }
    func dismissReminder() { reminderSound?.stop(); reminderSound = nil; reminder?.orderOut(nil); reminder = nil; reminderID = nil }
    func showReminder(_ o: HabitOccurrence) throws {
        guard reminder == nil else { return }; reminderID = o.id; reminderOperation = UUID().uuidString
        renderReminder(); try store.update(o.id, action: "shown", now: now); perform { try load() }
        playReminderSound()
    }
    func playReminderSound() {
        reminderSound?.stop(); reminderSound = nil
        guard preferences.sound else { return }
        reminderSound = NSSound(named: NSSound.Name(preferences.soundName)); reminderSound?.play()
    }
    func placeReminder(_ panel: NSPanel, animate: Bool = true) {
        let screen = (panel.isVisible ? panel.screen : nil) ?? NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { panel.orderFrontRegardless(); return }
        let destination = CGRect(x: frame.maxX - panel.frame.width - 24, y: frame.maxY - panel.frame.height - 24, width: panel.frame.width, height: panel.frame.height)
        let duration = animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.24 : 0
        let start = duration > 0 ? destination.offsetBy(dx: destination.width + 36, dy: 0) : destination
        panel.animationBehavior = .none; panel.setFrame(start, display: true); panel.invalidateShadow()
        panel.orderFrontRegardless()
        (panel as? HabitReminderPanel)?.slideDuration = duration
        (panel as? HabitReminderPanel)?.slideStartX = start.minX
        (panel as? HabitReminderPanel)?.slideEndX = destination.minX
        guard duration > 0 else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration; context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(destination, display: true)
        }
    }
    func renderReminder() {
        guard let id = reminderID, let o = try? store.occurrence(id) else { return }
        let entering = reminder == nil
        let panel = reminder ?? HabitReminderPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 290), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.title = t("习惯提醒", "Habit Reminders")
        let heading = label(o.habit.name, size: 17, weight: .semibold), body = label(o.habit.note.isEmpty ? t("给自己一点时间，完成这个小习惯。", "Take a moment for this little habit.") : o.habit.note, secondary: true)
        let waiting = (try? HabitSchedule(store: store, preferences: preferences, now: now, calendar: calendar).due.filter { $0.id != id }.count) ?? 0
        let queue = waiting > 0 ? t(" · 还有\(waiting)条待处理", " · \(waiting) more waiting") : ""
        let hint = label(t("习惯提醒", "Habit Reminders") + " · \(o.time) · \(o.habit.increment.formatted()) \(o.habit.unit)" + queue, size: 11, secondary: true)
        let choices = [5, 10, 30, 60].map { minutes -> ActionButton in
            let title = minutes == 60 ? t("1小时", "1 hr") : t("\(minutes)分钟", "\(minutes) min")
            let button = ActionButton(title) { [weak self] in self?.reminderAction(o, "snooze", minutes: minutes) }
            button.font = .systemFont(ofSize: 12, weight: .regular); button.backgroundTint = Style.canvas
            button.toolTip = minutes == 60 ? t("1小时后提醒", "Remind in 1 hour") : t("\(minutes)分钟后提醒", "Remind in \(minutes) minutes")
            button.identifier = NSUserInterfaceItemIdentifier("habit.reminder.snooze.\(minutes)")
            button.widthAnchor.constraint(equalToConstant: 66).isActive = true; button.heightAnchor.constraint(equalToConstant: 26).isActive = true
            return button
        }
        let later = label(t("稍后提醒", "Later"), size: 12, secondary: true)
        later.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let delays = stack([later] + choices, vertical: false, spacing: 8)
        let ignore = ActionButton(t("忽略本次", "Skip this time")) { [weak self] in self?.reminderAction(o, "ignore") }, done = ActionButton(t("立刻完成", "Complete now"), primary: true) { [weak self] in self?.reminderAction(o, "complete") }
        ignore.identifier = NSUserInterfaceItemIdentifier("habit.reminder.ignore"); done.identifier = NSUserInterfaceItemIdentifier("habit.reminder.complete")
        for button in [ignore, done] { button.font = .systemFont(ofSize: 12, weight: .medium) }
        let actionWidth = max(88, [ignore, done].map { ceil(($0.title as NSString).size(withAttributes: [.font: $0.font!]).width + 24) }.max()!)
        for button in [ignore, done] { button.widthAnchor.constraint(equalToConstant: actionWidth).isActive = true; button.heightAnchor.constraint(equalToConstant: 28).isActive = true }
        let actions = stack([NSView(), ignore, done], vertical: false, spacing: 10)
        let content = stack([heading, body, hint, delays, actions], spacing: 8)
        content.setCustomSpacing(12, after: hint); content.setCustomSpacing(16, after: delays)
        let surface = HabitReminderPanel.surface(); fill(content, in: surface, inset: 24); panel.contentView = surface
        for text in [heading, body, hint] { text.preferredMaxLayoutWidth = 352; text.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        for row in [delays, actions] { row.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        panel.setContentSize(CGSize(width: 400, height: content.fittingSize.height + 48)); (panel as? HabitReminderPanel)?.dismiss = { [weak self] in self?.dismissReminder() }
        reminder = panel; placeReminder(panel, animate: entering)
    }
    func reminderAction(_ o: HabitOccurrence, _ action: String, minutes: Int = 0) {
        guard !busy, reminderID == o.id else { return }; busy = true; defer { busy = false }
        do { try store.update(o.id, action: action, minutes: minutes, now: now, operation: reminderOperation, calendar: calendar); dismissReminder(); try load(); reschedule() } catch { showError(error.localizedDescription) }
    }
    func showMissed(_ count: Int) {
        let panel = HabitReminderPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 170), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = t("错过的提醒", "Missed reminders"); panel.isOpaque = false; panel.backgroundColor = .clear; panel.level = .floating; panel.hasShadow = true; panel.isReleasedWhenClosed = false
        let later = ActionButton(t("稍后查看", "Later")) { [weak self] in self?.dismissReminder() }, open = ActionButton(t("查看记录", "View records"), primary: true) { [weak self] in
            guard let self else { return }; self.dismissReminder(); self.tab = "calendar"; self.anchor = self.now; self.selected = self.now; self.showExpired = true; self.open(); self.channel.send(Message("usage.opened"))
        }
        let actions = stack([NSView(), later, open], vertical: false, spacing: 10)
        let buttonWidth = ceil(max(112, [later, open].map { $0.intrinsicContentSize.width }.max() ?? 112))
        for b in [later, open] { b.widthAnchor.constraint(equalToConstant: buttonWidth).isActive = true; b.heightAnchor.constraint(equalToConstant: 32).isActive = true }
        let heading = label(t("有 \(count) 条错过的提醒", "\(count) reminders were missed"), size: 17, weight: .semibold), body = label(t("休眠或安静时段的记录仍然保留，可在日历中补记。", "History is kept across sleep and quiet hours. You can log progress in the calendar."), secondary: true)
        body.preferredMaxLayoutWidth = 352
        let content = stack([heading, body, actions], spacing: 8); content.setCustomSpacing(20, after: body); actions.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true; let surface = HabitReminderPanel.surface(); fill(content, in: surface, inset: 24)
        panel.contentView = surface; panel.setContentSize(CGSize(width: 400, height: content.fittingSize.height + 48)); panel.dismiss = { [weak self] in self?.dismissReminder() }; reminder = panel; placeReminder(panel)
        playReminderSound()
    }
    func exportCSV() {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.commaSeparatedText]; panel.nameFieldStringValue = "habit-reminders.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform {
            let r = range(), values = records.filter { $0.day >= r.0 && $0.day <= r.1 && (statsDimension != "habit" || $0.habit.id == statsHabit) }
            var rows = [["Date", "Habit", "Reminded", "Completed", "Skipped", "Snoozed"]]
            for day in HabitCalendar.days(from: r.0, through: r.1, calendar: calendar) {
                for h in habits where statsDimension != "habit" || h.id == statsHabit { let s = HabitStatistics(values.filter { $0.day == day && $0.habit.id == h.id }); rows.append([day, h.name, String(s.reminders), String(s.completed), String(s.ignored), String(s.snoozed)]) }
            }
            let csv = "\u{FEFF}" + rows.map { $0.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",") }.joined(separator: "\n")
            try Data(csv.utf8).write(to: url, options: .atomic)
        }
    }
    func backup() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "习惯提醒备份-\(today).zboxhabits"; panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }; perform { try store.backup(to: url, settings: settings) }
    }
    func restore() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url,
              presentReminder(title: t("恢复备份？", "Restore backup?"), message: t("将替换当前习惯、记录及提醒偏好。恢复前会保留当前数据副本。", "This replaces habits, records and reminder preferences. A copy of the current data is kept first."), primary: t("返回", "Back"), secondary: t("恢复备份", "Restore backup")) else { return }
        timer?.invalidate(); dismissReminder()
        defer { reschedule() }
        perform {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("backups"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let fallback = root.appendingPathComponent("backups/before-restore-\(UUID().uuidString).zboxhabits")
            try store.backup(to: fallback, settings: settings)
            let values = try store.restore(from: url); if let values, !values.isEmpty { channel.send(Message("settings.patch", values)) }
            try load(); reschedule(); status = t("恢复完成，原数据副本：", "Restored. Previous data: ") + fallback.path
        }
    }
    func clearData() {
        guard presentReminder(title: t("清除习惯与记录？", "Clear habits and history?"), message: t("此操作清除本轻应用的业务记录。已导出的文件不会删除。", "This clears the app’s records. Exported files are kept."), primary: t("保留数据", "Keep data"), secondary: t("清除数据", "Clear data")) else { return }
        perform { try store.clear(); if FileManager.default.fileExists(atPath: root.appendingPathComponent("backups").path) { try FileManager.default.removeItem(at: root.appendingPathComponent("backups")) }; channel.send(Message("settings.patch", ["backgroundReminders": "false"])); dismissReminder(); try load(); reschedule() }
    }
    @discardableResult func deleteHabit(_ habit: Habit, decision: String? = nil) -> Bool {
        guard decision == "delete" || (decision == nil && presentReminder(title:t("删除这个习惯？","Delete this habit?"),message:t("将删除「\(habit.name)」及其全部提醒和打卡记录，统计也会同步移除。此操作无法撤销。","Delete “\(habit.name)” and all its reminders and check-in history. Its statistics will also be removed. This cannot be undone."),primary:t("保留习惯","Keep habit"),secondary:t("删除习惯","Delete habit"))) else { return false }
        do {
            let active = reminderID.flatMap { try? store.occurrence($0) }?.habit.id == habit.id
            try store.removeHabit(habit.id)
            if active { dismissReminder() }
            if habitDetail?.id == habit.id { habitDetail = nil; recordDirty = false }
            if detail?.habit.id == habit.id { detail = nil; recordDirty = false }
            try load(); reschedule(); return true
        } catch { showError(error.localizedDescription); return false }
    }
    func test(_ request: Message) {
        do {
            if let timestamp = request.values["now"].flatMap(Double.init) { testNow = Date(timeIntervalSince1970: timestamp) }
            if let kind = request.values["create"] {
                var h = template(kind); h.name = request.values["name"] ?? h.name
                if let times = request.values["times"] { h.times = times.split(separator: ",").map(String.init) }; try store.save(h, now: now)
            }
            if let json = request.values["save"] { let h = try JSONDecoder().decode(Habit.self, from: Data(json.utf8)); try store.save(h, now: now) }
            if let id = request.values["history"] { habitDetail = try store.habits().first { $0.id == id } }
            if let id = request.values["deleteHabit"], let habit = try store.habits().first(where: { $0.id == id }), !deleteHabit(habit,decision:request.values["decision"]) { reply(request,"cancelled"); return }
            if request.values["dismiss"] == "true" { dismissReminder() }
            if let id = request.values["reminder"] { try showReminder(store.occurrence(id)) }
            if let tab = request.values["tab"] { self.tab = tab }
            if let dimension = request.values["dimension"] { statsDimension = dimension }; if let id = request.values["habit"] { statsHabit = id }
            if request.values["editor"] == "true" { openEditor() }
            if request.values["groups"] == "true" { managingGroups = true }
            if let action = request.values["reminderAction"], let id = reminderID { reminderAction(try store.occurrence(id), action, minutes: Int(request.values["minutes"] ?? "0") ?? 0) }
            if let id = request.values["ignore"] { update(try store.occurrence(id), "ignore") }
            if let path = request.values["backup"] { try store.backup(to: URL(fileURLWithPath: path), settings: settings) }
            if let path = request.values["restore"] { if let values = try store.restore(from: URL(fileURLWithPath: path)), !values.isEmpty { channel.send(Message("settings.patch", values)) } }
            if let width = request.values["width"].flatMap(Double.init), let height = request.values["height"].flatMap(Double.init) { window?.setContentSize(CGSize(width: width, height: height)) }
            if request.values["schedule"] == "true" { reschedule() }
            if let id = request.values["complete"] { update(try store.occurrence(id), "complete") }
            if let id = request.values["snooze"] { update(try store.occurrence(id), "snooze", minutes: Int(request.values["minutes"] ?? "5") ?? 5) }
            if request.values["close"] == "true" { window?.performClose(nil) }
            try load()
            if let path = request.values["export"], let view = request.values["sheet"] == "true" ? window?.attachedSheet?.contentView : window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: bitmap); try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
            if let path = request.values["exportPanel"], let view = reminder?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: bitmap); try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
            let json = String(data: try JSONEncoder().encode(Array(records.filter { $0.day == (request.values["day"] ?? today) }.prefix(48))), encoding: .utf8)!
            var values: [String: String] = ["records": json.utf8.count < 48000 ? json : "[]", "habits": String(habits.count), "paused": String(pausedToday), "reminder": reminderID ?? "", "background": String(preferences.background), "skin": context["skin"] ?? "classic", "language": context["language"] ?? "", "theme": context["theme"] ?? ""]
            values["panelWidth"] = reminder.map { String(Double($0.frame.width)) } ?? ""
            values["panelHeight"] = reminder.map { String(Double($0.frame.height)) } ?? ""
            values["panelX"] = reminder.map { String(Double($0.frame.minX)) } ?? ""
            values["soundName"] = preferences.soundName; values["soundEnabled"] = String(preferences.sound)
            values["editorDirty"] = String(editingDirty)
            if let id = request.values["progress"] {
                let value = progress(id,day:request.values["day"] ?? today)
                values["progressAmount"] = String(value.0); values["progressTarget"] = String(value.1); values["progressUnit"] = value.2
            }
            values["soundPlaying"] = String(reminderSound?.isPlaying == true)
            values["playingSoundName"] = reminderSound?.name ?? ""
            if let panel = reminder as? HabitReminderPanel {
                values["slideDuration"] = String(panel.slideDuration); values["slideStartX"] = String(Double(panel.slideStartX)); values["slideEndX"] = String(Double(panel.slideEndX))
                values["panelOpaque"] = String(panel.isOpaque); values["panelBackgroundAlpha"] = String(Double(panel.backgroundColor.alphaComponent))
                values["panelCornerRadius"] = String(Double((panel.contentView as? Surface)?.radius ?? 0))
                values["panelLayerCornerRadius"] = String(Double(panel.contentView?.layer?.cornerRadius ?? 0))
                values["panelMasksToBounds"] = String(panel.contentView?.layer?.masksToBounds == true)
            }
            if let panel = reminder, let frame = panel.screen?.visibleFrame {
                values["panelRightInset"] = String(Double(frame.maxX-panel.frame.maxX))
                values["panelTopInset"] = String(Double(frame.maxY-panel.frame.maxY))
            }
            if let view = reminder?.contentView {
                view.layoutSubtreeIfNeeded()
                func buttons(_ node:NSView) -> [ActionButton] { (node as? ActionButton).map { [$0] } ?? node.subviews.flatMap(buttons) }
                let controls = buttons(view).map { button -> [String:String] in
                    let frame = button.convert(button.bounds,to:view)
                    return ["id":button.identifier?.rawValue ?? "", "title":button.title, "x":String(Double(frame.minX)), "y":String(Double(frame.minY)), "width":String(Double(frame.width)), "height":String(Double(frame.height))]
                }
                values["panelButtons"] = String(data:try JSONEncoder().encode(controls),encoding:.utf8)
            }
            reply(request, "ok", values)
        } catch { reply(request, "error", ["message": error.localizedDescription]) }
    }
}
private final class HabitReminderPanel: NSPanel {
    static func surface() -> Surface {
        let radius: CGFloat = 8
        let surface = Surface(Style.surface, border: Style.line, radius: radius)
        surface.wantsLayer = true; surface.layer?.cornerRadius = radius; surface.layer?.masksToBounds = true
        return surface
    }
    var dismiss: (() -> Void)?
    var slideDuration = 0.0, slideStartX: CGFloat = 0, slideEndX: CGFloat = 0
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { dismiss?() }
    override func keyDown(with event: NSEvent) { if event.keyCode == 36 || event.keyCode == 53 { dismiss?() } else { super.keyDown(with: event) } }
}
