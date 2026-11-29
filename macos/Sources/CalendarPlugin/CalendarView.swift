import AppKit
import CalendarCore
import ToolboxUI

final class CalendarView: NSView {
    let engine: CalendarEngine
    var english = false
    private(set) var selected: Date
    private(set) var month: Date
    private(set) var today: Date
    private let yearMenu = CalendarMenu(), monthMenu = CalendarMenu(), modeMenu = CalendarMenu()
    private let previous = CalendarToolbarButton(title: "‹", target: nil, action: nil)
    private let next = CalendarToolbarButton(title: "›", target: nil, action: nil)
    private let todayButton = CalendarToolbarButton(title: "今天", target: nil, action: nil)
    private let lunarTitle = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let countdown = NSTextField(wrappingLabelWithString: "")
    private var cells: [CalendarDayButton] = []
    private var weekdays: [NSTextField] = []
    var holidaysOnly = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(engine: CalendarEngine, now: Date = Date()) {
        self.engine = engine
        today = CalendarEngine.calendar.startOfDay(for: now)
        selected = today; month = CalendarEngine.monthStart(today)
        super.init(frame: NSRect(x: 0, y: 0, width: 760, height: 800))
        for control in [yearMenu, monthMenu, modeMenu, previous, next, todayButton] as [NSControl] {
            addSubview(control); control.target = self; control.font = .systemFont(ofSize: 15)
        }
        yearMenu.action = #selector(changeYear); monthMenu.action = #selector(changeMonth)
        modeMenu.action = #selector(changeCountdownMode)
        previous.action = #selector(previousMonth); next.action = #selector(nextMonth); todayButton.action = #selector(goToday)
        yearMenu.font = .systemFont(ofSize: 17, weight: .medium)
        monthMenu.font = .systemFont(ofSize: 17, weight: .medium)
        modeMenu.font = .systemFont(ofSize: 14, weight: .medium)
        todayButton.accent = true
        yearMenu.setAccessibilityIdentifier("calendar.year"); monthMenu.setAccessibilityIdentifier("calendar.month")
        modeMenu.setAccessibilityIdentifier("calendar.countdownMode"); todayButton.setAccessibilityIdentifier("calendar.today")
        previous.setAccessibilityIdentifier("calendar.previous"); next.setAccessibilityIdentifier("calendar.next")
        for _ in 0..<7 {
            let field = NSTextField(labelWithString: ""); field.alignment = .center; field.font = .systemFont(ofSize: 13)
            weekdays.append(field); addSubview(field)
        }
        for _ in 0..<42 {
            let cell = CalendarDayButton()
            cell.choose = { [weak self] date in self?.select(date) }
            cell.move = { [weak self] offset in self?.moveSelection(offset) }
            cells.append(cell); addSubview(cell)
        }
        lunarTitle.font = .systemFont(ofSize: 20, weight: .semibold)
        detail.font = .systemFont(ofSize: 12)
        countdown.font = .systemFont(ofSize: 17, weight: .medium)
        for field in [lunarTitle, detail, countdown] {
            field.isSelectable = true; addSubview(field)
        }
        updateLanguage(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    func text(_ zh: String, _ en: String) -> String { english ? en : zh }
    func updateLanguage(_ english: Bool) {
        self.english = english
        yearMenu.removeAllItems(); yearMenu.addItems(withTitles: CalendarEngine.years.map { "\($0)" + text("年", "") })
        monthMenu.removeAllItems()
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US")
        monthMenu.addItems(withTitles: english ? formatter.monthSymbols : (1...12).map { "\($0)月" })
        modeMenu.removeAllItems(); modeMenu.addItems(withTitles: [text("节日倒计时", "Next festival"), text("中国假期倒计时", "Next China holiday")])
        modeMenu.selectItem(at: holidaysOnly ? 1 : 0)
        todayButton.title = text("今天", "Today")
        yearMenu.setAccessibilityLabel(text("年份", "Year")); monthMenu.setAccessibilityLabel(text("月份", "Month"))
        modeMenu.setAccessibilityLabel(text("倒计时范围", "Countdown scope"))
        previous.setAccessibilityLabel(text("上个月", "Previous month")); next.setAccessibilityLabel(text("下个月", "Next month"))
        for (index, field) in weekdays.enumerated() {
            field.stringValue = (english ? ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"] : ["一", "二", "三", "四", "五", "六", "日"])[index]
            field.textColor = index >= 5 ? CalendarDayButton.red : Style.secondary
        }
        refresh()
    }
    func updateToday(_ now: Date = Date()) {
        let value = CalendarEngine.calendar.startOfDay(for: now)
        guard value != today else { return }
        if selected == today { selected = value; month = CalendarEngine.monthStart(value) }
        today = value; refresh()
    }
    func select(_ date: Date) {
        guard CalendarEngine.supported(date) else { return }
        selected = date; month = CalendarEngine.monthStart(date); refresh()
    }
    func moveSelection(_ days: Int) { select(CalendarEngine.addingDays(days, to: selected)) }
    func shiftMonth(_ count: Int) {
        if let date = CalendarEngine.calendar.date(byAdding: .month, value: count, to: month), CalendarEngine.supported(date) { select(date) }
    }
    @objc private func previousMonth() { shiftMonth(-1) }
    @objc private func nextMonth() { shiftMonth(1) }
    @objc private func goToday() { updateToday(); select(today) }
    @objc private func changeYear() { select(CalendarEngine.date(CalendarEngine.years.lowerBound + yearMenu.indexOfSelectedItem, CalendarEngine.calendar.component(.month, from: month), 1)) }
    @objc private func changeMonth() { select(CalendarEngine.date(CalendarEngine.calendar.component(.year, from: month), monthMenu.indexOfSelectedItem + 1, 1)) }
    @objc private func changeCountdownMode() { holidaysOnly = modeMenu.indexOfSelectedItem == 1; refresh() }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: moveSelection(-1)
        case 124: moveSelection(1)
        case 125: moveSelection(7)
        case 126: moveSelection(-7)
        case 116: shiftMonth(-1)
        case 121: shiftMonth(1)
        default: super.keyDown(with: event)
        }
    }
    func refresh() {
        let year = CalendarEngine.calendar.component(.year, from: month)
        yearMenu.selectItem(at: year - CalendarEngine.years.lowerBound)
        monthMenu.selectItem(at: CalendarEngine.calendar.component(.month, from: month) - 1)
        previous.isEnabled = month > CalendarEngine.date(1901, 1, 1)
        next.isEnabled = month < CalendarEngine.date(2099, 12, 1)
        let dates = CalendarEngine.monthGrid(month)
        for (cell, date) in zip(cells, dates) {
            cell.info = engine.day(date); cell.english = english
            cell.inMonth = CalendarEngine.monthStart(date) == month
            cell.today = date == today; cell.selected = date == selected
            cell.isEnabled = CalendarEngine.supported(date); cell.updateAccessibility(); cell.needsDisplay = true
        }
        let day = engine.day(selected)
        lunarTitle.stringValue = text(day.lunarDescription, "Lunar " + day.lunarNumeric)
        var descriptions = [CalendarEngine.key(selected)] + (english ? [] : [day.zodiac])
        if let holiday = day.holiday { descriptions.append(text(holiday.name + (holiday.isOffDay ? " · 放假" : " · 调休上班"), holiday.isOffDay ? "China: holiday" : "China: make-up workday")) }
        descriptions += day.events.map { $0.title(english: english) }
        if !engine.holidayYears.contains(CalendarEngine.calendar.component(.year, from: selected)) {
            descriptions.append(text("中国调休安排暂未收录", "China holiday schedule unavailable"))
        }
        detail.stringValue = descriptions.joined(separator: "  ·  ")
        if let upcoming = engine.countdown(from: today, holidaysOnly: holidaysOnly) {
            let names = upcoming.events.map { $0.title(english: english) }.joined(separator: " / ")
            countdown.stringValue = upcoming.days == 0
                ? text(holidaysOnly ? "正在放假 · " + names : "今天是 " + names, holidaysOnly ? "Holiday today · " + names : "Today · " + names)
                : text("距离 " + names + " 还有 \(upcoming.days) 天", "\(upcoming.days) days until " + names)
        } else {
            countdown.stringValue = text(holidaysOnly ? "下一次中国假期安排未收录" : "已超出节日查询范围", holidaysOnly ? "Next China holiday schedule unavailable" : "Outside the supported festival range")
        }
        needsLayout = true; needsDisplay = true
    }
    override func layout() {
        super.layout()
        let inset: CGFloat = 24, width = bounds.width - 2 * inset
        let top: CGFloat = 24, controlHeight: CGFloat = 44
        modeMenu.frame = NSRect(x: inset, y: top, width: english ? 188 : 164, height: controlHeight)
        let monthWidth: CGFloat = english ? 132 : 84
        let navigationWidth: CGFloat = 110 + 8 + 36 + 4 + monthWidth + 4 + 36
        let start = bounds.midX - navigationWidth / 2
        yearMenu.frame = NSRect(x: start, y: top, width: 110, height: controlHeight)
        previous.frame = NSRect(x: yearMenu.frame.maxX + 8, y: top, width: 36, height: controlHeight)
        monthMenu.frame = NSRect(x: previous.frame.maxX + 4, y: top, width: monthWidth, height: controlHeight)
        next.frame = NSRect(x: monthMenu.frame.maxX + 4, y: top, width: 36, height: controlHeight)
        todayButton.frame = NSRect(x: bounds.width - inset - 84, y: top, width: 84, height: controlHeight)
        // Keep full labels and comfortable spacing at the minimum window width.
        let compact = next.frame.maxX + 16 > todayButton.frame.minX || modeMenu.frame.maxX + 16 > yearMenu.frame.minX
        if compact {
            let offset = inset - start
            for control in [yearMenu, previous, monthMenu, next] as [NSControl] {
                control.frame.origin.x += offset; control.frame.origin.y = 80
            }
        }
        let weekY: CGFloat = compact ? 146 : 92
        let column = width / 7
        for (i, field) in weekdays.enumerated() { field.frame = NSRect(x: inset + CGFloat(i) * column, y: weekY, width: column, height: 22) }
        func height(_ field: NSTextField, width: CGFloat) -> CGFloat {
            let value = NSAttributedString(string: field.stringValue, attributes: [.font: field.font!])
            return ceil(value.boundingRect(with: CGSize(width: width - 4, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 4
        }
        let footerWidth = width - 32
        let detailH = height(detail, width: footerWidth), countdownH = height(countdown, width: footerWidth)
        let footerH = 28 + detailH + countdownH + 48
        let footerY = bounds.height - 24 - footerH
        let gridY = weekY + 30, row = (footerY - gridY - 14) / 6
        for (i, cell) in cells.enumerated() {
            cell.frame = NSRect(x: inset + CGFloat(i % 7) * column + 4, y: gridY + CGFloat(i / 7) * row + 3, width: column - 8, height: row - 6)
        }
        lunarTitle.frame = NSRect(x: inset + 16, y: footerY + 14, width: footerWidth, height: 28)
        detail.frame = NSRect(x: inset + 16, y: lunarTitle.frame.maxY + 4, width: footerWidth, height: detailH)
        countdown.frame = NSRect(x: inset + 16, y: detail.frame.maxY + 16, width: footerWidth, height: countdownH)
    }
    override func draw(_ dirtyRect: NSRect) {
        Style.surface.setFill(); bounds.fill()
        NSGradient(starting: Style.adaptive(0xF0F8FF, 0x243448, minimal: (0xF9F9F9, 0x212121)), ending: Style.surface)?.draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: 160), angle: 90)
        let top = lunarTitle.frame.minY - 14
        Style.adaptive(0xF6F7FB, 0x252F3E, minimal: (0xF9F9F9, 0x2F2F2F)).setFill()
        NSBezierPath(roundedRect: NSRect(x: 24, y: top, width: bounds.width - 48, height: bounds.height - top - 24), xRadius: 14, yRadius: 14).fill()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance(); needsDisplay = true
        cells.forEach { $0.needsDisplay = true }
    }
}

final class CalendarDayButton: NSButton {
    static let red = Style.adaptive(0xF23E43, 0xFF8588)
    var info: CalendarDay?
    var inMonth = true, today = false, selected = false, english = false
    var choose: ((Date) -> Void)?
    var move: ((Int) -> Void)?
    override var isFlipped: Bool { true }
    init() {
        super.init(frame: .zero); title = ""; isBordered = false; target = self; action = #selector(clicked)
        setButtonType(.momentaryChange); focusRingType = .exterior
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func clicked() { if let info { choose?(info.date) } }
    override func keyDown(with event: NSEvent) {
        if let offset = [123: -1, 124: 1, 125: 7, 126: -7][Int(event.keyCode)] { move?(offset) }
        else { super.keyDown(with: event) }
    }
    func updateAccessibility() {
        guard let info else { return }
        let badge = info.holiday.map { english ? ($0.isOffDay ? "Holiday" : "Make-up workday") : ($0.isOffDay ? "休" : "班") } ?? ""
        let value = [info.key, english ? "Lunar " + info.lunarNumeric : info.lunarDescription] + info.events.map { $0.title(english: english) } + [badge, today ? (english ? "Today" : "今天") : ""]
        let text = value.filter { !$0.isEmpty }.joined(separator: " · ")
        setAccessibilityLabel(text); setAccessibilityIdentifier("calendar.day." + info.key); toolTip = text
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let info else { return }
        let rect = bounds.insetBy(dx: 2, dy: 2)
        let shape = NSBezierPath(roundedRect: rect, xRadius: 13, yRadius: 13)
        if info.holiday?.isOffDay == true {
            Style.adaptive(0xFFF5F5, 0x3A2B36).setFill(); shape.fill()
        } else if selected { Style.soft.setFill(); shape.fill() }
        if today || selected {
            Style.blue.withAlphaComponent(today ? 1 : 0.45).setStroke(); shape.lineWidth = today ? 2 : 1; shape.stroke()
        }
        let red = info.holiday?.isOffDay ?? info.weekend
        let color = (today ? Style.blue : red ? Self.red : Style.ink).withAlphaComponent(inMonth ? 1 : 0.3)
        func drawText(_ text: String, _ frame: NSRect, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) {
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center; paragraph.lineBreakMode = .byWordWrapping
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph]).draw(in: frame)
        }
        let dayY: CGFloat = max(4, (rect.height - 65) / 2)
        let numberWidth = bounds.width - (english && (info.holiday != nil || today) ? 38 : 8)
        drawText(String(info.day), NSRect(x: 4, y: dayY, width: numberWidth, height: 32), size: 26, color: color, weight: .medium)
        let event = info.events.first
        let subtitle = event?.title(english: english) ?? (english ? info.lunarNumeric : info.lunarLabel)
        drawText(subtitle, NSRect(x: 4, y: dayY + 32, width: bounds.width - 8, height: bounds.height - dayY - 34), size: english ? 10 : 12, color: color)
        if let holiday = info.holiday {
            let badge = NSRect(x: bounds.width - (english ? 32 : 23), y: 1, width: english ? 29 : 20, height: 19)
            (holiday.isOffDay ? Self.red : Style.adaptive(0x565F80, 0x7785A8)).setFill()
            NSBezierPath(roundedRect: badge, xRadius: 5, yRadius: 5).fill()
            drawText(english ? (holiday.isOffDay ? "Off" : "Work") : (holiday.isOffDay ? "休" : "班"), badge.insetBy(dx: 1, dy: 2), size: english ? 9 : 12, color: .white)
        } else if today {
            let badge = NSRect(x: bounds.width - (english ? 38 : 23), y: 1, width: english ? 35 : 20, height: 19)
            Style.blue.setFill(); NSBezierPath(roundedRect: badge, xRadius: 5, yRadius: 5).fill()
            drawText(english ? "Today" : "今", badge.insetBy(dx: 1, dy: 2), size: english ? 9 : 12, color: Style.primaryInk)
        }
    }
}
