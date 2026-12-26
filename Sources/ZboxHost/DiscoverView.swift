import AppKit
import ToolboxUI

extension HostWindow {
    private var marketCategories: [String] {
        [t("全部", "All"), t("办公效率", "Productivity"), t("研发设计", "Development"),
         t("内容创作", "Content Creation"), t("生活日常", "Everyday")]
    }

    func marketFilters(selected: Int, select: @escaping (Int) -> Void) -> NSView {
        let ids = host.market.ids
        let titles = marketCategories.enumerated().map { index, title in
            let count = index == 0 ? ids.count : ids.filter { HostTools.category($0) == index }.count
            return "\(title) \(count)"
        }
        return marketSegments(titles, key: "category", selected: selected, extraWidth: 12, select: select)
    }

    func discover(_ body: NSStackView, header: NSStackView) {
        let search = searchField(t("搜索轻应用", "Search light apps"), value: marketQuery, action: #selector(searchMarket(_:)))
        self.search = search
        let heading = hostLabel(t("发现", "Discover"), .pageTitle)
        let title = stack([heading, NSView(), search], vertical: false, spacing: 12)
        title.heightAnchor.constraint(equalToConstant: 36).isActive = true
        header.spacing = 24
        add(title, to: header)
        let chips = marketFilters(selected: marketCategory) { [weak self] index in
            self?.marketCategory = index
            self?.scroll?.contentView.scroll(to: .zero)
            self?.render()
        }
        chips.identifier = NSUserInterfaceItemIdentifier("market.categories")
        chips.widthAnchor.constraint(equalToConstant: chips.fittingSize.width).isActive = true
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
        let matches = ids + imported.map(\.id)
        marketView.firstSearchMatch = matches.first
        if let error = host.market.catalogError {
            add(stack([hostLabel(error, .caption), NSView(), refreshMarketButton()], vertical: false), to: body)
        }
        if matches.isEmpty {
            add(hostLabel(t("没有找到相关轻应用。", "No matching light apps."), .detail), to: body)
        } else {
            add(marketCards(matches), to: body)
        }
    }

    func marketCards(_ ids: [String]) -> NSView {
        let list = stack([], spacing: 0)
        let rule = Surface(Style.line)
        rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
        add(rule, to: list)
        for index in stride(from: 0, to: ids.count, by: 2) {
            let first = marketCard(ids[index])
            let second = index + 1 < ids.count ? marketCard(ids[index + 1]) : NSView()
            let row = stack([first, second], vertical: false, spacing: 36)
            row.distribution = .fillEqually
            add(row, to: list)
        }
        return list
    }

    private func marketCard(_ id: String) -> DiscoveryCard {
        let item = HostTools.byID[id]
        let picture = marketIcon(id, size: 44)
        let name = hostLabel(marketName(id), .headline)
        name.lineBreakMode = .byTruncatingTail
        name.maximumNumberOfLines = 1
        name.toolTip = name.stringValue
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let divider = Surface(Style.controlBorder)
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 13).isActive = true
        let section = item == nil ? t("本地导入", "Imported") : marketCategories[HostTools.category(id)]
        let category = hostLabel(section, .caption)
        category.textColor = Style.muted
        category.maximumNumberOfLines = 1
        let heading = stack([name, divider, category], vertical: false, spacing: 8)

        let summary = item.map(marketCaption) ?? host.runtime.manifests[id]?.localizedSummary(localLanguage) ?? t("查看轻应用详情", "View light app details")
        let description = hostLabel(host.market.failures[id] ?? summary, .detail)
        description.maximumNumberOfLines = 2
        description.lineBreakMode = .byWordWrapping
        description.cell?.truncatesLastVisibleLine = true
        description.toolTip = host.market.failures[id] ?? item.map(discoverySummary) ?? (id + "\n" + summary)
        description.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let words = stack([heading], spacing: 5)
        add(description, to: words)

        // The name and summary are the accessible details button. The surrounding row
        // forwards clicks to it, except when a separate install or launch action is hit.
        let details = ActionButton("") { [weak self] in self?.navigate("details:" + id) }
        details.identifier = NSUserInterfaceItemIdentifier("details." + id)
        details.setAccessibilityLabel(t("查看详情", "Details") + " · " + name.stringValue)
        details.tone = .ghost
        details.backgroundTint = .clear
        details.setAccessibilityHelp(description.toolTip)
        fill(words, in: details)

        let action: NSView
        if item == nil {
            action = marketButton(t("查看详情", "Details"), key: "imported." + id, tone: .standard, height: 28) { [weak self] in
                self?.navigate("details:" + id)
            }
        } else {
            action = marketAction(id)
        }
        let status = marketCardStatus(id)
        let actions = stack([action, status], spacing: 5)
        actions.alignment = .centerX
        status.widthAnchor.constraint(equalTo: action.widthAnchor).isActive = true
        let card = DiscoveryCard(Style.surface, radius: 7)
        card.details = details
        card.hoverState.configure(picture, hoverImage: pluginImage(id, hovered: true))
        for view in [picture, details, actions] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(view)
            view.centerYAnchor.constraint(equalTo: card.centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            card.heightAnchor.constraint(equalToConstant: 88),
            picture.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 7),
            details.leadingAnchor.constraint(equalTo: picture.trailingAnchor, constant: 14),
            details.trailingAnchor.constraint(equalTo: actions.leadingAnchor, constant: -14),
            actions.widthAnchor.constraint(equalTo: action.widthAnchor),
            actions.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -7)
        ])
        line(in: card)
        return card
    }

    private func marketCardStatus(_ id: String) -> NSView {
        let market = host.market
        let info = market.info(id)
        let installed = host.runtime.states[id]?.installed == true
        let status = hostLabel("", .caption)
        status.textColor = Style.muted
        status.alignment = .center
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
            status.stringValue = host.runtime.states[id]?.enabled == true ? t("已启用", "Enabled") : t("已停用", "Disabled")
        } else if let info, info.issue == nil {
            status.stringValue = downloadSize(info.bytes)
        } else {
            status.stringValue = info?.issue == nil ? t("暂无版本", "No release") : t("查看原因", "See details")
            status.toolTip = info?.issue ?? t("暂无可用版本", "No release available")
        }
        return status
    }

    func marketCaption(_ item: HostTools.App) -> String {
        switch item.id {
        case "official.prompt-library": return t("分组管理提示词，填入变量后复制成稿", "Group prompts, fill in variables and copy.")
        case "official.computer-info": return t("查看电脑配置，复制本机 IP 或配置摘要", "View Mac specs and copy your local IP.")
        case "official.network-assistant": return t("查看本机 IP，测试网站连通性", "View your IP address and test websites.")
        case "official.wechat-editor": return t("用 Markdown 写作，预览公众号排版", "Write in Markdown and preview for WeChat.")
        case "official.switch": return t("用独立快捷键启动或切换常用应用", "Launch or switch apps with shortcuts.")
        case "official.screenshot": return t("截取区域、窗口或全屏，支持标注", "Capture and annotate a region, window or screen.")
        case "official.recording": return t("录制指定区域的画面和声音", "Record a screen region with audio.")
        case "official.translator": return t("对照多个翻译渠道的译文", "Compare translations from multiple sources.")
        case "official.hot-news": return t("浏览和搜索各平台的热门话题", "Explore trending topics across platforms.")
        case "official.image-workbench": return t("批量压缩、裁剪和转换图片", "Compress, crop and convert images in batches.")
        case "official.clipboard": return t("查找并粘贴复制过的文字、图片或文件", "Find and paste copied text, images or files.")
        case "official.colorpicker": return t("拾取屏幕颜色，复制 HEX、RGB 或 HSL 色值", "Pick a color and copy HEX, RGB or HSL.")
        case "official.capture-pin": return t("截取屏幕区域，生成悬浮贴图", "Capture a region and pin it to the desktop.")
        case "official.pin": return t("将剪贴板或本地图片置顶显示", "Keep a copied or saved image on top.")
        case "official.diff": return t("并排查看两份文本，标出行内差异", "Compare texts side by side and highlight changes.")
        case "official.layout": return t("分屏排列窗口，支持跨显示器移动", "Tile windows or move them between displays.")
        case "official.reply": return t("分组管理常用短语，快速复制或填入", "Organize and paste frequently used phrases.")
        case "official.json": return t("格式化、压缩与校验 JSON，保留数字精度", "Format, compact and validate JSON.")
        case "official.sql": return t("格式化或压缩 SQL，定位语法错误", "Format, compact and check SQL syntax.")
        case "official.timestamp": return t("批量转换 Unix 时间戳与日期", "Convert between Unix timestamps and dates.")
        case "official.calendar": return t("查看农历、节气和节假日安排", "Check lunar dates, holidays and days off.")
        case "official.daily-reminder": return t("定时提醒，记录与回顾每日打卡", "Set reminders and track daily habits.")
        case "official.input-source": return t("按应用自动切换输入法", "Switch input sources automatically by app.")
        case "official.recorder": return t("录制麦克风与系统声音，支持暂停续录", "Record microphone and system audio.")
        case "official.notes-export": return t("将备忘录和附件导出为 Markdown 或 HTML", "Export notes as Markdown or HTML.")
        default: return discoverySummary(item)
        }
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
        case "official.computer-info": english = "Check system, hardware, storage and local IP details and copy a summary."
        case "official.network-assistant": english = "View network details and check website connectivity."
        case "official.hot-news": english = "Browse and search trending topics across platforms."
        case "official.timestamp": english = "Convert between Unix timestamps and dates, including batches."
        case "official.image-workbench": english = "Compress, crop, combine and batch-process images locally."
        default: english = item.summary
        }
        return t(item.summary, english)
    }
}
