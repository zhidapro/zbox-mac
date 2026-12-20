import AppKit
import Combine
import HotNewsCore

struct RankedStory: Identifiable {
    struct Key: Hashable {
        let feed: FeedID
        let url: URL
    }
    let feed: FeedID
    let rank: Int
    let item: NewsItem
    var id: Key { Key(feed: feed, url: item.url) }
}

@MainActor
final class NewsModel: ObservableObject {
    static let overviewLimit = 10
    typealias Fetch = @Sendable (FeedID) async throws -> NewsFeed

    @Published var english = false
    @Published var skin = "classic"
    @Published private(set) var enabled = FeedID.enabled(in: [:])
    @Published private(set) var boards = [FeedID: NewsFeed]()
    @Published private(set) var loading = Set<FeedID>()
    @Published private(set) var failures = Set<FeedID>()
    @Published private(set) var read = Set<RankedStory.Key>()
    @Published private(set) var list = false
    @Published private(set) var selected: FeedID?
    @Published var query = "" { didSet { if oldValue != query { cursor = nil } } }
    @Published var cursor: RankedStory.Key?
    @Published var focusSearch = false
    @Published var cacheError = false
    @Published var openError = false

    private let root: URL?
    private let fetch: Fetch
    private var tasks: [FeedID: Task<Void, Never>] = [:]
    private var revision: String?
    private var active = false
    var openSettings: () -> Void = {}
    var openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }

    init(root: URL?, fetch: Fetch? = nil) {
        self.root = root
        let client = NewsClient()
        self.fetch = fetch ?? { try await client.load($0) }
    }

    func t(_ zh: String, _ en: String) -> String { english ? en : zh }

    func apply(_ settings: [String: String]) {
        let updated = FeedID.enabled(in: settings)
        let added = updated.filter { !enabled.contains($0) }
        let clear = revision != settings["cacheRevision"]
        revision = settings["cacheRevision"]
        enabled = updated
        guard active else { return }
        if let selected, !updated.contains(selected) { present(list: list) }
        if clear {
            cancelAll()
            boards.removeAll()
            failures.removeAll()
            read.removeAll()
            cursor = nil
            cacheError = false
            // A response might have been written between the host's deletion and the settings message.
            if let root {
                do { try NewsCache.clear(in: root) } catch { cacheError = true }
            }
            return
        }
        for id in FeedID.allCases where !updated.contains(id) {
            tasks.removeValue(forKey: id)?.cancel()
            loading.remove(id)
            failures.remove(id)
            boards[id] = nil
            if cursor?.feed == id { cursor = nil }
        }
        start(added)
    }

    func open() {
        guard !active else { return }
        active = true
        start(enabled)
    }

    private func start(_ ids: [FeedID]) {
        for id in ids {
            if let root, let saved = NewsCache.load(id, in: root) { boards[id] = saved }
        }
        refresh(ids)
    }

    func stop() {
        active = false
        cancelAll()
    }

    private func cancelAll() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        loading.removeAll()
    }

    func refresh(_ ids: [FeedID]) {
        guard active else { return }
        for id in ids where enabled.contains(id) && tasks[id] == nil {
            loading.insert(id)
            failures.remove(id)
            tasks[id] = Task { [weak self, fetch] in
                do {
                    let feed = try await fetch(id)
                    guard let self, !Task.isCancelled else { return }
                    self.boards[id] = feed
                    if let root = self.root {
                        do { try NewsCache.save(feed, for: id, in: root) }
                        catch { self.cacheError = true }
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.failures.insert(id)
                }
                self?.loading.remove(id)
                self?.tasks[id] = nil
                if let self, let key = self.cursor, key.feed == id, !self.visibleStories.contains(where: { $0.id == key }) {
                    self.cursor = nil
                }
            }
        }
    }

    var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var shown: [FeedID] { selected.map { [$0] } ?? enabled }
    var sections: [FeedID] { shown.filter { term.isEmpty || !stories($0).isEmpty } }
    func stories(_ id: FeedID) -> [RankedStory] {
        let keyword = term
        return (boards[id]?.items ?? []).enumerated().compactMap { offset, item in
            guard keyword.isEmpty || item.title.localizedCaseInsensitiveContains(keyword)
                || item.post?.author.localizedCaseInsensitiveContains(keyword) == true
                || item.post?.mention.localizedCaseInsensitiveContains(keyword) == true else { return nil }
            return RankedStory(feed: id, rank: offset + 1, item: item)
        }
    }
    func visible(_ id: FeedID) -> [RankedStory] {
        let all = stories(id)
        return list || !term.isEmpty ? all : Array(all.prefix(Self.overviewLimit))
    }
    var visibleStories: [RankedStory] { sections.flatMap(visible) }

    func present(list: Bool, feed: FeedID? = nil) {
        self.list = list
        selected = feed
        cursor = nil
        focusSearch = false
    }

    func move(_ step: Int, across: Bool) {
        let rows = visibleStories
        guard !rows.isEmpty else { return }
        guard let cursor, let index = rows.firstIndex(where: { $0.id == cursor }) else {
            self.cursor = rows[0].id
            return
        }
        if across {
            let feeds = sections.filter { !visible($0).isEmpty }
            guard let current = feeds.firstIndex(of: cursor.feed), feeds.indices.contains(current + step) else { return }
            let offset = visible(cursor.feed).firstIndex(where: { $0.id == cursor }) ?? 0
            let other = visible(feeds[current + step])
            self.cursor = other[min(offset, other.count - 1)].id
        } else {
            self.cursor = rows[min(rows.count - 1, max(0, index + step))].id
        }
    }

    func activate() {
        let rows = visibleStories
        if let story = rows.first(where: { $0.id == cursor }) ?? rows.first { visit(story) }
    }

    func visit(_ story: RankedStory) {
        guard active, enabled.contains(story.feed), let url = NewsLinks.safe(story.item.url.absoluteString) else { return }
        if openURL(url) { read.insert(story.id) } else { openError = true }
    }

    func platform(_ id: FeedID) {
        guard active, enabled.contains(id) else { return }
        if !openURL(id.home) { openError = true }
    }
}
