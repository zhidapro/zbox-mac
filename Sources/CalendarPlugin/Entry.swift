import AppKit
import CalendarCore
import ToolboxCore
import ToolboxUI

@main @MainActor
final class CalendarApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let connection = PluginConnection()
    var window: NSWindow?
    var calendarView: CalendarView?
    var context: [String: String] = [:]
    private var midnight: Timer?
    private var holidayUpdater: HolidayUpdater?
    private var wakeObserver: NSObjectProtocol?
    private var clockObserver: NSObjectProtocol?

    static func main() {
        let app = NSApplication.shared, delegate = CalendarApp()
        app.delegate = delegate; app.setActivationPolicy(.accessory); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu(), appItem = NSMenuItem(), submenu = NSMenu()
        submenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        submenu.addItem(withTitle: "Quit Zhonghua Calendar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = submenu; menu.addItem(appItem); NSApp.mainMenu = menu
        connection.receive = { [weak self] in self?.receive($0) }
        connection.inspect = { [weak self] in
            guard let self else { return [:] }
            return ["windowNumber": window.map { String($0.windowNumber) } ?? "", "windows": window?.isVisible == true ? "1" : "0",
                    "selected": calendarView.map { CalendarEngine.key($0.selected) } ?? "",
                    "month": calendarView.map { CalendarEngine.key($0.month) } ?? "",
                    "today": calendarView.map { CalendarEngine.key($0.today) } ?? ""]
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.refreshClock() } }
        clockObserver = NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.refreshClock() } }
        connection.start()
    }
    func receive(_ request: Message) {
        switch request.action {
        case "context":
            context = request.values; applyContext(context)
            calendarView?.updateLanguage(context["language"] == "en")
            NSApp.mainMenu?.items.first?.submenu?.items.last?.title = context["language"] == "en" ? "Quit Zhonghua Calendar" : "退出中华日历"
            window?.title = context["language"] == "en" ? "Zhonghua Calendar" : "中华日历"
            connection.reply(request)
        case "open":
            guard request.values.isEmpty else { connection.reply(request, "error", ["code": "invalid_arguments"]); return }
            do {
                if window == nil {
                    let view = CalendarView(engine: try CalendarEngine())
                    view.updateLanguage(context["language"] == "en")
                    let value = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
                    value.title = context["language"] == "en" ? "Zhonghua Calendar" : "中华日历"
                    value.contentMinSize = CGSize(width: 640, height: 780)
                    value.isReleasedWhenClosed = false; value.delegate = self; value.contentView = view
                    window = value; calendarView = view
                    if let path = ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"] {
                        let directory = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("calendar-data")
                        holidayUpdater = HolidayUpdater(directory: directory, engine: view.engine) { [weak view] in view?.refresh() }
                        view.refresh()
                    }
                    value.center(); WindowPlacement.remember(value, key: "main")
                }
                refreshClock()
                if window?.isMiniaturized == true { window?.deminiaturize(nil) }
                window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
                connection.reply(request, "opened", ["state": "opened"])
            } catch {
                connection.reply(request, "error", ["code": "calendar_data_unavailable", "message": context["language"] == "en" ? "Calendar data could not be read. Reinstall Zhonghua Calendar." : "无法读取日历数据，请重新安装中华日历。"])
                NSApp.terminate(nil)
            }
        case "prepareClose": connection.reply(request, "close.prepared", ["allowed": "true"])
        case "stop": connection.reply(request); NSApp.terminate(nil)
        case "calendar.test" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
            guard let view = calendarView, let window else { connection.reply(request, "error"); return }
            if let raw = request.values["date"] {
                let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"; formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = CalendarEngine.calendar.timeZone
                guard let date = formatter.date(from: raw), CalendarEngine.key(date) == raw, CalendarEngine.supported(date) else { connection.reply(request, "error"); return }
                view.select(date)
            }
            if let mode = request.values["holidaysOnly"] { view.holidaysOnly = mode == "true"; view.updateLanguage(view.english) }
            if let offset = request.values["shiftMonth"].flatMap(Int.init) { view.shiftMonth(offset) }
            if let width = request.values["width"].flatMap(Double.init), let height = request.values["height"].flatMap(Double.init) {
                window.setContentSize(CGSize(width: max(640, width), height: max(780, height)))
            }
            view.layoutSubtreeIfNeeded()
            if let path = request.values["export"], let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                do { try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path)) }
                catch { connection.reply(request, "error"); return }
            }
            if request.values["close"] == "true" { connection.reply(request); window.close(); return }
            connection.reply(request)
        default: connection.reply(request, "error", ["code": "unknown_action"])
        }
    }
    private func refreshClock() {
        calendarView?.updateToday()
        holidayUpdater?.start()
        midnight?.invalidate()
        let now = Date(), start = CalendarEngine.calendar.startOfDay(for: now)
        let next = CalendarEngine.addingDays(1, to: start)
        midnight = Timer.scheduledTimer(withTimeInterval: max(1, next.timeIntervalSince(now) + 0.1), repeats: false) { [weak self] _ in Task { @MainActor in self?.refreshClock() } }
    }
    func windowWillClose(_ notification: Notification) { connection.channel.send(Message("usage.closed")) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        midnight?.invalidate()
        holidayUpdater?.stop()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        if let clockObserver { NotificationCenter.default.removeObserver(clockObserver) }
    }
}
