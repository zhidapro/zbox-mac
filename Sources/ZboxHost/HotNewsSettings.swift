import AppKit
import HotNewsCore
import ToolboxCore
import ToolboxUI

extension HostWindow {
    func hotNewsSettings(to base: NSStackView) {
        let id = "official.hot-news", english = host.context["language"] == "en"
        let settings = readToolSettings(id)
        let order = FeedID.ordered(in: settings), enabled = FeedID.enabled(in: settings)
        let title = t("热点渠道", "News sources")
        let hint = t("拖动左侧手柄调整顺序，松开后自动保存。总览和完整榜单同步更新。",
                     "Drag a handle to reorder sources. Changes save automatically and apply to both views.")
        let note = t("打开窗口、刷新或新增渠道时获取榜单。GitHub 显示今日热门仓库和当日新增星标数。知乎和快手优先使用官方榜单，加载失败时尝试 soso.re。微博热搜不可用时依次尝试 soso.re、solarhell.github.io 和 60s.viki.moe。小红书日榜来自 xtikapi.com。X 热议帖从 SoPilot 收录的近 24 小时中英文帖子中，按回复数从高到低排列。",
                     "Feeds load when you open or refresh the window or enable a source. GitHub shows trending repositories and stars gained today. Zhihu and Kuaishou use their official charts first, then soso.re. If Weibo is unavailable, the app tries soso.re, solarhell.github.io and 60s.viki.moe in order. Xiaohongshu daily trends come from xtikapi.com. X Hot Posts ranks Chinese and English posts from the past 24 hours by reply count, using posts tracked by SoPilot.")
        let open = ActionButton(t("打开热点新闻", "Open Trending News")) { [weak self] in self?.host.launchHomeTool(id) }
        open.identifier = NSUserInterfaceItemIdentifier("hot-news.open")
        open.isEnabled = host.runtime.states[id]?.enabled == true && host.runtime.states[id]?.installed == true
        let matchingFeeds = order.filter { feed in
            matches(feed.name(english: english) + " " + feed.domain)
        }
        let sources = matchingFeeds.isEmpty && matches([title, hint, note, open.title].joined(separator: " ")) ? order : matchingFeeds
        if !sources.isEmpty {
            let count = "\(enabled.count) / \(order.count)"
            let status = label(t("已开启 " + count, count + " enabled"), size: 12, secondary: true)
            let reset = ActionButton(t("恢复默认排序", "Reset order")) { [weak self] in
                self?.saveToolSetting(id, key: FeedID.orderKey, value: FeedID.encodeOrder(FeedID.allCases))
            }
            reset.identifier = NSUserInterfaceItemIdentifier("hot-news.reset-order")
            reset.tone = .text
            reset.font = .systemFont(ofSize: 12)
            reset.isEnabled = sources.count == order.count && order != FeedID.allCases
            let header = stack([label(title, size: 14, weight: .semibold), status, NSView(), reset, open], vertical: false, spacing: 9)
            add(header, to: base)
            add(label(hint, size: 12, secondary: true), to: base)
            let panel = HotNewsOrderPanel(Style.surface, border: Style.line, radius: 9)
            panel.onMove = { [weak self] from, to in
                guard let self else { return }
                // In filtered results, leave every hidden feed in its original slot.
                var visible = sources, updated = order
                let moved = visible.remove(at: from)
                visible.insert(moved, at: to)
                let slots = order.indices.filter { sources.contains(order[$0]) }
                for (slot, feed) in zip(slots, visible) { updated[slot] = feed }
                saveToolSetting(id, key: FeedID.orderKey, value: FeedID.encodeOrder(updated))
                // Saving rebuilds the settings page. Keep the handle ready for the next arrow key.
                if let group = categories[t("基础设置", "Basic settings")] as? NSStackView,
                   let replacement = group.arrangedSubviews.compactMap({ $0 as? HotNewsOrderPanel }).first {
                    replacement.focus(moved)
                }
            }
            panel.cells = sources.enumerated().map { index, feed -> NSView in
                let control = Toggle(enabled.contains(feed)) { [weak self] value in
                    self?.saveToolSetting(id, key: feed.settingKey, value: String(value))
                }
                control.identifier = NSUserInterfaceItemIdentifier("hot-news." + feed.settingKey)
                let handle = HotNewsHandle(panel: panel, index: index)
                let name = feed.name(english: english)
                handle.identifier = NSUserInterfaceItemIdentifier("hot-news.handle." + feed.rawValue)
                handle.toolTip = t("拖动排序，也可用方向键移动", "Drag or use the arrow keys to reorder")
                handle.setAccessibilityLabel(t("调整\(name)的位置，当前第 \(index + 1) 位", "Move \(name), position \(index + 1)"))
                handle.setAccessibilityHelp(handle.toolTip)
                panel.handles[feed] = handle
                let cell = hotNewsChannel(feed, english: english, handle: handle, control: control)
                if index.isMultiple(of: 2) { line(in: cell, horizontal: false) }
                if index / 2 < (sources.count - 1) / 2 { line(in: cell) }
                return cell
            }
            fill(grid(panel.cells, columns: 2, gap: 0), in: panel, inset: 1)
            add(panel, to: base)
            add(label(note, size: 12, secondary: true), to: base)
        }

        let group = t("应用数据", "App data"), cache = t("榜单缓存", "Feed cache")
        let hasData = NewsCache.hasData(in: host.runtime.businessRoot(id))
        let status = hasData ? "" : t("暂无缓存。", "No cached feeds. ")
        let detail = status + t("X 热议帖仅在窗口中显示，不写入磁盘。其他渠道在本机保留最近一次成功加载的榜单，方便离线查看。",
                                "X posts appear only in the window and are never saved to disk. Other sources keep their last successful results on this Mac for offline reading.")
        let clearTitle = t("清除榜单缓存", "Clear cache")
        if matches([group, cache, detail, clearTitle].joined(separator: " ")) {
            let clear = ActionButton(clearTitle) { [weak self] in self?.clearHotNewsCache() }
            clear.identifier = NSUserInterfaceItemIdentifier("hot-news.clear-cache")
            clear.isEnabled = hasData
            add(rowGroup([(cache, detail, clear)]), to: pluginGroup(group))
        }
    }

    private func hotNewsChannel(_ feed: FeedID, english: Bool, handle: HotNewsHandle, control: Toggle) -> NSView {
        let name = feed.name(english: english)
        control.setAccessibilityLabel(name)
        let icon = NSImageView()
        if let url = Bundle.main.url(forResource: feed.rawValue, withExtension: "png", subdirectory: "HotNewsIcons") {
            icon.image = NSImage(contentsOf: url)
            if feed == .github {
                icon.image?.isTemplate = true
                icon.contentTintColor = Style.ink
            }
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 26).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 26).isActive = true
        let text = stack([], spacing: 2)
        for field in [label(name, size: 14, weight: .semibold), label(feed.domain, size: 12, secondary: true)] {
            field.maximumNumberOfLines = 1
            field.lineBreakMode = .byTruncatingTail
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            field.toolTip = field.stringValue
            add(field, to: text)
        }
        let container = NSView()
        let row = stack([handle, icon, text, NSView(), control], vertical: false, spacing: 8)
        row.heightAnchor.constraint(equalToConstant: 40).isActive = true
        fill(row, in: container, inset: 8)
        return container
    }

    private func clearHotNewsCache() {
        guard presentReminder(title: t("清除榜单缓存？", "Clear cached feeds?"),
                              message: t("清除后，下次联网刷新前无法离线查看榜单。渠道设置和快捷键会保留。", "Feeds will be unavailable offline until the next successful refresh. Your source preferences and shortcut will be kept."),
                              primary: t("取消", "Cancel"), secondary: t("清除", "Clear")) else { return }
        let id = "official.hot-news"
        do {
            try NewsCache.clear(in: host.runtime.businessRoot(id))
            try host.runtime.patchSettings(id, changes: ["cacheRevision": UUID().uuidString])
        } catch {
            _ = presentReminder(title: t("缓存清除失败", "Could not clear cache"),
                                message: t("请检查文件权限后重试。", "Check file permissions and try again."), primary: t("返回", "Back"))
        }
        render()
    }
}
