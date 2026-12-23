import AppKit
import ToolboxUI

extension HostWindow {
    func makeWindowHeader() -> WindowHeader {
        let header = WindowHeader(Style.surface)
        line(in: header)
        header.heightAnchor.constraint(equalToConstant: page == "welcome" ? 44 : 66).isActive = true
        if page == "welcome" {
            let caption = label("ZBox", size: 12, secondary: true)
            caption.translatesAutoresizingMaskIntoConstraints = false; header.addSubview(caption)
            NSLayoutConstraint.activate([caption.centerXAnchor.constraint(equalTo: header.centerXAnchor), caption.centerYAnchor.constraint(equalTo: header.centerYAnchor)])
            return header
        }
        let name = label("ZBox")
        name.font = .systemFont(ofSize: 21, weight: .bold)
        let brand = stack([Assets.brand(size: 32), name], vertical: false, spacing: 6)
        let nav = stack([], vertical: false, spacing: 38)
        let active = page.hasPrefix("details:") ? marketView.detailsOrigin :
            (page.hasPrefix("local:") || host.runtime.manifests[page] != nil ? "my" : page)
        for (id, zh, en, icon) in [("home", "首页", "Home", "home"), ("discover", "发现", "Discover", "compass"), ("statistics", "统计", "Statistics", "chart"), ("my", "我的", "My", "user")] {
            let button = ActionButton(t(zh, en), symbol: icon) { [weak self] in self?.navigate(id) }
            button.identifier = NSUserInterfaceItemIdentifier("host." + id)
            button.tone = .navigation; button.selected = id == active; button.alignment = .center
            button.font = .systemFont(ofSize: 14.5, weight: id == active ? .semibold : .medium)
            button.setAccessibilityValue(button.selected)
            nav.addArrangedSubview(button)
        }
        let aboutButton = ActionButton("", symbol: "info") { [weak self] in self?.navigate("about") }
        aboutButton.iconOnly = true; aboutButton.glyphSize = 20
        aboutButton.widthAnchor.constraint(equalToConstant: LightAppWindowChrome.buttonSize.width).isActive = true
        aboutButton.heightAnchor.constraint(equalToConstant: LightAppWindowChrome.buttonSize.height).isActive = true
        aboutButton.identifier = NSUserInterfaceItemIdentifier("host.about")
        aboutButton.toolTip = t("关于我们", "About us"); aboutButton.setAccessibilityLabel(aboutButton.toolTip)
        let settings = LightAppWindowChrome.settingsButton(english: host.context["language"] == "en") { [weak self] in self?.navigate("general") }
        settings.identifier = NSUserInterfaceItemIdentifier("host.general-settings")
        settings.toolTip = t("通用设置", "General settings"); settings.setAccessibilityLabel(settings.toolTip)
        aboutButton.tone = .ghost; aboutButton.selected = page == "about"
        settings.tone = .ghost; settings.glyphSize = 20; settings.selected = page == "general"
        let update = ActionButton(t("下载并安装更新", "Download and install update"), symbol: "download", primary: true) { [weak self] in self?.host.updater.start() }
        update.backgroundInset = 4; update.glyphSize = 14
        update.iconOnly = true; update.identifier = NSUserInterfaceItemIdentifier("app.update")
        update.widthAnchor.constraint(equalToConstant: 32).isActive = true; update.heightAnchor.constraint(equalToConstant: 32).isActive = true
        updateButton = update; refreshUpdate()
        let actions = stack([update, aboutButton, settings], vertical: false, spacing: 8)
        for view in [brand, nav, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false; header.addSubview(view)
            view.centerYAnchor.constraint(equalTo: header.centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            brand.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 106),
            nav.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            actions.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -18)
        ])
        return header
    }

    func segmented(_ buttons: [ActionButton]) -> NSView {
        let panel = Surface(Style.canvas, radius: 8)
        for button in buttons {
            button.tone = .segment; button.alignment = .center
            button.font = .systemFont(ofSize: 13, weight: .medium)
        }
        fill(stack(buttons, vertical: false, spacing: 2), in: panel, inset: 3)
        panel.heightAnchor.constraint(equalToConstant: 35).isActive = true
        return panel
    }

    func listHeader(_ content: NSView, height: CGFloat = 36) -> NSView {
        let panel = Surface(Style.canvas, radius: 7)
        panel.heightAnchor.constraint(equalToConstant: height).isActive = true
        fill(content, in: panel)
        return panel
    }

    func homeFooter() -> NSView {
        let hint = label(t("拖动可调整顺序", "Drag to reorder"), size: 12)
        hint.textColor = Style.muted
        let reorder = stack([IconView("move", size: 15, color: Style.muted), hint], vertical: false, spacing: 8)
        homeReorderHint = reorder
        let row = stack([reorder, NSView()], vertical: false, spacing: 8)
        row.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 5)
        if let binding = host.preferences.shortcuts["host"] {
            let wake = label(t("唤醒 ZBox", "Open ZBox"), size: 12)
            wake.textColor = Style.muted
            row.addArrangedSubview(IconView("keyboard", size: 16, color: Style.muted))
            row.addArrangedSubview(wake)
            row.addArrangedSubview(ShortcutLabel(binding.displayTitle, keyCaps: true, unavailable: host.shortcutFailures["host"] != nil))
        }
        return row
    }
}
