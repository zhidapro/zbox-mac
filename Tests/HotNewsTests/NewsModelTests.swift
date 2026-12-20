import Combine
import XCTest
@testable import HotNewsCore
@testable import HotNewsPlugin

@MainActor
final class NewsModelTests: XCTestCase {
    private func settings(_ ids: FeedID...) -> [String: String] {
        Dictionary(uniqueKeysWithValues: FeedID.allCases.map { ($0.settingKey, String(ids.contains($0))) })
    }

    private func board(_ titles: [String]) -> NewsFeed {
        NewsFeed(items: titles.map { NewsItem(title: $0, url: NewsLinks.search(.baidu, term: $0)!, kind: .search) })
    }

    private func waitUntilIdle(_ model: NewsModel) async {
        let idle = expectation(description: "Requested boards finished")
        let subscription = model.$loading.first(where: \.isEmpty).sink { _ in idle.fulfill() }
        defer { subscription.cancel() }
        await fulfillment(of: [idle], timeout: 2)
    }

    func testLinksAndCachedEntriesRejectUnsafeDestinations() throws {
        for raw in ["http://example.org", "file:///tmp/story", "javascript:void(0)", "https://name@example.org",
                    "https://example.org:8080", "https://127.0.0.1", "https://host.local", "https://a.localhost"] {
            XCTAssertNil(NewsLinks.safe(raw), raw)
        }
        XCTAssertNil(NewsLinks.search(.x, term: "keyword"))
        let search = try XCTUnwrap(NewsLinks.search(.baidu, term: "C++ & #AI?"))
        XCTAssertEqual(search.absoluteString, "https://www.baidu.com/s?wd=C%2B%2B%20%26%20%23AI%3F")
        XCTAssertNil(NewsLinks.search(.baidu, term: ""))
        let item = NewsItem(title: "标题", url: search, kind: .search)
        let unsafe = NewsItem(title: "无效", url: URL(filePath: "/tmp/story"), kind: .article)
        XCTAssertEqual(try NewsFeed(items: [unsafe, item, item]).validated().items, [item])
        XCTAssertThrowsError(try NewsFeed(items: [unsafe]).validated())
    }

    func testXSearchUsesTextAuthorAndHandleAndOpensOriginalPost() async throws {
        let posts = (1...11).map { index in
            NewsItem(title: index == 11 ? "傍晚的湖边" : "A walk at noon",
                     url: URL(string: "https://x.com/lens\(index)/status/20951000000000000\(index)")!, kind: .post,
                     post: XPost(author: index == 11 ? "林野" : "Maya", handle: "lens\(index)", createdAt: Date(),
                                 replyCount: 100 - index, language: index == 11 ? "zh" : "en"))
        }
        let model = NewsModel(root: nil) { _ in NewsFeed(items: posts) }
        defer { model.stop() }
        var opened = [URL]()
        model.openURL = { opened.append($0); return true }
        model.apply(settings(.x))
        model.open()
        await waitUntilIdle(model)
        XCTAssertEqual(model.visibleStories.count, 10)
        for keyword in ["湖边", " 林野 ", "LENS11", "@Lens11"] {
            model.query = keyword
            XCTAssertEqual(model.visibleStories.map(\.rank), [11], keyword)
        }
        let story = try XCTUnwrap(model.visibleStories.first)
        model.visit(story)
        model.present(list: true, feed: .x)
        model.activate()
        XCTAssertEqual(opened, [posts[10].url, posts[10].url])
        XCTAssertEqual(model.read, [story.id])
        model.apply(settings(.weibo))
        model.visit(story)
        XCTAssertEqual(opened.count, 2)
    }

    func testSearchRetainsRanksAndKeyboardAndMouseOpenTheSameURL() async throws {
        let full = board(["春", "夏", "秋", "冬", "雪", "云", "风", "雾", "雨", "霜", "AI 天气"])
        let short = board(["晚霞"])
        let model = NewsModel(root: nil) { $0 == .baidu ? full : short }
        defer { model.stop() }
        var opened: [URL] = []
        model.openURL = { opened.append($0); return true }
        XCTAssertEqual(model.enabled, [.weibo, .zhihu, .baidu, .github, .ai, .douyin, .red, .kuaishou, .x])
        model.apply(settings(.baidu, .hn))
        XCTAssertTrue(model.loading.isEmpty)
        model.open()
        await waitUntilIdle(model)
        XCTAssertEqual(model.visible(.baidu).map(\.rank), Array(1...10))
        model.move(1, across: false)
        model.move(1, across: false)
        model.move(1, across: true)
        XCTAssertEqual(model.cursor, model.visible(.hn).first?.id)
        model.query = " ai "
        XCTAssertNil(model.cursor)
        XCTAssertEqual(model.sections, [.baidu])
        XCTAssertEqual(model.visibleStories.map(\.rank), [11])
        let hit = try XCTUnwrap(model.visibleStories.first)
        model.activate()
        model.visit(hit)
        XCTAssertEqual(opened, [hit.item.url, hit.item.url])
        XCTAssertEqual(model.read, [hit.id])
        model.query = ""
        model.present(list: true, feed: .baidu)
        XCTAssertEqual(model.visibleStories.count, 11)
        model.apply(settings(.hn))
        XCTAssertNil(model.selected)
        XCTAssertEqual(model.shown, [.hn])
        model.visit(hit)
        model.platform(.hn)
        XCTAssertEqual(opened, [hit.item.url, hit.item.url, FeedID.hn.home])
    }

    func testOrderingKeepsHiddenChannelsAndRepairsUnknownOrRepeatedIDs() {
        let expected: [FeedID] = [.weibo, .zhihu, .baidu, .github, .ai, .douyin, .red, .kuaishou, .x, .sina, .hn]
        XCTAssertEqual(FeedID.ordered(in: [:]), expected)
        var prefs = [FeedID.orderKey: "github,hn,unknown,github,weibo", FeedID.github.settingKey: "false"]
        let repaired: [FeedID] = [.github, .hn, .weibo, .zhihu, .baidu, .ai, .douyin, .red, .kuaishou, .x, .sina]
        XCTAssertEqual(FeedID.ordered(in: prefs), repaired)
        XCTAssertEqual(FeedID.enabled(in: prefs), repaired.filter { $0 != .github && $0.defaultEnabled })
        prefs[FeedID.orderKey] = FeedID.encodeOrder(repaired)
        prefs[FeedID.github.settingKey] = "true"
        prefs[FeedID.hn.settingKey] = "true"
        XCTAssertEqual(FeedID.enabled(in: prefs), Array(repaired.dropLast()))
        prefs[FeedID.orderKey] = ""
        XCTAssertEqual(FeedID.enabled(in: prefs), expected.filter { $0 != .sina })
    }

    func testMovingLoadedSourcesDoesNotRequestAgainOrLoseCurrentSelection() async throws {
        let fixture = board(["热点"])
        let model = NewsModel(root: nil) { _ in fixture }
        defer { model.stop() }
        var prefs = settings(.github, .zhihu)
        model.apply(prefs)
        model.open()
        await waitUntilIdle(model)
        model.present(list: true, feed: .zhihu)
        model.move(1, across: false)
        let selection = try XCTUnwrap(model.cursor)
        prefs[FeedID.orderKey] = FeedID.encodeOrder([.github, .zhihu])
        model.apply(prefs)
        XCTAssertTrue(model.loading.isEmpty)
        XCTAssertEqual(model.cursor, selection)
        XCTAssertEqual(model.selected, .zhihu)
        model.present(list: false)
        XCTAssertEqual(model.visibleStories.map(\.feed), [.github, .zhihu])
        model.present(list: true)
        XCTAssertEqual(model.visibleStories.map(\.feed), [.github, .zhihu])
    }

    func testCachedRepositoryKeepsTheFullDescriptionAndLegacyBoardsStillLoad() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let summary = String(repeating: "用于桌面端的开源编辑器。", count: 40)
        let project = NewsItem(title: "demo/editor", url: URL(string: "https://github.com/demo/editor")!,
                               kind: .repository, metric: "+115 ★", summary: summary)
        try NewsCache.save(NewsFeed(items: [project]), for: .github, in: root)
        XCTAssertEqual(NewsCache.load(.github, in: root)?.items.first?.summary, summary)
        let old = board(["旧榜单"])
        try NewsCache.save(old, for: .baidu, in: root)
        XCTAssertEqual(NewsCache.load(.baidu, in: root), old)
    }

    private actor Retry {
        var first = true
        func fetch(_ fresh: NewsFeed) throws -> NewsFeed {
            if first { first = false; throw NewsError.unavailable }
            return fresh
        }
    }

    func testOfflineStartupRetryAndClearWhileOpen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cached = board(["缓存"]), fresh = board(["更新"]), retry = Retry()
        try NewsCache.save(cached, for: .x, in: root)
        XCTAssertFalse(NewsCache.hasData(in: root))
        try NewsCache.save(cached, for: .baidu, in: root)
        let model = NewsModel(root: root) { _ in try await retry.fetch(fresh) }
        defer { model.stop() }
        var preferences = settings(.baidu)
        model.apply(preferences)
        model.open()
        XCTAssertEqual(model.boards[.baidu], cached)
        await waitUntilIdle(model)
        XCTAssertEqual(model.failures, [.baidu])
        XCTAssertEqual(model.boards[.baidu], cached)
        model.refresh([.baidu])
        await waitUntilIdle(model)
        XCTAssertTrue(model.failures.isEmpty)
        XCTAssertEqual(model.boards[.baidu], fresh)
        XCTAssertEqual(NewsCache.load(.baidu, in: root), fresh)
        preferences["cacheRevision"] = "1"
        model.apply(preferences)
        XCTAssertTrue(model.boards.isEmpty)
        XCTAssertFalse(NewsCache.hasData(in: root))
    }

    func testStopCancelsPendingFetchAndPreventsReopeningLinks() async {
        let started = expectation(description: "Fetch started")
        let cancelled = expectation(description: "Fetch cancelled")
        let model = NewsModel(root: nil) { _ in
            started.fulfill()
            do { try await Task.sleep(for: .seconds(30)) }
            catch { cancelled.fulfill(); throw error }
            throw NewsError.unavailable
        }
        model.openURL = { _ in XCTFail("Stopped model opened a URL"); return false }
        model.apply(settings(.baidu))
        model.open()
        model.open()
        await fulfillment(of: [started], timeout: 2)
        model.stop()
        model.refresh([.baidu])
        model.platform(.baidu)
        await fulfillment(of: [cancelled], timeout: 2)
        XCTAssertTrue(model.loading.isEmpty)
        XCTAssertTrue(model.failures.isEmpty)
        XCTAssertTrue(model.boards.isEmpty)
    }
}
