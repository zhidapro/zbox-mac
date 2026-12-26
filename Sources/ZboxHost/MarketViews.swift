import AppKit
import ToolboxCore
import ToolboxUI

/// Keep transient presentation state separate from the catalog and install queue.
@MainActor
final class MarketViewState {
    enum InstalledFilter: Int { case all, updates, disabled }

    var filter = InstalledFilter.all
    var detailsOrigin = "discover"
    var originOffset: NSPoint?
    var firstSearchMatch: String?
    var updateReport: String?

    private var currentJobs = Set<String>()
    private var failures: [String: String] = [:]
    private var catalogError: String?
    private var refreshing = false
    var hasTransfers: Bool { !currentJobs.isEmpty || !failures.isEmpty }
    private let indicators = NSMapTable<NSString, NSProgressIndicator>.strongToWeakObjects()
    private let progressLabels = NSMapTable<NSString, NSTextField>.strongToWeakObjects()

    func reset(for market: LightAppMarket) {
        firstSearchMatch = nil
        currentJobs = Set(market.progress.keys)
        catalogError = market.catalogError
        failures = market.failures
        refreshing = market.refreshing
        progressLabels.removeAllObjects()
        indicators.removeAllObjects()
    }

    func progressBar(_ id: String, fraction: Double) -> NSProgressIndicator {
        let bar = NSProgressIndicator()
        bar.style = .bar
        bar.controlSize = .small
        bar.isIndeterminate = false
        bar.maxValue = 1
        bar.doubleValue = fraction
        bar.widthAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
        bar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        indicators.setObject(bar, forKey: id as NSString)
        return bar
    }

    func progress(_ id: String, fraction: Double) -> NSTextField {
        let value = hostLabel(percentage(fraction), .badge)
        value.textColor = Style.link
        value.alignment = .right
        value.widthAnchor.constraint(equalToConstant: 40).isActive = true
        value.identifier = NSUserInterfaceItemIdentifier("market.progress." + id)
        progressLabels.setObject(value, forKey: id as NSString)
        return value
    }

    // Network progress must not replace a card the user is interacting with.
    func updateProgress(for market: LightAppMarket) -> Bool {
        guard currentJobs == Set(market.progress.keys), catalogError == market.catalogError,
              refreshing == market.refreshing, failures == market.failures else { return false }
        for (id, fraction) in market.progress {
            progressLabels.object(forKey: id as NSString)?.stringValue = percentage(fraction)
            indicators.object(forKey: id as NSString)?.doubleValue = fraction
        }
        return true
    }

    private func percentage(_ fraction: Double) -> String {
        "\(Int(fraction * 100))%"
    }
}

private final class EmptyMarketArtwork: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 212, height: 86) }

    override func draw(_ dirtyRect: NSRect) {
        for (name, position) in [("capture", -1), ("clipboard", 1), ("translator", 0)] {
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: bounds.midX + CGFloat(position) * 57, yBy: bounds.midY + (position == 0 ? 6 : -5))
            transform.rotate(byDegrees: CGFloat(-position) * 14)
            transform.concat()
            let rect = NSRect(x: -33, y: -33, width: 66, height: 66)
            let background = NSBezierPath(roundedRect: rect, xRadius: 17, yRadius: 17)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.09)
            shadow.shadowOffset = NSSize(width: 0, height: -3)
            shadow.shadowBlurRadius = 9
            shadow.set()
            Style.surface.setFill()
            background.fill()
            NSGraphicsContext.restoreGraphicsState()
            Style.line.setStroke()
            background.stroke()
            Assets.toolImage(name)?.draw(in: rect.insetBy(dx: 9, dy: 9))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

extension HostWindow {
    func marketChanged() {
        let showTransfers = marketView.hasTransfers || !host.market.progress.isEmpty || !host.market.failures.isEmpty
        let changesVisible = ["welcome", "discover", "my"].contains(page) || page.hasPrefix("details:") ||
            (page == "home" && (!homeQuery.isEmpty || showTransfers)) || HostTools.byID[page] != nil
        guard changesVisible else { return }
        if isMiniaturized || !isVisible { pendingRuntimeRender = true; return }
        if marketView.updateProgress(for: host.market) {
            if page == "welcome" { updateWelcomeProgress() }
            return
        }
        // A catalog refresh should not interrupt editing a shortcut or a preference.
        if firstResponder is ShortcutField { return }
        if let editor = firstResponder as? NSTextView, editor.hasMarkedText() || (editor.isEditable && HostTools.byID[page] != nil) { return }
        render()
    }

    func marketName(_ id: String, installed: String? = nil) -> String {
        if isLocalApp(id), let manifest = host.runtime.manifests[id] { return manifest.localizedName(localLanguage) }
        guard let item = HostTools.byID[id] else { return installed ?? host.runtime.names[id] ?? id }
        if let installed, ![item.name, item.english].contains(installed) { return installed }
        return t(item.name, item.english.isEmpty ? item.name : item.english)
    }

    func matchesMarketApp(_ id: String, query: String, name: String? = nil) -> Bool {
        if query.isEmpty { return true }
        if isLocalApp(id) {
            let manifest = host.runtime.manifests[id]
            let terms = [id, manifest?.name ?? "", manifest?.localizedName(localLanguage) ?? "", manifest?.summary ?? "",
                         manifest?.localizedSummary(localLanguage) ?? "", t("本地导入", "Local import")]
            return terms.contains { $0.localizedCaseInsensitiveContains(query) }
        }
        let app = HostTools.byID[id]
        let keywords: String
        switch id {
        case "official.screenshot": keywords = "截图 capture OCR jietu"
        case "official.clipboard": keywords = "剪贴板 粘贴板"
        case "official.prompt-library": keywords = "提示词管理 提示词市场 promptlibrary tishiciku"
        case "official.computer-info": keywords = "电脑配置 计算机名 系统信息 操作系统 硬件信息 处理器 CPU 内存 RAM 显卡 GPU 显示器 分辨率 硬盘 磁盘 电池 序列号 网络 本机IP IP地址 IPv4 IPv6 网关 DNS Mac macOS system information specs memory display storage battery serial number diannaoxinxi"
        case "official.network-assistant": keywords = "本机 IP 本机IP 局域网 网关 子网掩码 公网 IP IPv4 IPv6 网站连通性 网站分流"
        case "official.hot-news": keywords = "热搜 热榜 Hot News hotnews redianxinwen"
        case "official.timestamp": keywords = "Unix 时间戳 日期时间转换"
        case "official.image-workbench": keywords = "图片"
        default: keywords = ""
        }
        let aliases = [name, app?.name, app?.english, keywords, app?.summary, app.map(discoverySummary), app.map(marketCaption)]
        return aliases.compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    func downloadSize(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    func marketIcon(_ id: String, size: CGFloat) -> NSImageView {
        let image = NSImageView()
        image.image = Assets.toolImage(HostTools.icons[id] ?? "") ?? pluginImage(id)
            ?? NSImage(systemSymbolName: "shippingbox", accessibilityDescription: nil)
        image.widthAnchor.constraint(equalToConstant: size).isActive = true
        image.heightAnchor.constraint(equalToConstant: size).isActive = true
        return image
    }

    func marketButton(_ name: String, key: String, symbol: String? = nil,
                      tone: ActionButton.Tone = .text, height: CGFloat = 30,
                      action: @escaping () -> Void) -> ActionButton {
        let button = ActionButton(name, symbol: symbol, action: action)
        button.identifier = NSUserInterfaceItemIdentifier("market." + key)
        button.tone = tone
        button.font = height == 36 ? HostTextStyle.rowTitle.font : HostTextStyle.control.font
        button.heightAnchor.constraint(equalToConstant: height).isActive = true
        button.glyphSize = height == 36 ? 17 : 16
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    func marketSegments(_ titles: [String], key: String, selected: Int, extraWidth: CGFloat,
                        select: @escaping (Int) -> Void) -> NSView {
        let buttons = titles.enumerated().map { index, title in
            let button = ActionButton(title) { select(index) }
            button.identifier = NSUserInterfaceItemIdentifier("market.\(key).\(index)")
            button.selected = index == selected
            button.setAccessibilityValue(button.selected)
            return button
        }
        let group = segmented(buttons)
        for button in buttons {
            button.widthAnchor.constraint(equalToConstant: button.intrinsicContentSize.width + extraWidth).isActive = true
        }
        return group
    }

    func changeAvailability(_ id: String, enabled: Bool) {
        guard host.runtime.states[id]?.installed == true else { return }
        host.runtime.setEnabled(id, enabled) { [weak self] changed in
            guard let self, !changed else { return }
            render()
            if let error = host.runtime.failures[id] { showError(error) }
        }
    }

    func marketAction(_ id: String, compact: Bool = false) -> NSView {
        let market = host.market
        if let progress = market.progress[id] {
            let cancel = marketButton(t("取消", "Cancel"), key: "cancel." + id) { [weak self] in
                self?.host.market.cancel(id)
            }
            return stack([marketView.progress(id, fraction: progress), cancel], vertical: false, spacing: 8)
        }
        let installed = host.runtime.states[id]?.installed == true
        let enabled = host.runtime.states[id]?.enabled == true
        let button: ActionButton
        if !installed || market.hasUpdate(id) {
            let info = market.info(id)
            let available = info != nil && info?.issue == nil
            let title = !available ? t("不可用", "Unavailable") : market.failures[id] != nil ? t("重试", "Retry") :
                installed ? t("更新", "Update") : t("安装", "Install")
            let install = !installed && available
            button = marketButton(title, key: (installed ? "update." : "install.") + id,
                                  tone: install ? .primary : .text, height: compact ? 26 : 28) { [weak self] in
                self?.marketView.updateReport = nil
                self?.host.market.install(id)
            }
            if !install { button.backgroundTint = Style.soft }
            button.isEnabled = available
            button.toolTip = info?.issue ?? market.failures[id]
        } else if !enabled {
            button = marketButton(t("启用", "Enable"), key: "enable." + id, height: 28) { [weak self] in
                self?.changeAvailability(id, enabled: true)
            }
            button.backgroundTint = Style.soft
        } else {
            let name = HostTools.entry(id) == .settings ? t("设置", "Settings") : t("打开", "Open")
            button = marketButton(name, key: "open." + id, tone: .standard, height: 28) { [weak self] in
                self?.host.launchHomeTool(id)
            }
        }
        button.isEnabled = button.isEnabled && !host.runtime.changingPackages.contains(id)
        let padding: CGFloat = button.tone == .text ? 24 : 0
        let width = max(compact ? 50 : 64, ceil(button.intrinsicContentSize.width) + padding)
        button.widthAnchor.constraint(equalToConstant: width).isActive = true
        button.setAccessibilityLabel(button.title + " " + marketName(id))
        return button
    }

    func marketEmptyState(_ title: String, message: String, destination: String = "discover") -> NSView {
        let pictures = EmptyMarketArtwork()
        let action = destination == "discover" ? t("前往发现", "Explore light apps") : t("前往我的", "Manage light apps")
        let open = ActionButton(action, symbol: destination == "discover" ? "compass" : "user", primary: true) { [weak self] in
            self?.navigate(destination)
        }
        open.identifier = NSUserInterfaceItemIdentifier("market.empty." + destination)
        let group = stack([pictures, hostLabel(title, .sectionTitle), hostLabel(message, .detail), open], spacing: 12)
        group.alignment = .centerX
        group.setCustomSpacing(22, after: pictures)
        let frame = NSView()
        frame.addSubview(group)
        group.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            group.centerXAnchor.constraint(equalTo: frame.centerXAnchor),
            group.topAnchor.constraint(equalTo: frame.topAnchor, constant: 60),
            group.bottomAnchor.constraint(equalTo: frame.bottomAnchor),
            group.widthAnchor.constraint(lessThanOrEqualTo: frame.widthAnchor)
        ])
        return frame
    }

    func addLightAppTile() -> NSView {
        marketButton(t("添加轻应用", "Add light apps"), key: "add", symbol: "plus", tone: .primary,
                     height: 36) { [weak self] in
            self?.navigate("discover")
        }
    }

    func marketFooter(discover: Bool) -> NSView {
        let hint = discover
            ? t("点击轻应用名称查看详情", "Click a light app’s name for details")
            : t("停用后保留轻应用的设置和数据", "Disabling a light app keeps its settings and data")
        let text = hostLabel(hint, .detail)
        text.textColor = Style.muted
        let info = stack([IconView("info", size: 16, color: Style.muted), text], vertical: false, spacing: 7)
        let bar = stack([info, NSView()], vertical: false, spacing: 24)
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 5, bottom: 0, right: 5)
        func link(_ title: String, symbol: String, page: String) {
            let button = marketButton(title, key: page, symbol: symbol, tone: .mutedLink) { [weak self] in self?.navigate(page) }
            bar.addArrangedSubview(button)
        }
        if discover {
            link(t("管理已安装的轻应用", "Manage installed light apps"), symbol: "user", page: "my")
        } else {
            link(t("通用设置", "General settings"), symbol: "settings", page: "general")
            link(t("关于我们", "About us"), symbol: "info", page: "about")
        }
        return bar
    }

    /// A first install has no launcher or installed row until verification completes.
    /// Show the same job and controls on Home and My while the user browses.
    func pendingInstalls() -> NSView? {
        let market = host.market
        guard !market.progress.isEmpty || !market.failures.isEmpty else { return nil }
        let ids = market.ids.filter {
            host.runtime.states[$0]?.installed != true && (market.progress[$0] != nil || market.failures[$0] != nil)
        }
        guard !ids.isEmpty else { return nil }
        let list = stack([], spacing: 10)
        for id in ids {
            let name = hostLabel(marketName(id), .control)
            let row = stack([marketIcon(id, size: 30), name], vertical: false, spacing: 12)
            if let fraction = market.progress[id] {
                row.addArrangedSubview(marketView.progressBar(id, fraction: fraction))
            } else if let error = market.failures[id] {
                let reason = hostLabel(error, .caption)
                reason.maximumNumberOfLines = 2
                reason.toolTip = error
                reason.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                row.addArrangedSubview(reason)
                row.addArrangedSubview(NSView())
            }
            row.addArrangedSubview(marketAction(id))
            if market.failures[id] != nil {
                let dismiss = marketButton(t("关闭提示", "Dismiss"), key: "dismiss." + id, symbol: "close", tone: .ghost) { [weak self] in
                    self?.host.market.clearFailure(id)
                }
                dismiss.iconOnly = true
                dismiss.toolTip = dismiss.title
                row.addArrangedSubview(dismiss)
            }
            add(row, to: list)
        }
        let card = Surface(Style.surface, border: Style.line, radius: 10)
        fill(list, in: card, inset: 14)
        return card
    }

    func homeRecommendations(_ body: NSStackView, hasTiles: Bool) {
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }
        marketView.firstSearchMatch = nil
        body.isHidden = false
        guard !homeQuery.isEmpty else {
            if let pending = pendingInstalls() { add(pending, to: body); return }
            if hasTiles { body.isHidden = true; return }
            if host.runtime.states.values.contains(where: \.installed) {
                add(marketEmptyState(t("轻应用已停用", "Light apps disabled"),
                                     message: t("可以在「我的」中重新启用轻应用。", "Enable your light apps in My."), destination: "my"), to: body)
            } else {
                add(marketEmptyState(t("添加你的第一款轻应用", "Add your first light app"),
                                     message: t("在「发现」中选择需要的工具，或直接搜索名称安装。", "Browse Discover or search by name to install a light app.")), to: body)
            }
            return
        }
        let matches = host.market.ids.filter { matchesMarketApp($0, query: homeQuery) }
        let disabled = matches.filter { host.runtime.states[$0]?.installed == true && host.runtime.states[$0]?.enabled == false && HostTools.entry($0) != .settings }
        let available = matches.filter { host.runtime.states[$0]?.installed != true }
        marketView.firstSearchMatch = disabled.first ?? available.first
        for (title, items) in [(t("已停用", "Disabled"), disabled), (t("可安装", "Available"), available)] where !items.isEmpty {
            body.addArrangedSubview(hostLabel(title + " · \(items.count)", .tableHeader))
            add(marketCards(items), to: body)
        }
        if marketView.firstSearchMatch == nil {
            if hasTiles { body.isHidden = true }
            else { add(hostLabel(t("没有找到相关轻应用，请尝试其他关键词。", "No matching tools. Try another keyword."), .detail), to: body) }
        }
    }
}
