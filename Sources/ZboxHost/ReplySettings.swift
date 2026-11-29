import AppKit
import ToolboxCore
import ToolboxUI

extension HostWindow {
    func replySettings() {
        let title = t("快捷语列表", "Phrases")
        do {
            if replyLibrary == nil {
                replyLibrary = try ReplyLibrary(root: host.runtime.businessRoot("official.reply"), translate: { [weak self] in self?.t($0, $1) ?? $0 })
                replyLibrary?.changed = { [weak self] in
                    self?.refreshReplies()
                    self?.host.runtime.runs["official.reply"]?.send(Message("settings"))
                }
                replyLibrary?.copied = { [weak self] _ in
                    guard let self else { return }
                    replyFeedback?.stringValue = t("已复制到剪贴板。", "Copied to clipboard.")
                }
            } else { try replyLibrary?.reload() }
        } catch {
            let error = notice(t("快捷语读取失败，请重新打开设置页重试。", "Could not load phrases. Reopen settings to retry."))
            add(error, to: settingsBody!); categories[title] = error; return
        }
        guard let library = replyLibrary,
              matches(title + t(" 短语 分组 搜索 新建 编辑 删除", " phrases groups search new edit delete")) || library.phrases.contains(where: { matches($0.title + " " + $0.text) }) else { return }

        let heading = label(title, size: 18, weight: .semibold)
        let create = ActionButton(t("新建短语", "New phrase"), symbol: "plus", primary: true) { [weak library] in library?.edit(nil) }
        let section = stack([stack([heading, NSView(), create], vertical: false, spacing: 10)], spacing: 12)
        section.arrangedSubviews[0].widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true

        let search = SearchField()
        search.placeholderString = t("搜索标题或正文", "Search titles or text")
        search.setAccessibilityLabel(search.placeholderString)
        search.stringValue = library.query
        search.target = self
        search.action = #selector(searchReplies(_:))
        search.sendsSearchStringImmediately = true
        search.heightAnchor.constraint(equalToConstant: 34).isActive = true
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let filter = ReplyGroupPicker()
        filter.target = self
        filter.action = #selector(filterReplies(_:))
        filter.widthAnchor.constraint(equalToConstant: 130).isActive = true
        replyFilter = filter
        let groups = ActionButton(t("管理分组", "Manage groups")) { [weak library] in library?.editGroups() }
        add(stack([search, filter, groups], vertical: false, spacing: 8), to: section)

        let results = stack([], spacing: 8)
        replyResults = results
        add(results, to: section)
        let count = label("", size: 11, secondary: true)
        let feedback = label("", size: 11, secondary: true)
        replyCount = count
        replyFeedback = feedback
        add(stack([count, NSView(), feedback], vertical: false, spacing: 8), to: section)
        add(section, to: pluginGroup(t("应用数据", "App data")))
        refreshReplies()
    }

    @objc func searchReplies(_ field: NSSearchField) {
        replyLibrary?.query = field.stringValue
        displayReplyResults()
    }

    @objc func filterReplies(_ field: NSPopUpButton) {
        replyLibrary?.selectedGroup = replyLibrary?.groupID(in: field) ?? ""
        displayReplyResults()
    }

    func refreshReplies(reload: Bool = false) {
        guard page == "official.reply", let library = replyLibrary, let filter = replyFilter else { return }
        do { if reload { try library.reload() } }
        catch { showError(t("快捷语读取失败，请重试。", "Could not load phrases. Please retry.")); return }
        library.selectedGroup = library.updateGroupPicker(filter, selected: library.selectedGroup, includeAll: true)
        filter.setAccessibilityLabel(t("筛选分组", "Filter by group"))
        displayReplyResults()
    }

    private func displayReplyResults() {
        guard let library = replyLibrary, let results = replyResults else { return }
        for view in results.arrangedSubviews {
            results.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let matches = library.matches(query: library.query, group: library.selectedGroup)
        library.render(results, results: matches)
        replyCount?.stringValue = t("\(matches.count) 条短语", "\(matches.count) phrases")
        replyFeedback?.stringValue = ""
    }
}
