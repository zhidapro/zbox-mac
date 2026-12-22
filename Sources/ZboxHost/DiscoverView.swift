import AppKit
import ToolboxUI

extension HostWindow {
    private var marketCategories: [String] {
        [t("全部", "All"), t("办公效率", "Productivity"), t("研发设计", "Development"),
         t("内容创作", "Content Creation"), t("生活日常", "Everyday")]
    }

    func marketFilters(selected: Int, select: @escaping (Int) -> Void) -> NSStackView {
        let ids = host.market.ids
        let chips = stack([], vertical: false, spacing: 6)
        for (index, title) in marketCategories.enumerated() {
            let count = index == 0 ? ids.count : ids.filter { HostTools.category($0) == index }.count
            let chip = marketButton("\(title) \(count)", key: "category.\(index)",
                                    tone: selected == index ? .primary : .standard) { select(index) }
            chip.setAccessibilityValue(selected == index)
            chips.addArrangedSubview(chip)
        }
        return chips
    }

    func discover(_ body: NSStackView, header: NSStackView) {
        let search = searchField(t("搜索轻应用", "Search light apps"), value: marketQuery, action: #selector(searchMarket(_:)))
        self.search = search
        let count = host.market.ids.count
        let subtitle = t("浏览全部 \(count) 款轻应用，按需安装到首页。", "Browse all \(count) light apps and add them to Home.")
        add(stack([heading(t("发现", "Discover"), subtitle), NSView(), search], vertical: false, spacing: 16), to: header)
        let chips = marketFilters(selected: marketCategory) { [weak self] index in
            self?.marketCategory = index
            self?.scroll?.contentView.scroll(to: .zero)
            self?.render()
        }
        header.addArrangedSubview(chips)
        let results = stack([], spacing: 16)
        marketResults = results
        add(results, to: body)
        updateMarketTools()
    }

    @objc func searchMarket(_ field: NSSearchField) {
        marketQuery = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        updateMarketTools()
        scroll?.contentView.scroll(to: .zero)
    }

    func updateMarketTools() {
        guard let body = marketResults else { return }
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let ids = host.market.ids.filter {
            (marketCategory == 0 || marketCategory == HostTools.category($0)) &&
                matchesMarketApp($0, query: marketQuery)
        }
        let imported = host.runtime.manifests.values.filter {
            marketCategory == 0 && HostTools.byID[$0.id] == nil && !$0.id.hasPrefix("dev.") &&
                host.runtime.states[$0.id]?.installed == true && matchesMarketApp($0.id, query: marketQuery, name: $0.name)
        }.sorted { $0.name < $1.name }
        marketView.firstSearchMatch = ids.first ?? imported.first?.id
        if let error = host.market.catalogError {
            add(stack([label(error, size: 12, secondary: true), NSView(), refreshMarketButton()], vertical: false), to: body)
        }
        if !ids.isEmpty { add(marketCards(ids), to: body) }
        for manifest in imported {
            let id = manifest.id
            let details = marketButton(t("查看详情", "Details"), key: "imported." + id) { [weak self] in self?.navigate("details:" + id) }
            add(stack([label(manifest.name, size: 15, weight: .semibold), NSView(), details, pluginStatusBadge(id)], vertical: false), to: body)
        }
        if ids.isEmpty && imported.isEmpty {
            add(label(t("没有找到相关轻应用。", "No matching light apps."), secondary: true), to: body)
        }
    }

    func marketCards(_ ids: [String]) -> NSView {
        let cards = ids.compactMap { HostTools.byID[$0] }.map { marketCard($0) }
        return grid(cards, columns: 3, gap: 14)
    }

    private func marketCard(_ item: HostTools.App) -> DiscoveryCard {
        let id = item.id
        let picture = marketIcon(id, size: 40)
        let name = label(marketName(id), size: 14, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.maximumNumberOfLines = 1
        name.toolTip = name.stringValue
        let category = label(marketCategories[HostTools.category(id)], size: 12, secondary: true)
        let details = ActionButton(t("查看详情", "Details"), symbol: "chevron") { [weak self] in
            self?.navigate("details:" + id)
        }
        details.identifier = NSUserInterfaceItemIdentifier("details." + id)
        details.setAccessibilityLabel(t("查看详情", "Details") + " · " + name.stringValue)
        details.tone = .ghost
        details.iconOnly = true
        details.glyphSize = 14
        details.widthAnchor.constraint(equalToConstant: 18).isActive = true
        let top = stack([picture, stack([name, category], spacing: 2), NSView(), details], vertical: false, spacing: 6)
        let description = label(host.market.failures[id] ?? discoverySummary(item), size: 13, secondary: true)
        description.maximumNumberOfLines = 2
        description.lineBreakMode = .byWordWrapping
        description.cell?.truncatesLastVisibleLine = true
        description.toolTip = description.stringValue
        description.heightAnchor.constraint(equalToConstant: 41).isActive = true
        let status = marketCardStatus(id)
        let actions = stack([status, NSView(), marketAction(id)], vertical: false, spacing: 5)
        let content = stack([top, description, actions], spacing: 13)
        let card = DiscoveryCard(Style.surface, border: Style.line, radius: 10)
        card.details = details
        card.hoverState.configure(picture, hoverImage: Assets.toolImage(item.icon, hovered: true))
        fill(content, in: card, inset: 15)
        for view in content.arrangedSubviews { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        return card
    }

    private func marketCardStatus(_ id: String) -> NSView {
        let market = host.market
        let info = market.info(id)
        let installed = host.runtime.states[id]?.installed == true
        let status = label("", size: 12, secondary: true)
        status.identifier = NSUserInterfaceItemIdentifier("market.status." + id)
        status.lineBreakMode = .byTruncatingTail
        status.maximumNumberOfLines = 1
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let fraction = market.progress[id] {
            let indicator = marketView.progressBar(id, fraction: fraction)
            indicator.setAccessibilityLabel(t("下载中", "Downloading") + " · " + marketName(id))
            return indicator
        } else if let error = market.failures[id] {
            status.stringValue = t("下载失败", "Failed")
            status.toolTip = error
            status.textColor = .systemRed
        } else if installed && !market.hasUpdate(id) {
            let badge = pluginStatusBadge(id)
            badge.identifier = status.identifier
            return badge
        } else if let info, info.issue == nil {
            status.stringValue = downloadSize(info.bytes)
            return stack([IconView("download", size: 14, color: Style.muted), status], vertical: false, spacing: 5)
        } else {
            status.stringValue = info?.issue ?? t("暂无可用版本", "No release available")
            status.toolTip = status.stringValue
        }
        return status
    }

    func discoverySummary(_ item: HostTools.App) -> String {
        let english: String
        switch item.id {
        case "official.screenshot": english = "Capture and annotate a selection, a window or a display."
        case "official.recording": english = "Record a screen region with optional audio and camera."
        case "official.pin": english = "Keep an image on top as a reference."
        case "official.capture-pin": english = "Capture a selection and pin it to your desktop."
        case "official.colorpicker": english = "Pick a screen color and copy its HEX, RGB or HSL value."
        case "official.clipboard": english = "Search and paste copied text, images and file references."
        case "official.switch": english = "Assign shortcuts to launch or switch to your favorite apps."
        case "official.layout": english = "Arrange windows with shortcuts or the hover menu."
        case "official.reply": english = "Group, copy and paste frequently used phrases."
        case "official.diff": english = "Compare text side by side and merge changes in either direction."
        case "official.json": english = "Validate, format and compact JSON without losing precision."
        case "official.translator": english = "Compare translations from multiple providers."
        case "official.calendar": english = "Check lunar dates, holidays and days off."
        case "official.daily-reminder": english = "Schedule reminders and track daily habits."
        case "official.input-source": english = "Switch input sources automatically for each app."
        case "official.recorder": english = "Record microphone and system audio, pause and resume."
        case "official.notes-export": english = "Export notes and attachments as Markdown or HTML."
        case "official.prompt-library": english = "Organize prompts by group, tag or star and browse markets."
        case "official.wechat-editor": english = "Edit, save and format articles for WeChat."
        case "official.sql": english = "Format and compact SQL and locate syntax errors."
        case "official.network-assistant": english = "View network details and check website connectivity."
        case "official.hot-news": english = "Browse and search trending topics across platforms."
        case "official.timestamp": english = "Convert between Unix timestamps and dates, including batches."
        case "official.image-workbench": english = "Compress, crop, combine and batch-process images locally."
        default: english = item.summary
        }
        return t(item.summary, english)
    }
}
