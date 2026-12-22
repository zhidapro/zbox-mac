import AppKit
import ToolboxUI

extension HostWindow {
    func my(_ body: NSStackView, header: NSStackView) {
        let heading = label(t("我的轻应用", "My light apps"), size: 24, weight: .semibold)
        let discover = marketButton(t("发现更多", "Discover more"), key: "discover", symbol: "plus",
                                    tone: .primary, height: 36, size: 13.5) { [weak self] in
            self?.navigate("discover")
        }
        let local = marketButton(t("本地导入", "Import"), key: "import", symbol: "folder",
                                 tone: .standard, height: 36, size: 13.5) { [weak self] in
            self?.host.chooseLightAppPackage()
        }
        local.glyphTint = Style.muted
        let title = stack([heading, NSView(), local, discover], vertical: false, spacing: 12)
        title.heightAnchor.constraint(equalToConstant: 36).isActive = true
        header.spacing = 24
        add(title, to: header)

        let installed = host.preferences.order.filter { host.runtime.states[$0]?.installed == true }
        let updates = installed.filter { host.market.hasUpdate($0) }
        let disabled = installed.filter { host.runtime.states[$0]?.enabled == false }
        let titles = [t("已安装", "Installed"), t("可更新", "Updates"), t("已停用", "Disabled")]
        let groups = [installed, updates, disabled]
        let labels = zip(titles, groups).map { "\($0.0) \($0.1.count)" }
        let filters = marketSegments(labels, key: "filter", selected: marketView.filter.rawValue, extraWidth: 10) { [weak self] in
            self?.changeInstalledFilter($0)
        }
        filters.identifier = NSUserInterfaceItemIdentifier("market.filters")
        filters.setAccessibilityLabel(t("筛选轻应用", "Filter light apps"))
        let controls = stack([filters, NSView(), refreshMarketButton()], vertical: false, spacing: 21)
        if !updates.isEmpty {
            let update = marketButton(t("全部更新", "Update all"), key: "updates", symbol: "download", size: 13.5) { [weak self] in
                self?.updateInstalledApps()
            }
            update.isEnabled = !updates.contains { host.market.progress[$0] != nil }
            controls.addArrangedSubview(update)
        }
        add(controls, to: header)
        let pending = pendingInstalls()
        if let pending { add(pending, to: body) }
        if let error = host.market.catalogError { add(notice(error), to: body) }
        if let report = marketView.updateReport { add(notice(report), to: body) }

        let ids = groups[marketView.filter.rawValue]
        // Keep transfers and notices scrollable, with the column titles directly above the rows.
        let pinColumns = !ids.isEmpty && body.arrangedSubviews.isEmpty
        if pinColumns {
            header.setCustomSpacing(15, after: controls)
            add(installedListHeader(), to: header)
        } else {
            header.edgeInsets.bottom = 15
        }
        if !ids.isEmpty {
            let list = stack([], spacing: 0)
            if !pinColumns { add(installedListHeader(), to: list) }
            let names = host.runtime.names
            for id in ids {
                add(installedAppRow(id, name: marketName(id, installed: names[id])), to: list)
            }
            add(list, to: body)
        } else if installed.isEmpty {
            guard pending == nil else { return }
            add(marketEmptyState(t("还没有安装轻应用", "No light apps installed"),
                                 message: t("安装后可以在这里管理版本、启停和设置。", "Install light apps to manage them here.")), to: body)
        } else {
            let message = marketView.filter == .updates ? t("暂无可用更新。", "No updates available.") : t("没有已停用的轻应用。", "No disabled light apps.")
            add(label(message, secondary: true), to: body)
        }
    }

    func refreshMarketButton() -> ActionButton {
        let title = host.market.refreshing ? t("检查中…", "Checking…") : t("检查更新", "Check for updates")
        let check = marketButton(title, key: "check", symbol: "refresh", size: 13.5) { [weak self] in
            self?.marketView.updateReport = nil
            self?.host.market.refresh(force: true)
        }
        check.isEnabled = !host.market.refreshing
        return check
    }

    private func changeInstalledFilter(_ index: Int) {
        guard let filter = MarketViewState.InstalledFilter(rawValue: index) else { return }
        marketView.filter = filter
        marketView.updateReport = nil
        scroll?.contentView.scroll(to: .zero)
        render()
    }

    private func updateInstalledApps() {
        let ids = host.market.updateIDs.filter { host.market.progress[$0] == nil }
        guard !ids.isEmpty else { return }
        marketView.updateReport = nil
        host.market.installAll(ids) { [weak self] results in
            guard let self else { return }
            let success = ids.filter { if case .success? = results[$0] { return true }; return false }
            let missing = ids.filter { !success.contains($0) }.map { self.marketName($0) }.joined(separator: t("、", ", "))
            let completed = success.map { self.marketName($0) }.joined(separator: t("、", ", "))
            var report = completed.isEmpty ? "" : t("已更新\(completed)。", "Updated \(completed).")
            if !missing.isEmpty { report += t("未完成更新的轻应用有\(missing)。", " Review unfinished updates for \(missing).") }
            marketView.updateReport = report
            if page == "my" { render() }
        }
    }

    private func installedColumns(app: NSView, current: NSView, update: NSView, state: NSView, actions: NSView) -> NSStackView {
        let name = stack([app], vertical: false, spacing: 0)
        name.distribution = .fill
        name.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        let row = stack([name, current, update, state, actions], vertical: false, spacing: 0)
        // Scale the four leading columns together so the headers follow their rows on resize.
        for (column, width) in zip(row.arrangedSubviews, [CGFloat(246), 151, 225, 169]) {
            column.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: width / 976).isActive = true
        }
        return row
    }

    private func installedListHeader() -> NSView {
        func title(_ text: String) -> NSTextField {
            let field = label(text, size: 12.5, weight: .medium, secondary: true)
            field.textColor = Style.muted
            return field
        }
        let actions = stack([NSView(), title(t("操作", "Actions"))], vertical: false, spacing: 0)
        actions.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 53)
        let headings = installedColumns(app: title(t("轻应用", "Light app")), current: title(t("当前版本", "Current version")),
                                         update: title(t("版本更新", "Updates")), state: title(t("启用状态", "Status")), actions: actions)
        return listHeader(headings)
    }

    private func installedUpdate(_ id: String) -> NSView {
        let info = host.market.info(id)
        guard host.market.hasUpdate(id) || host.market.progress[id] != nil else {
            let current = info != nil && info?.issue == nil
            let status = label(current ? t("已是最新", "Up to date") : "—", size: 13, secondary: true)
            status.textColor = Style.muted
            status.toolTip = info?.issue
            return status
        }
        let version = label(info?.manifest.version ?? "—", size: 13.5, secondary: true)
        version.lineBreakMode = .byTruncatingTail
        version.maximumNumberOfLines = 1
        version.toolTip = version.stringValue
        version.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return stack([version, marketAction(id, compact: true), NSView()], vertical: false, spacing: 13)
    }

    private func installedAppRow(_ id: String, name: String) -> NSView {
        let enabled = host.runtime.states[id]?.enabled == true
        let busy = host.market.progress[id] != nil || host.runtime.changingPackages.contains(id)
        let settings = { [weak self] in self?.navigate(id) }
        let app = CardButton { settings() }
        app.lightApp = true
        app.setAccessibilityLabel(name)
        app.identifier = NSUserInterfaceItemIdentifier("market.app." + id)
        let image = marketIcon(id, size: 32)
        app.hoverState.configure(image, hoverImage: pluginImage(id, hovered: true))
        let title = label(name, size: 14, weight: .medium)
        title.maximumNumberOfLines = 1
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        app.toolTip = name
        fill(stack([image, title], vertical: false, spacing: 11), in: app)

        let version = host.runtime.manifests[id]?.version ?? host.runtime.states[id]?.version ?? t("旧版", "Legacy")
        let current = label(version, size: 13.5, secondary: true)
        current.maximumNumberOfLines = 1
        current.lineBreakMode = .byTruncatingTail
        current.toolTip = version

        let available = enabled ? t("已启用", "Enabled") : t("已停用", "Disabled")
        let state = label(available, size: 13, secondary: true)
        state.setContentCompressionResistancePriority(.required, for: .horizontal)
        let toggle = Toggle(enabled) { [weak self] in self?.changeAvailability(id, enabled: $0) }
        toggle.isEnabled = !busy
        toggle.identifier = NSUserInterfaceItemIdentifier("market.enable." + id)
        toggle.setAccessibilityLabel(t("启用", "Enable ") + name)
        let availability = stack([toggle, state, NSView()], vertical: false, spacing: 10)
        let configure = marketButton(t("设置", "Settings"), key: "settings." + id, size: 13.5) { settings() }
        let actions = stack([NSView(), configure, moreMenu(id, name: name, busy: busy)], vertical: false, spacing: 18)
        actions.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 14)
        let row = installedColumns(app: app, current: current, update: installedUpdate(id), state: availability, actions: actions)
        row.heightAnchor.constraint(equalToConstant: 50.5).isActive = true
        let content = stack([], spacing: 0)
        add(row, to: content)
        if let failure = host.market.failures[id] ?? host.runtime.failures[id] {
            add(label(failure, size: 12, secondary: true), to: content)
            content.edgeInsets.bottom = 8
        }
        let container = NSView()
        fill(content, in: container)
        line(in: container)
        return container
    }

    private func moreMenu(_ id: String, name: String, busy: Bool) -> NSPopUpButton {
        let menu = NSPopUpButton(frame: .zero, pullsDown: true)
        menu.isBordered = false
        menu.identifier = NSUserInterfaceItemIdentifier("market.more." + id)
        menu.toolTip = t("更多操作", "More actions") + " · " + name
        menu.setAccessibilityLabel(menu.toolTip)
        menu.addItem(withTitle: "")
        menu.item(at: 0)?.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        (menu.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        menu.imagePosition = .imageOnly
        menu.widthAnchor.constraint(equalToConstant: 30).isActive = true
        menu.heightAnchor.constraint(equalToConstant: 28).isActive = true
        menu.menu?.autoenablesItems = false
        let details = NSMenuItem(title: t("查看详情", "Details"), action: #selector(openMarketDetails(_:)), keyEquivalent: "")
        let uninstall = NSMenuItem(title: t("卸载轻应用", "Uninstall light app"), action: #selector(uninstallMarketApp(_:)), keyEquivalent: "")
        uninstall.isEnabled = !busy
        for item in [details, uninstall] {
            item.target = self
            item.representedObject = id
            menu.menu?.addItem(item)
        }
        return menu
    }

    @objc private func openMarketDetails(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { navigate("details:" + id) }
    }

    @objc private func uninstallMarketApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        confirmUninstall(id)
    }

    func confirmUninstall(_ id: String) {
        guard host.runtime.states[id]?.installed == true, host.market.progress[id] == nil else { return }
        let name = marketName(id, installed: host.runtime.names[id])
        let message = t("卸载会移除轻应用文件，并停止相关后台任务和快捷键。", "The app files will be removed. Its background tasks and shortcuts will stop.")
        let help = label(t("设置和个人数据会保留，重新安装后可继续使用。", "Settings and personal data will be kept for reinstallation."), size: 12, secondary: true)
        help.preferredMaxLayoutWidth = 352
        guard presentReminder(title: t("卸载「\(name)」？", "Uninstall \(name)?"), message: message,
                              primary: t("取消", "Cancel"), secondary: t("卸载", "Uninstall"), accessory: help) else { return }
        marketView.updateReport = nil
        host.runtime.uninstall(id) { [weak self] removed in
            guard let self else { return }
            if !removed, let error = host.runtime.failures[id] { showError(error) }
            if removed { host.market.clearFailure(id) }
        }
    }
}
