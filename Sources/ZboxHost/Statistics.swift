import AppKit
import SwiftUI
import Charts
import ToolboxCore
import ToolboxUI

private final class StatisticsPicker: NSPopUpButton {
    private var hovering = false
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        (isHighlighted ? Style.soft : hovering ? Style.canvas : Style.surface).setFill(); path.fill()
        (window?.firstResponder === self ? Style.blue : Style.controlBorder).setStroke(); path.stroke()
        let text = titleOfSelectedItem ?? ""
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Style.ink, .paragraphStyle: paragraph]
        let height = (text as NSString).size(withAttributes: attributes).height
        Assets.draw("grid", in: NSRect(x: 12, y: bounds.midY - 8, width: 16, height: 16), color: Style.muted)
        (text as NSString).draw(in: NSRect(x: 37, y: (bounds.height - height) / 2, width: bounds.width - 70, height: height), withAttributes: attributes)
        Assets.draw("down", in: NSRect(x: bounds.width - 28, y: bounds.midY - 8, width: 16, height: 16), color: Style.muted)
    }
}

final class StatisticsPanel: NSStackView {
    var update: ((Date) -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(becameKey), name: NSWindow.didBecomeKeyNotification, object: window)
        }
    }
    @objc private func becameKey() { update?(Date()) }
}

private final class StatisticsSummary: Surface {
    private let count = label(""), duration = label(""), lastUsed = label("")
    private let english: Bool

    init(english: Bool) {
        self.english = english
        super.init(Style.adaptive(0xF6F9FE, 0x202C40), border: Style.adaptive(0xE7EEF9, 0x303F56), radius: 10)
        heightAnchor.constraint(equalToConstant: 91).isActive = true
        let titles = english ? ["Opens", "Time open", "Last used"] : ["使用次数", "使用时长", "最后使用"]
        lastUsed.toolTip = english ? "Across all time" : "全部历史记录"
        var previous: NSView?
        for (i, value) in [count, duration, lastUsed].enumerated() {
            let caption = label(titles[i], size: 13, secondary: true)
            caption.textColor = Style.adaptive(0x5A6881, 0xACBBD3)
            value.lineBreakMode = .byTruncatingTail
            value.maximumNumberOfLines = 1
            value.heightAnchor.constraint(equalToConstant: 35).isActive = true
            let column = stack([caption, value], spacing: 4)
            column.edgeInsets = NSEdgeInsets(top: 0, left: i == 0 ? 30 : 38, bottom: 0, right: 10)
            column.translatesAutoresizingMaskIntoConstraints = false
            addSubview(column)
            column.leadingAnchor.constraint(equalTo: previous?.trailingAnchor ?? leadingAnchor).isActive = true
            column.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
            if i < 2 {
                column.widthAnchor.constraint(equalTo: widthAnchor, multiplier: i == 0 ? 0.297 : 0.34).isActive = true
            } else {
                column.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
            }
            if i > 0 {
                let line = Surface(Style.adaptive(0xDBE4F1, 0x3B4B65))
                line.translatesAutoresizingMaskIntoConstraints = false
                addSubview(line)
                NSLayoutConstraint.activate([
                    line.leadingAnchor.constraint(equalTo: column.leadingAnchor),
                    line.centerYAnchor.constraint(equalTo: centerYAnchor),
                    line.heightAnchor.constraint(equalToConstant: 44),
                    line.widthAnchor.constraint(equalToConstant: 1)
                ])
            }
            previous = column
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func amount(_ text: String, color: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 28, weight: .semibold), .foregroundColor: color
        ])
        for index in text.indices where !text[index].isNumber {
            result.addAttributes([.font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: Style.secondary],
                                 range: NSRange(index...index, in: text))
        }
        return result
    }

    func update(opens: Int, time: String, last: Date?) {
        count.attributedStringValue = amount(String(opens) + (english ? "" : " 次"), color: Style.adaptive(0x2E71EA, 0x8AB3FF))
        duration.attributedStringValue = amount(time, color: Style.ink)
        let date = DateFormatter()
        date.locale = Locale(identifier: english ? "en_US" : "zh_CN")
        date.dateFormat = english ? "MMM d" : "M 月 d 日"
        let day = last.map { date.string(from: $0) + "  " } ?? ""
        date.dateFormat = english ? "h:mm a" : "HH:mm"
        let clock = last.map(date.string(from:)) ?? "—"
        let result = NSMutableAttributedString(string: day + clock, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 25, weight: .semibold), .foregroundColor: Style.ink
        ])
        result.addAttribute(.font, value: NSFont.systemFont(ofSize: 19, weight: .medium), range: NSRange(location: 0, length: day.utf16.count))
        lastUsed.attributedStringValue = result
    }
}

extension HostWindow {
    func refreshStatistics() {
        guard page == "statistics", isVisible, !isMiniaturized else { return }
        statisticsPanel?.update?(Date())
    }

    func statistics(_ parent: NSStackView, header: NSStackView, now: Date = Date()) {
        let body = StatisticsPanel()
        body.orientation = .vertical; body.alignment = .leading; body.spacing = 0
        statisticsPanel = body; add(body, to: parent)
        let installed = Set(host.runtime.states.filter { $0.value.installed }.map(\.key))
        if let usagePlugin, !installed.contains(usagePlugin) { self.usagePlugin = nil }
        let english = host.context["language"] == "en"
        let titles = [t("今天", "Today"), t("过去 7 天", "Last 7 days"), t("过去 30 天", "Last 30 days"), t("过去 90 天", "Last 90 days"), t("过去 1 年", "Last year"), t("所有时间", "All time")]
        let rangeButtons = UsageRange.allCases.map { range in
            ActionButton(titles[range.rawValue]) { [weak self] in
                self?.usageRange = range; self?.statisticsPanel?.update?(Date())
            }
        }
        let picker = StatisticsPicker(); picker.isBordered = false; picker.focusRingType = .none
        picker.target = self; picker.action = #selector(selectUsagePlugin(_:))
        picker.setAccessibilityLabel(t("筛选轻应用", "Filter light app"))
        picker.widthAnchor.constraint(equalToConstant: 161).isActive = true
        picker.heightAnchor.constraint(equalToConstant: 35).isActive = true
        let title = label(t("使用统计", "Statistics"), size: 24, weight: .semibold)
        title.maximumNumberOfLines = 1
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        let ranges = segmented(rangeButtons)
        for button in rangeButtons { button.font = .systemFont(ofSize: 12.5, weight: .medium) }
        let filters = stack([title, NSView(), ranges, picker], vertical: false, spacing: 12)
        filters.setCustomSpacing(0, after: title)
        filters.heightAnchor.constraint(equalToConstant: 36).isActive = true
        add(filters, to: header)

        let summary = StatisticsSummary(english: english)
        add(summary, to: body)
        let initial = UsageStatistics.series([], range: .today, now: now)
        let charts = [false, true].map { NSHostingView(rootView: UsageChart(buckets: initial, duration: $0, english: english)) }
        let plots = charts.enumerated().map { index, chart -> NSView in
            chart.sizingOptions = []
            chart.heightAnchor.constraint(equalToConstant: 154).isActive = true
            let title = label(index == 1 ? t("使用时长", "Time open") : t("使用次数", "Opens"), size: 14.5, weight: .semibold)
            let unit = label(index == 1 ? t("（分钟）", " (minutes)") : t("（次）", " (count)"), size: 12.5, secondary: true)
            let caption = stack([title, unit], vertical: false, spacing: 0)
            caption.edgeInsets.left = 4
            caption.heightAnchor.constraint(equalToConstant: 20).isActive = true
            let content = stack([caption, chart], spacing: 9)
            content.edgeInsets = NSEdgeInsets(top: 16, left: 0, bottom: 8, right: 0)
            chart.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            return content
        }
        add(grid(plots, columns: 2, gap: 35), to: body)
        let empty = label(t("此时间段暂无使用记录。打开轻应用后，曲线会自动更新。", "No activity in this period. Open a light app to start recording."), size: 12, secondary: true)
        let error = label("", size: 12, secondary: true)
        body.addArrangedSubview(empty); body.addArrangedSubview(error)
        let interval = label("", size: 12.5, secondary: true)
        let detailTitle = label(t("轻应用使用明细", "Light app usage"), size: 16.5, weight: .semibold)
        let details = stack([detailTitle, NSView(), IconView("calendar", size: 15), interval], vertical: false, spacing: 6)
        details.heightAnchor.constraint(equalToConstant: 49).isActive = true
        add(details, to: body)
        let table = stack([], spacing: 0)
        let headings = [t("轻应用", "Light app"), t("使用次数", "Opens"), t("使用时长", "Time open"), t("最后使用时间", "Last used")]
        let headingCells = headings.map { label($0, size: 13.5, weight: .medium, secondary: true) }
        add(listHeader(statisticsRow(headingCells), height: 40), to: table)
        let detailRows = installed.map { id -> (String, (NSView, [NSTextField])) in
            let cells = headings.indices.map { index -> NSTextField in
                if index == 0 { return label("", size: 14.5, weight: .semibold) }
                let value = label("", secondary: true)
                value.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
                return value
            }
            let separator = Surface(Style.line); separator.heightAnchor.constraint(equalToConstant: 1).isActive = true
            let group = stack([], spacing: 0)
            add(statisticsRow(cells, id: id), to: group)
            add(separator, to: group)
            add(group, to: table)
            return (id, (group, cells))
        }
        let rows = Dictionary(uniqueKeysWithValues: detailRows)
        add(table, to: body)
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd HH:mm"
        var previousOrder: [String]?
        var lastRevision: UInt64?, lastRange: UsageRange?, lastPlugin: String?, lastError: String?
        var nextCalendarChange = Date.distantPast
        body.update = { [weak self] now in
            guard let self else { return }
            let revision = host.runtime.usage.revision
            guard lastRevision != revision || lastRange != usageRange || lastPlugin != usagePlugin || lastError != host.runtime.usageError || now >= nextCalendarChange else { return }
            lastRevision = revision; lastRange = usageRange; lastPlugin = usagePlugin; lastError = host.runtime.usageError
            nextCalendarChange = Calendar.current.dateInterval(of: usageRange == .today ? .hour : .day, for: now)!.end
            let records: [String: PluginUsage], latest: [String: Date]
            do {
                let start = usageRange == .all ? nil : usageRange.start(at: now, earliest: nil, calendar: .current)
                records = try host.runtime.usage.snapshot(at: now, since: start).filter { installed.contains($0.key) }
                latest = try host.runtime.usage.lastUsedDates()
            } catch let failure {
                lastRevision = nil
                error.stringValue = failure.localizedDescription; error.isHidden = false; return
            }
            let names = host.runtime.names
            let appNames = Dictionary(uniqueKeysWithValues: installed.map { id in
                (id, self.marketName(id, installed: names[id] ?? records[id]?.name))
            })
            let ids = installed.sorted {
                let left = latest[$0] ?? .distantPast, right = latest[$1] ?? .distantPast
                return left == right ? $0 < $1 : left > right
            }
            if previousOrder != ids {
                picker.removeAllItems(); picker.addItem(withTitle: t("全部轻应用", "All light apps"))
                for (index, id) in ids.enumerated() {
                    picker.addItem(withTitle: appNames[id] ?? id)
                    picker.lastItem?.representedObject = id
                    if let group = rows[id]?.0 {
                        table.removeArrangedSubview(group)
                        table.insertArrangedSubview(group, at: index + 1)
                    }
                }
                previousOrder = ids
            }
            picker.selectItem(at: usagePlugin.flatMap { ids.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
            picker.toolTip = picker.titleOfSelectedItem
            let report = UsageStatistics.report(records, selected: usagePlugin, range: usageRange, now: now)
            for (i, button) in rangeButtons.enumerated() {
                button.selected = i == usageRange.rawValue
                button.setAccessibilityValue(button.selected)
            }
            interval.toolTip = titles[usageRange.rawValue]
            let earliest = usageRange == .all ? records.values.compactMap { $0.sessions.first?.opened }.min() : nil
            let start = usageRange.start(at: now, earliest: earliest, calendar: .current)
            interval.stringValue = usageRange == .all && earliest == nil ? titles[usageRange.rawValue] : statisticsDates(from: start, to: now, english: english)
            let count = report.buckets.reduce(0) { $0 + $1.count }, duration = report.buckets.reduce(0.0) { $0 + $1.duration }
            let last = (usagePlugin == nil ? ids.first : usagePlugin).flatMap { latest[$0] }
            summary.update(opens: count, time: usageDuration(duration), last: last)
            for (i, chart) in charts.enumerated() { chart.rootView = UsageChart(buckets: report.buckets, duration: i == 1, english: english) }
            empty.isHidden = count != 0 || duration != 0
            error.isHidden = host.runtime.usageError == nil
            error.stringValue = host.runtime.usageError.map { self.t("统计保存失败，将自动重试：", "Could not save statistics; retrying: ") + $0 } ?? ""
            for id in ids {
                let values = [appNames[id] ?? id, String(report.details[id]?.count ?? 0), usageDuration(report.details[id]?.duration ?? 0),
                              latest[id].map(formatter.string(from:)) ?? t("尚未使用", "Never used")]
                if let cells = rows[id]?.1 {
                    for (cell, value) in zip(cells, values) { cell.stringValue = value; cell.toolTip = value }
                }
            }
        }
        body.update?(now)
    }
    private func statisticsRow(_ cells: [NSTextField], id: String? = nil) -> NSView {
        let first: NSView
        if let id {
            first = stack([marketIcon(id, size: 30), cells[0]], vertical: false, spacing: 12)
        } else {
            first = cells[0]
        }
        cells[0].setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for (index, text) in cells.enumerated() {
            text.maximumNumberOfLines = 1
            text.lineBreakMode = .byTruncatingTail
            if index > 0 { text.alignment = .right }
        }
        let row = stack([first, cells[1], cells[2], NSView(), cells[3]], vertical: false, spacing: 0)
        let inset: CGFloat = 20
        row.edgeInsets = NSEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        NSLayoutConstraint.activate([
            first.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.26, constant: -inset),
            cells[1].widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.2),
            cells[2].widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.22)
        ])
        if id != nil { row.heightAnchor.constraint(equalToConstant: 43).isActive = true }
        return row
    }

    private func statisticsDates(from start: Date, to end: Date, english: Bool) -> String {
        if english {
            let formatter = DateIntervalFormatter()
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return formatter.string(from: start, to: end)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy 年 M 月 d 日"
        let from = formatter.string(from: start)
        if Calendar.current.isDate(start, inSameDayAs: end) { return from }
        if Calendar.current.isDate(start, equalTo: end, toGranularity: .year) { formatter.dateFormat = "M 月 d 日" }
        return from + "至 " + formatter.string(from: end)
    }

    func usageDuration(_ value: TimeInterval) -> String {
        let seconds = Int(value), hours = Int(value) / 3600, minutes = Int(value) % 3600 / 60
        if hours > 0 { return t("\(hours) 小时" + (minutes > 0 ? " \(minutes) 分" : ""), "\(hours)h \(minutes)m") }
        if minutes > 0 { return t("\(minutes) 分" + (seconds % 60 > 0 ? " \(seconds % 60) 秒" : ""), "\(minutes)m \(seconds % 60)s") }
        return t("\(seconds) 秒", "\(seconds)s")
    }

    @objc func selectUsagePlugin(_ sender: NSPopUpButton) {
        usagePlugin = sender.selectedItem?.representedObject as? String; statisticsPanel?.update?(Date())
    }
}

private struct UsageChart: View {
    let buckets: [UsageBucket]
    let duration: Bool
    let english: Bool
    @State private var selectedDate: Date?
    private func value(_ bucket: UsageBucket) -> Double { duration ? bucket.duration / 60 : Double(bucket.count) }
    private var interval: Calendar.Component {
        let seconds = buckets[0].end.timeIntervalSince(buckets[0].start)
        return seconds <= 3600 ? .hour : seconds <= 90000 ? .day : .month
    }
    private var dateDomain: ClosedRange<Date> {
        let first = buckets[0]
        if buckets.count == 1 {
            let half = first.end.timeIntervalSince(first.start) / 2
            return first.start.addingTimeInterval(-half)...first.start.addingTimeInterval(half)
        }
        return first.start...buckets[buckets.count - 1].start
    }
    private var dateTicks: [Date] {
        if buckets.count <= 7 { return buckets.map(\.start) }
        return (0...5).map { i in buckets[(buckets.count - 1) * i / 5].start }
    }
    private var valueTicks: [Double] {
        // Keep four evenly spaced intervals. Only time can have a fractional tick.
        let quarter = (buckets.map(value).max() ?? 0) / 4
        let step: Double
        if quarter >= 10 {
            let unit = pow(10, floor(log10(quarter))) / 2
            step = ceil(quarter / unit) * unit
        } else if duration && quarter > 0 && quarter < 1 {
            let unit: Double = quarter >= 0.1 ? 0.1 : 0.01
            step = ceil(quarter / unit) * unit
        } else {
            step = max(1, ceil(quarter))
        }
        return (0...4).map { Double($0) * step }
    }
    private var selected: UsageBucket? {
        guard let selectedDate, dateDomain.contains(selectedDate) else { return nil }
        return buckets.min {
            abs($0.start.timeIntervalSince(selectedDate)) < abs($1.start.timeIntervalSince(selectedDate))
        }
    }
    private func description(_ bucket: UsageBucket) -> String {
        duration ? String(format: english ? "%.2f min" : "%.2f 分钟", value(bucket))
                 : "\(bucket.count)" + (english ? " opens" : " 次")
    }
    var body: some View {
        let ticks = valueTicks
        let blue = Color(nsColor: Style.accent)
        let tickColor = Color(nsColor: Style.adaptive(0x637187, 0xAAB7CC))
        let axis = DateFormatter()
        axis.dateFormat = interval == .hour ? "HH:mm" : interval == .day ? "M/d" : "yyyy/M"
        return Chart {
            ForEach(buckets, id: \.start) { bucket in
                AreaMark(x: .value("Date", bucket.start), y: .value("Value", value(bucket)))
                    .foregroundStyle(LinearGradient(colors: [blue.opacity(0.21), blue.opacity(0.025)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Date", bucket.start), y: .value("Value", value(bucket)))
                    .foregroundStyle(blue).lineStyle(StrokeStyle(lineWidth: 2.25, lineCap: .round, lineJoin: .round))
                PointMark(x: .value("Date", bucket.start), y: .value("Value", value(bucket)))
                    .symbol {
                        let compact = buckets.count > 40
                        Circle().fill(Color(nsColor: Style.surface)).stroke(blue, lineWidth: compact ? 1 : 2)
                            .frame(width: compact ? 3 : 6.8, height: compact ? 3 : 6.8)
                    }
                    .accessibilityLabel(bucket.start.formatted())
                    .accessibilityValue(description(bucket))
            }
            if let selected {
                RuleMark(x: .value("Date", selected.start))
                    .foregroundStyle(Color(nsColor: Style.muted))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(selected.start, format: interval == .hour ? .dateTime.year().month().day().hour() :
                                 interval == .day ? .dateTime.year().month().day() : .dateTime.year().month())
                            Text(description(selected))
                        }.font(.caption).padding(8).background(Color(nsColor: Style.surface), in: RoundedRectangle(cornerRadius: 6))
                            .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                    }
            }
        }
        .chartXScale(domain: dateDomain, range: .plotDimension(padding: 0))
        .chartYScale(domain: 0...ticks[4], range: .plotDimension(padding: 0))
        .chartXAxis {
            AxisMarks(values: dateTicks) { mark in
                if let date = mark.as(Date.self) {
                    AxisValueLabel(anchor: .top, collisionResolution: .disabled, verticalSpacing: 10) {
                        Text(axis.string(from: date)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(tickColor)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: ticks) { mark in
                let baseline = mark.index == 0
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: baseline ? [] : [3, 4]))
                    .foregroundStyle(Color(nsColor: Style.adaptive(baseline ? 0xD9E1ED : 0xE1E8F0, 0x364357)))
                AxisValueLabel(horizontalSpacing: 12)
                    .font(.system(size: 11.5)).foregroundStyle(tickColor)
            }
        }
        .chartXSelection(value: $selectedDate)
        .padding(.init(top: 12, leading: 7, bottom: 6, trailing: interval == .month ? 26 : 22))
        .foregroundStyle(Color(nsColor: Style.ink))
        .environment(\.locale, Locale(identifier: english ? "en_US" : "zh_CN"))
    }
}
