import AppKit
import PromptLibraryCore
import SwiftUI
import ToolboxUI

@MainActor
final class LibraryModel: ObservableObject {
    enum Editor {
        case prompt(Prompt, isNew: Bool, collecting: Bool)
        case group(PromptGroup?)
    }

    let store: PromptStore?
    var countChanged: () -> Void = {}
    var startStarred = false
    @Published var english = false
    @Published var skin = Style.skin
    @Published var market = false
    @Published var editor: Editor?
    var dirty = false
    @Published var searching = false
    @Published private(set) var readFailed = false
    @Published private(set) var library = PromptLibrary()
    @Published private(set) var visible: [Prompt] = []
    @Published private(set) var scope: LibraryScope = .all
    @Published private(set) var tags = Set<String>()
    @Published private(set) var sort: PromptSort = .edited
    @Published var query = "" {
        didSet { if query != oldValue { refresh() } }
    }
    @Published var selection: UUID? {
        didSet { if selection != oldValue { missing = nil } }
    }
    @Published var missing: String?
    @Published var values: [UUID: [String: String]] = [:]
    @Published var notice: String?
    private var dismissal: Task<Void, Never>?
    private(set) var counts: [LibraryScope: Int] = [:]
    private(set) var allTags: [String] = []
    var current: Prompt? { visible.first { $0.id == selection } }
    var filtering: Bool { !tags.isEmpty || !query.isEmpty }

    init(root: URL?) {
        store = root.map(PromptStore.init)
    }

    func t(_ zh: String, _ en: String) -> String { english ? en : zh }

    func load() {
        do {
            guard let store else { throw PromptLibraryError.invalidDestination }
            let loaded = try store.load()
            readFailed = false
            update(loaded)
            show(startStarred ? .starred : .all)
        } catch { readFailed = true }
    }

    private func update(_ new: PromptLibrary) {
        library = new
        var frequencies: [String: Int] = [:]
        counts = [.all: new.prompts.count]
        for p in new.prompts {
            if p.starred { counts[.starred, default: 0] += 1 }
            if p.lastCopied != nil { counts[.recent, default: 0] += 1 }
            counts[.group(p.groupID), default: 0] += 1
            for tag in p.tags { frequencies[tag, default: 0] += 1 }
        }
        allTags = frequencies.keys.sorted {
            frequencies[$0] == frequencies[$1] ? $0.localizedStandardCompare($1) == .orderedAscending
                : frequencies[$0, default: 0] > frequencies[$1, default: 0]
        }
        tags.formIntersection(allTags)
    }

    func groupName(_ id: UUID?) -> String {
        library.groups.first { $0.id == id }?.name ?? t("未分组", "Ungrouped")
    }

    func title(_ view: LibraryScope) -> String {
        switch view {
        case .all: return t("全部提示词", "All prompts")
        case .starred: return t("我的星标", "Starred")
        case .recent: return t("最近使用", "Recent")
        case .group(let id): return groupName(id)
        }
    }

    func show(_ view: LibraryScope) {
        searching = false
        market = false
        scope = view
        sort = view == .recent ? .recent : .edited
        clearFilters()
    }

    func clearFilters() {
        tags.removeAll()
        if query.isEmpty { refresh() } else { query = "" }
    }

    func toggle(_ tag: String) {
        if market { show(.all) }
        if !tags.insert(tag).inserted { tags.remove(tag) }
        refresh()
    }

    func order(_ order: PromptSort) {
        sort = order
        refresh()
    }

    private func refresh(keeping id: UUID? = nil) {
        visible = library.filtered(view: scope, tags: tags, query: query, sort: sort)
        selection = visible.contains { $0.id == id } ? id : visible.first?.id
    }

    func move(_ step: Int) {
        guard let index = visible.firstIndex(where: { $0.id == selection }) else { return }
        selection = visible[min(max(0, index + step), visible.count - 1)].id
    }

    // Commit only after the atomic write succeeds. A failed save leaves the form and the library intact.
    private func commit(_ edit: (inout PromptLibrary) throws -> Void) throws {
        guard let store, !readFailed else { throw PromptLibraryError.invalidDestination }
        var next = library
        try edit(&next)
        try store.save(next)
        let countDidChange = next.prompts.count != library.prompts.count
        update(next)
        refresh(keeping: selection)
        if countDidChange { countChanged() }
    }

    private var saveError: String {
        t("保存失败，请检查数据目录权限和磁盘空间。", "Could not save. Check folder permissions and available disk space.")
    }

    func create(source: String = "") {
        guard !readFailed else { return }
        var prompt = Prompt(source: source)
        if !market {
            if case .group(let id) = scope { prompt.groupID = id }
            prompt.starred = scope == .starred
        }
        editor = .prompt(prompt, isNew: true, collecting: !source.isEmpty)
    }

    func edit(_ prompt: Prompt, duplicate: Bool = false) {
        var draft = prompt
        if duplicate {
            draft.id = UUID()
            draft.title += t(" 副本", " copy")
            draft.copyCount = 0
            draft.lastCopied = nil
            draft.starred = false
        }
        editor = .prompt(draft, isNew: duplicate, collecting: false)
    }

    func dismiss() {
        dirty = false
        editor = nil
    }

    func save(_ prompt: Prompt, group: PromptGroup?) -> String? {
        var entry = prompt
        entry.edited = Date()
        let changedTemplate = library.prompts.first { $0.id == entry.id }?.text != entry.text
        do {
            try commit { library in
                if let group { try library.saveGroup(group); entry.groupID = group.id }
                try library.upsert(entry)
            }
        } catch { return saveError }
        if changedTemplate { values.removeValue(forKey: entry.id) }
        if market || !visible.contains(where: { $0.id == entry.id }) { show(.all) }
        selection = entry.id
        missing = nil
        dismiss()
        notify(t("已保存到「\(groupName(entry.groupID))」", "Saved to \(groupName(entry.groupID))"))
        return nil
    }

    func saveGroup(_ group: PromptGroup) -> String? {
        let creating = !library.groups.contains { $0.id == group.id }
        do { try commit { try $0.saveGroup(group) } }
        catch PromptLibraryError.duplicateGroup { return t("分组名称已存在。", "This group name is already in use.") }
        catch { return saveError }
        dismiss()
        if creating { show(.group(group.id)) }
        return nil
    }

    func removeGroup(_ group: PromptGroup) {
        guard presentReminder(title: t("删除分组？", "Delete group?"),
                              message: t("删除「\(group.name)」后，组内的提示词将移到「未分组」。",
                                         "Prompts in “\(group.name)” will move to Ungrouped."),
                              primary: t("取消", "Cancel"), secondary: t("删除分组", "Delete group")) else { return }
        do {
            try commit { $0.removeGroup(group.id) }
            if scope == .group(group.id) { show(.group(nil)) }
        } catch { notify(saveError) }
    }

    func delete(_ prompt: Prompt) {
        guard presentReminder(title: t("删除提示词？", "Delete prompt?"),
                              message: t("将永久删除「\(prompt.title)」。此操作无法撤销。", "“\(prompt.title)” will be permanently deleted."),
                              primary: t("取消", "Cancel"), secondary: t("删除", "Delete")) else { return }
        do {
            try commit { $0.delete(prompt.id) }
            values.removeValue(forKey: prompt.id)
            notify(t("已删除提示词", "Prompt deleted"))
        } catch { notify(saveError) }
    }

    func star(_ prompt: Prompt) {
        var next = prompt
        next.starred.toggle()
        do { try commit { try $0.upsert(next) } }
        catch { notify(saveError) }
    }

    func copy(template: Bool = false, to pasteboard: NSPasteboard = .general) {
        guard !market, editor == nil, let prompt = current else { return }
        let fields = values[prompt.id] ?? [:]
        if !template, let name = prompt.variables.first(where: {
            fields[$0, default: ""].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            missing = name
            notify(t("请先填写「\(name)」，或复制模板。", "Fill in “\(name)” first or copy the template."))
            return
        }
        missing = nil
        pasteboard.clearContents()
        guard pasteboard.setString(template ? prompt.text : prompt.rendered(fields), forType: .string) else {
            notify(t("复制失败，请重试或选中正文手动复制。", "Copy failed. Retry or select the text to copy it manually."))
            return
        }
        do {
            try commit { $0.recordCopy(prompt.id) }
            notify(template ? t("已复制模板，保留变量", "Template copied with placeholders") : t("已复制，可直接粘贴", "Copied to clipboard"))
        } catch { notify(t("已复制，使用记录未能保存。", "Copied, but usage could not be saved.")) }
    }

    func visit(_ url: URL) {
        guard Prompt.isValidSource(url.absoluteString), NSWorkspace.shared.open(url) else {
            notify(t("无法打开链接，请检查默认浏览器。", "Could not open this link. Check your default browser."))
            return
        }
    }

    func notify(_ text: String) {
        dismissal?.cancel()
        notice = text
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.6)) } catch { return }
            self?.notice = nil
        }
    }
}
