import AppKit
import ToolboxUI

struct WelcomeSelection {
    // nil means the user has not yet changed the catalog defaults. An empty set
    // is an explicit choice, even when a background catalog refresh completes.
    var choices: Set<String>?
    var category: Int?
    var batch: [String] = []
    var failed = Set<String>()
    weak var progress: NSProgressIndicator?
    weak var status: NSTextField?
}

private final class WelcomeCard: NSButton {
    private let choose: () -> Void

    init(checked: Bool, choose: @escaping () -> Void) {
        self.choose = choose
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.pushOnPushOff)
        state = checked ? .on : .off
        setAccessibilityRole(.checkBox)
        target = self
        action = #selector(selectCard)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func selectCard() { choose() }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func draw(_ dirtyRect: NSRect) {
        let checked = state == .on
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 11, yRadius: 11)
        (checked ? Style.soft : Style.surface).setFill()
        border.fill()
        (checked || isHighlighted ? Style.accent : Style.line).setStroke()
        border.lineWidth = checked ? 1.5 : 1
        border.stroke()

        let circle = NSRect(x: bounds.width - 34, y: bounds.midY - 9, width: 18, height: 18)
        let check = NSBezierPath(ovalIn: circle)
        if checked {
            Style.accent.setFill()
            check.fill()
            Assets.draw("check", in: circle.insetBy(dx: 2, dy: 2), color: Style.primaryInk)
        } else {
            Style.muted.withAlphaComponent(0.65).setStroke()
            check.stroke()
        }
    }
}

extension HostWindow {
    private var welcomeIDs: [String] {
        let market = host.market
        if let category = welcome.category {
            return market.ids.filter { category == 0 || HostTools.category($0) == category }
        }
        if market.recommended.isEmpty { return market.ids }
        let defaults = market.preselected
        return defaults + market.recommended.filter { !defaults.contains($0) }
    }

    private func canChoose(_ id: String) -> Bool {
        guard host.runtime.states[id]?.installed != true, let info = host.market.info(id) else { return false }
        return info.issue == nil
    }

    private var selectedWelcomeIDs: [String] {
        let market = host.market
        let chosen = welcome.choices ?? Set(market.preselected)
        return market.ids.filter { chosen.contains($0) && canChoose($0) }
    }

    func renderWelcome(in root: NSView, below header: NSView) {
        let market = host.market
        let busy = !welcome.batch.isEmpty
        let expanded = welcome.category != nil
        let ids = welcomeIDs
        let chosen = selectedWelcomeIDs
        let heading = hostLabel(t("欢迎使用 ZBox", "Welcome to ZBox"), expanded ? .pageTitle : .display)
        let help = hostLabel(t("选择你常用的轻应用，之后也可以随时在「发现」中添加。",
                           "Choose your favorite light apps. You can always add more in Discover."), .subtitle)
        let intro = stack([heading, help], spacing: 6)
        intro.alignment = expanded ? .leading : .centerX
        let welcomeTitle = stack([Assets.brand(size: expanded ? 46 : 58), intro], vertical: !expanded, spacing: 9)
        if !expanded { welcomeTitle.alignment = .centerX }
        let hasRecommendations = !market.recommended.isEmpty
        let title = expanded || !hasRecommendations ? t("全部轻应用", "All light apps") : t("推荐轻应用", "Recommended light apps")
        let more: String
        if hasRecommendations {
            more = expanded ? t("返回推荐", "Back to recommendations") : t("查看全部 \(market.ids.count) 款", "View all \(market.ids.count)")
        } else {
            more = expanded ? t("收起分类", "Hide categories") : t("按分类浏览", "Browse by category")
        }
        let changeView = marketButton(more, key: "welcomeList", symbol: expanded ? "back" : nil) { [weak self] in
            self?.welcome.category = expanded ? nil : 0
            self?.scroll?.contentView.scroll(to: .zero)
            self?.render()
        }
        changeView.identifier = NSUserInterfaceItemIdentifier("welcome.all")
        let titlebar = stack([hostLabel(title, .sectionTitle), NSView(), changeView], vertical: false)
        let listHeader = stack([], spacing: 10)
        add(titlebar, to: listHeader)
        if let category = welcome.category {
            listHeader.addArrangedSubview(marketFilters(selected: category) { [weak self] selected in
                self?.welcome.category = selected
                self?.scroll?.contentView.scroll(to: .zero)
                self?.render()
            })
        }

        let content = stack([], spacing: 12)
        if let error = market.catalogError {
            add(stack([hostLabel(error, .caption), NSView(), refreshMarketButton()], vertical: false), to: content)
        }
        if !welcome.failed.isEmpty {
            let failed = market.ids.filter { welcome.failed.contains($0) }
            let failures = failed.map { marketName($0) }.joined(separator: t("、", ", "))
            let reason = failed.compactMap { market.failures[$0] }.first ?? t("下载已取消。", "Download canceled.")
            add(notice(t("未完成的轻应用有\(failures)。", "Unfinished downloads include \(failures). ") + reason), to: content)
        }
        let cards = ids.compactMap { HostTools.byID[$0] }.map { item in
            welcomeCard(item, checked: chosen.contains(item.id), busy: busy)
        }
        if !cards.isEmpty { add(grid(cards, columns: 3), to: content) }
        let list = NSScrollView()
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.scrollerStyle = .overlay
        list.drawsBackground = false
        scroll = list
        let document = PageView()
        document.translatesAutoresizingMaskIntoConstraints = false
        list.documentView = document
        document.widthAnchor.constraint(equalTo: list.contentView.widthAnchor).isActive = true
        fill(content, in: document, inset: 2)

        let footer = Surface(Style.surface)
        let buttons = busy ? welcomeTransferActions() : welcomeActions(chosen)
        footer.addSubview(buttons)
        buttons.translatesAutoresizingMaskIntoConstraints = false
        for view in [welcomeTitle, listHeader, list, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        let preferredWidth = list.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -100)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            welcomeTitle.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 22),
            expanded ? welcomeTitle.leadingAnchor.constraint(equalTo: list.leadingAnchor) : welcomeTitle.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            listHeader.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            listHeader.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            listHeader.topAnchor.constraint(equalTo: welcomeTitle.bottomAnchor, constant: expanded ? 12 : 18),
            list.topAnchor.constraint(equalTo: listHeader.bottomAnchor, constant: 9),
            list.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            list.widthAnchor.constraint(lessThanOrEqualToConstant: 896), preferredWidth,
            list.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),
            footer.heightAnchor.constraint(equalToConstant: 76),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            buttons.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            buttons.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            buttons.centerYAnchor.constraint(equalTo: footer.centerYAnchor)
        ])
    }

    private func welcomeCard(_ item: HostTools.App, checked: Bool, busy: Bool) -> NSView {
        let id = item.id
        let installed = host.runtime.states[id]?.installed == true
        let card = WelcomeCard(checked: checked || installed) { [weak self] in
            guard let self, welcome.batch.isEmpty, canChoose(id) else { return }
            var choices = Set(selectedWelcomeIDs)
            if !choices.insert(id).inserted { choices.remove(id) }
            welcome.choices = choices
            welcome.failed.removeAll()
            render()
            if let current = scroll?.documentView?.viewWithID("welcome.pick." + id) { makeFirstResponder(current) }
        }
        let name = marketName(id)
        let info = host.market.info(id)
        card.setAccessibilityLabel(name)
        card.identifier = NSUserInterfaceItemIdentifier("welcome.pick." + id)
        card.isEnabled = !busy && canChoose(id)
        let subtitle: String
        if installed { subtitle = t("已安装", "Installed") }
        else if !canChoose(id) { subtitle = info?.issue ?? t("暂无可用版本", "No release available") }
        else { subtitle = welcomeCaption(item) }
        card.toolTip = info?.issue ?? info.map { "\(name) · " + downloadSize($0.bytes) + "\n" + discoverySummary(item) }
        let caption = hostLabel(subtitle, welcome.category == nil ? .detail : .caption)
        caption.maximumNumberOfLines = 2
        caption.lineBreakMode = .byWordWrapping
        caption.cell?.truncatesLastVisibleLine = true
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let nameLabel = hostLabel(name, .headline)
        nameLabel.maximumNumberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        let text = stack([nameLabel], spacing: 5)
        add(caption, to: text)
        let content = stack([marketIcon(id, size: 42), text], vertical: false, spacing: 8)
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            content.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -40),
            card.heightAnchor.constraint(equalToConstant: 80)
        ])
        return card
    }

    private func welcomeCaption(_ item: HostTools.App) -> String {
        switch item.id {
        case "official.screenshot": return t("区域截图与标注", "Capture and annotate")
        case "official.recording": return t("录制画面和声音", "Record video and audio")
        case "official.clipboard": return t("查找剪贴板历史", "Find copied items")
        case "official.translator": return t("多渠道对照翻译", "Compare translations")
        case "official.pin": return t("将图片悬浮在桌面", "Keep images on top")
        case "official.colorpicker": return t("提取屏幕颜色", "Pick screen colors")
        case "official.json": return t("格式化与校验 JSON", "Format and validate")
        case "official.image-workbench": return t("压缩、裁剪与拼图", "Crop and combine")
        case "official.daily-reminder": return t("定时提醒与打卡", "Track daily habits")
        default: return marketCaption(item)
        }
    }

    private func welcomeActions(_ selected: [String]) -> NSStackView {
        let bytes = selected.reduce(0) { $0 + (host.market.info($1)?.bytes ?? 0) }
        let total = hostLabel(t("已选 \(selected.count) 款", "\(selected.count) selected"), .control)
        let size = hostLabel(t("预计下载 ", "Download ") + downloadSize(bytes), .caption)
        let text = selected.isEmpty ? t("恢复推荐", "Restore defaults") : t("清空选择", "Clear selection")
        let clear = ActionButton(text) { [weak self] in
            self?.welcome.choices = selected.isEmpty ? nil : []
            self?.welcome.failed.removeAll()
            self?.render()
        }
        clear.identifier = NSUserInterfaceItemIdentifier("welcome.clear")
        clear.tone = .text
        clear.isEnabled = !selected.isEmpty || host.market.preselected.contains(where: canChoose)
        let skip = ActionButton(t("暂时跳过", "Skip for now")) { [weak self] in self?.finishWelcome() }
        skip.tone = .ghost
        skip.identifier = NSUserInterfaceItemIdentifier("welcome.skip")
        let retry = !welcome.failed.isEmpty
        let install = ActionButton(retry ? t("重试失败项", "Retry failed") : t("安装并使用", "Install and start"),
                                   symbol: "download", primary: !selected.isEmpty) { [weak self] in self?.beginWelcomeInstall() }
        install.identifier = NSUserInterfaceItemIdentifier("welcome.install")
        install.isEnabled = !selected.isEmpty
        return stack([total, size, clear, NSView(), skip, install], vertical: false, spacing: 14)
    }

    private func welcomeTransferActions() -> NSStackView {
        let progress = NSProgressIndicator()
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        let status = hostLabel("", .control)
        status.setContentCompressionResistancePriority(.required, for: .horizontal)
        status.setContentHuggingPriority(.required, for: .horizontal)
        welcome.status = status
        welcome.progress = progress
        updateWelcomeProgress()
        let cancel = ActionButton(t("取消安装", "Cancel installation")) { [weak self] in
            guard let self else { return }
            for id in welcome.batch { host.market.cancel(id) }
        }
        cancel.identifier = NSUserInterfaceItemIdentifier("welcome.cancel")
        return stack([status, progress, cancel], vertical: false, spacing: 20)
    }

    func updateWelcomeProgress() {
        let ids = welcome.batch
        guard !ids.isEmpty else { return }
        let fraction = ids.reduce(0.0) { partial, id in
            partial + (host.runtime.states[id]?.installed == true ? 1 : host.market.progress[id] ?? 0)
        } / Double(ids.count)
        welcome.status?.stringValue = t("正在安装 \(ids.count) 款轻应用", "Installing \(ids.count) light apps") + " · \(Int(fraction * 100))%"
        welcome.progress?.doubleValue = fraction
    }

    private func beginWelcomeInstall() {
        let ids = selectedWelcomeIDs
        guard !ids.isEmpty, welcome.batch.isEmpty else { return }
        welcome.batch = ids
        welcome.failed.removeAll()
        render()
        host.market.installAll(ids) { [weak self] results in
            guard let self else { return }
            welcome.batch = []
            let failed = Set(ids.filter { if case .success? = results[$0] { return false }; return true })
            welcome.choices = failed
            welcome.failed = failed
            if failed.isEmpty { finishWelcome() }
            else { scroll?.contentView.scroll(to: .zero); render() }
        }
    }

    private func finishWelcome() {
        do {
            try host.market.finishWelcome()
            welcome = WelcomeSelection()
            navigate("home")
        } catch {
            render()
            showError(error.localizedDescription)
        }
    }
}

private extension NSView {
    func viewWithID(_ id: String) -> NSView? {
        if identifier?.rawValue == id { return self }
        return subviews.lazy.compactMap { $0.viewWithID(id) }.first
    }
}
