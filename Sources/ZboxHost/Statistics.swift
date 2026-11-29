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
        (window?.firstResponder === self ? Style.blue : Style.line).setStroke(); path.stroke()
        let text = titleOfSelectedItem ?? ""
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: Style.ink, .paragraphStyle: paragraph]
        let height = (text as NSString).size(withAttributes: attributes).height
        (text as NSString).draw(in: NSRect(x: 12, y: (bounds.height - height) / 2, width: bounds.width - 42, height: height), withAttributes: attributes)
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: bounds.width - 23, y: bounds.midY - 2))
        arrow.line(to: NSPoint(x: bounds.width - 19, y: bounds.midY + 2))
        arrow.line(to: NSPoint(x: bounds.width - 15, y: bounds.midY - 2))
        arrow.lineWidth = 1.5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
        Style.secondary.setStroke(); arrow.stroke()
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

extension HostWindow {
    func refreshStatistics() {
        guard page == "statistics", isVisible, !isMiniaturized else { return }
        statisticsPanel?.update?(Date())
    }

    func statistics(_ parent: NSStackView, header: NSStackView, now: Date = Date()) {
        let body = StatisticsPanel()
        body.orientation = .vertical; body.alignment = .leading; body.spacing = 23
        statisticsPanel = body; add(body, to: parent)
        let installed = Set(host.runtime.states.filter { $0.value.installed }.map(\.key))
        if let usagePlugin, !installed.contains(usagePlugin) { self.usagePlugin = nil }
        let titles = [t("今天", "Today"), t("过去7天", "Last 7 days"), t("过去30天", "Last 30 days"), t("过去90天", "Last 90 days"), t("过去1年", "Last year"), t("所有时间", "All time")]
        let filters = stack([], vertical: false, spacing: 5)
        let rangeButtons = UsageRange.allCases.map { range in
            let button = ActionButton(titles[range.rawValue]) { [weak self] in
                self?.usageRange = range; self?.statisticsPanel?.update?(Date())
            }
            button.tone = .chip; filters.addArrangedSubview(button); return button
        }
        filters.addArrangedSubview(NSView())
        let picker = StatisticsPicker(); picker.isBordered = false; picker.focusRingType = .none
        picker.target = self; picker.action = #selector(selectUsagePlugin(_:))
        picker.setAccessibilityLabel(t("筛选轻应用", "Filter light app"))
        picker.widthAnchor.constraint(equalToConstant: 220).isActive = true
        picker.heightAnchor.constraint(equalToConstant: 36).isActive = true
        add(stack([heading(t("统计", "Statistics"), t("记录每一次打开，了解你的轻应用使用习惯。", "See how often and how long you use your tools.")), NSView(), picker], vertical: false, spacing: 16), to: header)
        add(filters, to: header)

        let countValue = label("", size: 27, weight: .semibold), durationValue = label("", size: 27, weight: .semibold), lastValue = label("", size: 27, weight: .semibold)
        countValue.textColor = Style.adaptive(0x202938, 0xE4EAF3, clearSky: 0x3B7BF8)
        durationValue.textColor = Style.adaptive(0x202938, 0xE4EAF3, clearSky: 0x279D98)
        let rangeLabels = (0..<3).map { _ in label("", size: 12, secondary: true) }
        func metric(_ title: String, _ number: NSTextField, _ detail: NSTextField) -> NSView {
            statisticsCard(stack([label(title, size: 13, secondary: true), number, detail], spacing: 10))
        }
        add(grid([
            metric(t("使用次数", "Opens"), countValue, rangeLabels[0]),
            metric(t("使用时长", "Time open"), durationValue, rangeLabels[1]),
            metric(t("最后使用", "Last used"), lastValue, label(t("全部历史记录", "Across all time"), size: 12, secondary: true))
        ], columns: 3), to: body)
        let english = host.context["language"] == "en"
        let initial = UsageStatistics.series([], range: .today, now: now)
        let charts = [false, true].map { NSHostingView(rootView: UsageChart(buckets: initial, duration: $0, english: english)) }
        let cards = charts.enumerated().map { index, chart -> NSView in
            chart.heightAnchor.constraint(equalToConstant: 190).isActive = true
            let title = index == 1 ? t("使用时长 · 分钟", "Time open · minutes") : t("使用次数 · 次", "Opens")
            let content = stack([label(title, size: 15, weight: .semibold), chart], spacing: 18)
            chart.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            return statisticsCard(content)
        }
        add(grid(cards, columns: 2, gap: 16), to: body)
        let empty = label(t("此时间段暂无使用记录。打开轻应用后，曲线会自动更新。", "No activity in this period. Open a light app to start recording."), size: 12, secondary: true)
        let error = label("", size: 12, secondary: true)
        body.addArrangedSubview(empty); body.addArrangedSubview(error)
        add(stack([label(t("轻应用使用明细", "Light app usage"), size: 18, weight: .semibold), NSView(), rangeLabels[2]], vertical: false, spacing: 16), to: body)
        let table = stack([], spacing: 0)
        func row(_ cells: [NSTextField], id: String? = nil) -> NSView {
            let views = cells.enumerated().map { index, text -> NSView in
                text.lineBreakMode = .byTruncatingTail
                if index > 0 { text.widthAnchor.constraint(equalToConstant: index == 3 ? 164 : 108).isActive = true; text.alignment = .right }
                if index == 0, let id, ["clear-sky", "warm-workbench", "rose-white", "lavender", "minimal"].contains(Style.skin) {
                    let icon = NSImageView(); icon.image = pluginImage(id) ?? Assets.toolImage(HostTools.icons[id] ?? "box")
                    icon.widthAnchor.constraint(equalToConstant: 26).isActive = true
                    icon.heightAnchor.constraint(equalToConstant: 26).isActive = true
                    text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                    return stack([icon, text], vertical: false, spacing: 10)
                }
                return text
            }
            let content = stack(views, vertical: false, spacing: 20)
            views[0].widthAnchor.constraint(equalTo: content.widthAnchor, constant: -440).isActive = true
            content.heightAnchor.constraint(equalToConstant: id == nil ? 40 : 48).isActive = true
            return content
        }
        let headings = [t("轻应用", "Light app"), t("使用次数", "Opens"), t("使用时长", "Time open"), t("最后使用时间", "Last used")]
        add(row(headings.map { label($0, size: 12, weight: .medium, secondary: true) }), to: table)
        let detailRows = installed.map { id -> (String, (NSView, [NSTextField])) in
            let cells = (0..<4).map { _ in label("", size: 13) }
            let separator = Surface(Style.line); separator.heightAnchor.constraint(equalToConstant: 1).isActive = true
            let group = stack([], spacing: 0); add(separator, to: group); add(row(cells, id: id), to: group)
            table.addArrangedSubview(group); group.widthAnchor.constraint(equalTo: table.widthAnchor).isActive = true
            return (id, (group, cells))
        }
        let rows = Dictionary(uniqueKeysWithValues: detailRows)
        add(statisticsCard(table), to: body)
        add(label(t("成功打开一次计一次；重复唤起不叠加时长。关闭或收起面板后停止计时，后台采集不计入。\n统计仅保存在本机，停用轻应用或删除其业务数据后仍会保留。", "Each successful open counts once; overlapping opens do not multiply time. Closing or dismissing a panel stops timing; background collection is excluded.\nStatistics stay on this Mac, including after disabling a light app or deleting its data."), size: 12, secondary: true), to: body)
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
            let ids = installed.sorted {
                let left = latest[$0] ?? .distantPast, right = latest[$1] ?? .distantPast
                return left == right ? $0 < $1 : left > right
            }
            if previousOrder != ids {
                picker.removeAllItems(); picker.addItem(withTitle: t("全部轻应用", "All light apps"))
                for (index, id) in ids.enumerated() {
                    picker.addItem(withTitle: names[id] ?? records[id]?.name ?? id)
                    picker.lastItem?.representedObject = id
                    if let group = rows[id]?.0 {
                        table.removeArrangedSubview(group)
                        table.insertArrangedSubview(group, at: index + 1)
                    }
                }
                previousOrder = ids
            }
            picker.selectItem(at: usagePlugin.flatMap { ids.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
            let report = UsageStatistics.report(records, selected: usagePlugin, range: usageRange, now: now)
            for (i, button) in rangeButtons.enumerated() { button.selected = i == usageRange.rawValue; button.needsDisplay = true }
            rangeLabels.forEach { $0.stringValue = titles[self.usageRange.rawValue] }
            let count = report.buckets.reduce(0) { $0 + $1.count }, duration = report.buckets.reduce(0.0) { $0 + $1.duration }
            countValue.stringValue = String(count); durationValue.stringValue = usageDuration(duration)
            let last = (usagePlugin == nil ? ids.first : usagePlugin).flatMap { latest[$0] }
            lastValue.stringValue = last.map { $0.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: english ? "en_US" : "zh_CN"))) } ?? "—"
            for (i, chart) in charts.enumerated() { chart.rootView = UsageChart(buckets: report.buckets, duration: i == 1, english: english) }
            empty.isHidden = count != 0 || duration != 0
            error.isHidden = host.runtime.usageError == nil
            error.stringValue = host.runtime.usageError.map { self.t("统计保存失败，将自动重试：", "Could not save statistics; retrying: ") + $0 } ?? ""
            for id in ids {
                let values = [names[id] ?? records[id]?.name ?? id, String(report.details[id]?.count ?? 0), usageDuration(report.details[id]?.duration ?? 0),
                              latest[id].map(formatter.string(from:)) ?? t("尚未使用", "Never used")]
                if let cells = rows[id]?.1 {
                    for (cell, value) in zip(cells, values) { cell.stringValue = value; cell.toolTip = value }
                }
            }
        }
        body.update?(now)
    }
    func statisticsCard(_ content: NSView) -> NSView {
        let card = Surface(Style.card, border: Style.line, radius: 12)
        fill(content, in: card, inset: 18); return card
    }

    func usageDuration(_ value: TimeInterval) -> String {
        let seconds = Int(value), hours = Int(value) / 3600, minutes = Int(value) % 3600 / 60
        if hours > 0 { return t("\(hours)小时 \(minutes)分", "\(hours)h \(minutes)m") }
        if minutes > 0 { return t("\(minutes)分 \(seconds % 60)秒", "\(minutes)m \(seconds % 60)s") }
        return t("\(seconds)秒", "\(seconds)s")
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
    private var axisFormat: Date.FormatStyle {
        interval == .hour ? .dateTime.hour() : interval == .day ? .dateTime.month().day() : .dateTime.year().month()
    }
    private var countTicks: [Double] {
        let maximum = Double(buckets.map(\.count).max() ?? 0)
        let step = max(1, ceil(maximum / 3))
        return stride(from: 0.0, through: max(1, maximum * 1.15), by: step).map { $0 }
    }
    private var selected: UsageBucket? {
        guard let selectedDate else { return nil }
        return buckets.first { selectedDate >= $0.start && selectedDate < $0.end }
    }
    var body: some View {
        Chart {
            ForEach(buckets, id: \.start) { bucket in
                AreaMark(x: .value("Date", bucket.start), y: .value("Value", value(bucket)))
                    .foregroundStyle(LinearGradient(colors: [Color(nsColor: Style.accent).opacity(0.14), .clear], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Date", bucket.start), y: .value("Value", value(bucket)))
                    .foregroundStyle(Color(nsColor: Style.accent)).lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(x: .value("Date", bucket.start), y: .value("Value", value(bucket)))
                    .foregroundStyle(Color(nsColor: Style.accent)).symbolSize(buckets.count > 40 ? 5 : 18)
                    .accessibilityLabel(bucket.start.formatted())
                    .accessibilityValue(duration ? "\(Int(bucket.duration)) seconds" : "\(bucket.count) opens")
            }
            if let selected {
                RuleMark(x: .value("Date", selected.start))
                    .foregroundStyle(Color(nsColor: Style.muted))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(selected.start.formatted(.dateTime.year().month().day().hour()))
                            Text(duration ? String(format: english ? "%.2f min" : "%.2f 分钟", value(selected)) : "\(selected.count)" + (english ? " opens" : " 次"))
                        }.font(.caption).padding(8).background(Color(nsColor: Style.surface), in: RoundedRectangle(cornerRadius: 6))
                    }
            }
        }
        .chartXScale(domain: buckets.first!.start...buckets.last!.end)
        .chartYScale(domain: 0...max(1, (buckets.map(value).max() ?? 0) * 1.15))
        .chartXAxis {
            AxisMarks(values: .stride(by: interval, count: max(1, buckets.count / 4))) {
                AxisGridLine(); AxisTick(); AxisValueLabel(format: axisFormat)
            }
        }
        .chartYAxis {
            if duration { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
            else { AxisMarks(position: .leading, values: countTicks) }
        }
        .chartXSelection(value: $selectedDate)
        .foregroundStyle(Color(nsColor: Style.secondary))
        .environment(\.locale, Locale(identifier: english ? "en_US" : "zh_CN"))
    }
}
