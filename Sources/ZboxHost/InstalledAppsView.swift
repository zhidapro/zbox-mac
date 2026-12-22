import AppKit
import ToolboxUI

extension HostWindow {
    func my(_ body: NSStackView) {
        let heading = heading(t("我的", "My"), t("管理已安装的轻应用、更新和使用偏好。", "Manage your light apps, updates and preferences."))
        let discover = marketButton(t("发现更多", "Discover more"), key: "discover", symbol: "plus", tone: .primary) { [weak self] in
            self?.navigate("discover")
        }
        let local = marketButton(t("本地导入", "Import"), key: "import", symbol: "folder", tone: .standard) { [weak self] in
            self?.host.chooseLightAppPackage()
        }
        add(stack([heading, NSView(), local, discover], vertical: false, spacing: 10), to: body)
        let preferences = menuCard(t("通用设置", "General settings"), subtitle: t("启动、后台运行、外观与语言", "Startup, background, appearance and language"), icon: "settings") { [weak self] in
            self?.navigate("general")
        }
        let about = menuCard(t("关于我们", "About us"), subtitle: t("了解 ZBox", "Meet ZBox"), icon: "info") { [weak self] in
            self?.navigate("about")
        }
        add(grid([preferences, about], columns: 2), to: body)
        about.heightAnchor.constraint(equalTo: preferences.heightAnchor).isActive = true

        let pending = pendingInstalls()
        if let pending { add(pending, to: body) }
        let installed = host.preferences.order.filter { host.runtime.states[$0]?.installed == true }
        let updates = installed.filter { host.market.hasUpdate($0) }
        let disabled = installed.filter { host.runtime.states[$0]?.enabled == false }
        let titles = [t("已安装", "Installed"), t("可更新", "Updates"), t("已停用", "Disabled")]
        let groups = [installed, updates, disabled]
        let filters = NSSegmentedControl(labels: zip(titles, groups).map { "\($0.0) \($0.1.count)" },
                                         trackingMode: .selectOne, target: self, action: #selector(changeInstalledFilter(_:)))
        filters.controlSize = .large
        filters.font = .systemFont(ofSize: 13, weight: .medium)
        for index in groups.indices { filters.setWidth(host.context["language"] == "en" ? 94 : 84, forSegment: index) }
        filters.selectedSegment = marketView.filter.rawValue
        filters.identifier = NSUserInterfaceItemIdentifier("market.filters")
        filters.setAccessibilityLabel(t("筛选轻应用", "Filter light apps"))
        let controls = stack([filters, NSView(), refreshMarketButton()], vertical: false, spacing: 12)
        if !updates.isEmpty {
            let update = marketButton(t("全部更新", "Update all"), key: "updates", symbol: "download") { [weak self] in
                self?.updateInstalledApps()
            }
            update.isEnabled = !updates.contains { host.market.progress[$0] != nil }
            controls.addArrangedSubview(update)
        }
        add(controls, to: body)
        body.setCustomSpacing(12, after: controls)
        if let error = host.market.catalogError { add(notice(error), to: body) }
        if let report = marketView.updateReport { add(notice(report), to: body) }

        let ids = groups[marketView.filter.rawValue]
        if !ids.isEmpty {
            let list = stack([], spacing: 0)
            let names = host.runtime.names
            for (index, id) in ids.enumerated() {
                if index > 0 {
                    let line = Surface(Style.line)
                    line.heightAnchor.constraint(equalToConstant: 1).isActive = true
                    add(line, to: list)
                }
                add(installedAppRow(id, name: marketName(id, installed: names[id])), to: list)
            }
            let container = Surface(Style.surface, border: Style.line, radius: 10)
            fill(list, in: container, inset: 2)
            add(container, to: body)
        } else if installed.isEmpty {
            guard pending == nil else { return }
            add(marketEmptyState(t("还没有安装轻应用", "No light apps installed"),
                                 message: t("安装后可以在这里管理版本、启停和设置。", "Install light apps to manage them here.")), to: body)
        } else {
            let message = marketView.filter == .updates ? t("暂无可用更新。", "No updates available.") : t("没有已停用的轻应用。", "No disabled light apps.")
            add(label(message, secondary: true), to: body)
        }
    }

    private func menuCard(_ title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> NSView {
        let button = CardButton(action: action)
        let text = stack([label(title, size: 14, weight: .semibold), label(subtitle, size: 12, secondary: true)], spacing: 3)
        let content = stack([toolIcon(icon, neutral: true), text, NSView(), IconView("chevron", size: 15, color: Style.muted)],
                            vertical: false, spacing: 13)
        fill(content, in: button, inset: 17)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 78).isActive = true
        button.setAccessibilityLabel(title)
        return button
    }

    func refreshMarketButton() -> ActionButton {
        let title = host.market.refreshing ? t("检查中…", "Checking…") : t("检查更新", "Check for updates")
        let check = marketButton(title, key: "check", symbol: "refresh") { [weak self] in
            self?.marketView.updateReport = nil
            self?.host.market.refresh(force: true)
        }
        check.isEnabled = !host.market.refreshing
        return check
    }

    @objc private func changeInstalledFilter(_ sender: NSSegmentedControl) {
        guard let filter = MarketViewState.InstalledFilter(rawValue: sender.selectedSegment) else { return }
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

    private func installedAppRow(_ id: String, name: String) -> NSView {
        let enabled = host.runtime.states[id]?.enabled == true
        let busy = host.market.progress[id] != nil || host.runtime.changingPackages.contains(id)
        let settings = { [weak self] in self?.navigate(id) }
        let app = CardButton { settings() }
        app.lightApp = true
        app.setAccessibilityLabel(name)
        app.identifier = NSUserInterfaceItemIdentifier("market.app." + id)
        let image = marketIcon(id, size: 37)
        app.hoverState.configure(image, hoverImage: Assets.toolImage(HostTools.icons[id] ?? "", hovered: true))
        let title = label(name, size: 14, weight: .semibold)
        title.maximumNumberOfLines = 1
        title.lineBreakMode = .byTruncatingTail
        var versions = host.runtime.manifests[id]?.version ?? host.runtime.states[id]?.version ?? t("旧版", "Legacy")
        if host.market.hasUpdate(id), let target = host.market.info(id)?.manifest.version { versions += " → " + target }
        let text = stack([title, label(versions, size: 12, secondary: true)], spacing: 2)
        let metadata = stack([image, text, NSView()], vertical: false, spacing: 12)
        fill(metadata, in: app, inset: 9)
        app.heightAnchor.constraint(greaterThanOrEqualToConstant: 58).isActive = true
        let row = stack([app], vertical: false, spacing: 14)
        if host.market.hasUpdate(id) || host.market.progress[id] != nil { row.addArrangedSubview(marketAction(id)) }

        let available = enabled ? t("已启用", "Enabled") : t("已停用", "Disabled")
        let state = label(available, size: 12, secondary: true)
        state.setContentCompressionResistancePriority(.required, for: .horizontal)
        let toggle = Toggle(enabled) { [weak self] in self?.changeAvailability(id, enabled: $0) }
        toggle.isEnabled = !busy
        toggle.identifier = NSUserInterfaceItemIdentifier("market.enable." + id)
        toggle.setAccessibilityLabel(t("启用", "Enable ") + name)
        row.addArrangedSubview(stack([state, toggle], vertical: false, spacing: 8))
        row.addArrangedSubview(marketButton(t("设置", "Settings"), key: "settings." + id) { settings() })
        row.addArrangedSubview(moreMenu(id, name: name, busy: busy))

        let content = stack([], spacing: 2)
        add(row, to: content)
        if let failure = host.market.failures[id] ?? host.runtime.failures[id] {
            add(label(failure, size: 12, secondary: true), to: content)
        }
        let container = NSView()
        fill(content, in: container, inset: 5)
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
