import XCTest
@testable import HotNewsCore

final class WorldFeedsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_767_227_400) // 2026-01-01 00:30 UTC

    func testAIHotRankOriginalAndStoryFallbacks() throws {
        let json = """
        {"items":[
          {"rank":2,"title":"话题","links":{"story":"https://aihot.news/story/2","original":"file:///bad"}},
          {"rank":1,"title":"新模型","sourceCount":7,"links":{"original":"https://example.org/model","story":"https://aihot.news/story/1"}},
          {"rank":3,"title":"补充","links":{"original":"https://x.com/research/status/3"}},
          {"rank":4,"title":"报道","links":{"aihot":"https://aihot.news/items/4"}},
          {"rank":5,"title":"无效地址","links":{"story":"https://invalid.example/story/5"}}
        ]}
        """
        let feed = try WorldFeeds.aiHot(Data(json.utf8))
        XCTAssertEqual(feed.items.map(\.title), ["新模型", "话题", "补充", "报道"])
        XCTAssertEqual(feed.items.map(\.kind), [.article, .event, .post, .article])
        XCTAssertEqual(feed.items.map(\.url.absoluteString), [
            "https://example.org/model", "https://aihot.news/story/2",
            "https://x.com/research/status/3", "https://aihot.news/items/4"
        ])
        XCTAssertEqual(feed.items[0].metric, "7 个来源")
    }

    func testSinaDistinguishesSearchFromDirectNewsAndRejectsOtherDomains() throws {
        let json = """
        {"status":0,"data":{"date":1767227400,"hotList":[
          {"base":{"base":{"url":"https://so.sina.cn/search/list.d.html?keyword=test"}},"info":{"title":"热搜","hotValue":"33万","showTag":["","新"]}},
          {"base":{"base":{"url":"http://k.sina.com.cn/123.html"}},"info":{"title":"文章"}},
          {"base":{"base":{"url":"https://news.sina.cn.example.com/4"}},"info":{"title":"无效域名"}},
          {"base":{"base":{"url":"sinanews://sina.cn/link"}},"info":{"title":"应用链接"}}
        ]}}
        """
        let feed = try WorldFeeds.sina(Data(json.utf8), now: now)
        XCTAssertEqual(feed.published, now)
        XCTAssertEqual(feed.items.map(\.kind), [.search, .article])
        XCTAssertEqual(feed.items.map(\.metric), ["33 万", nil])
        XCTAssertEqual(feed.items.first?.tag, "新")
        XCTAssertEqual(feed.items.last?.url.absoluteString, "https://k.sina.com.cn/123.html")
        XCTAssertThrowsError(try WorldFeeds.sina(Data(json.utf8), now: now.addingTimeInterval(86400)))
    }

    func testGitHubKeepsRankOrderAndFullSummariesWithDailyGains() throws {
        let longText = String(repeating: "A multilingual tool for researchers. ", count: 10)
        let page = """
        <article class="Box-row">
          <a href="/login?return_to=ignored">Star</a>
          <h2><a href="/North-leaf/inkpad.swift"><span>North-leaf /</span> inkpad.swift</a></h2>
          <p>
            Notes   &amp; sketches
            for  macOS.
          </p>
          <div><a href="/North-leaf/inkpad.swift/stargazers">99,999</a>
          <span class="d-inline-block float-sm-right">1 star today</span></div>
        </article>
        <article class="Box-row">
          <h2><a href="/riverdesk/flow_kit">flow kit</a></h2>
          <a href="/riverdesk/flow_kit/stargazers">42</a>
        </article>
        <article
          class="Box-row another-class">
          <h2><a href="/p/.github">Profile</a></h2>
          <p>\(longText)完整简介</p>
          <span class="float-sm-right"> 1,428 stars today </span>
        </article>
        """
        let feed = try WorldFeeds.github(Data(page.utf8))
        XCTAssertEqual(feed.items.map(\.title), ["North-leaf/inkpad.swift", "riverdesk/flow_kit", "p/.github"])
        XCTAssertEqual(feed.items.map(\.url.absoluteString), feed.items.map { "https://github.com/" + $0.title })
        XCTAssertEqual(feed.items.map(\.kind), [.repository, .repository, .repository])
        XCTAssertEqual(feed.items.map(\.summary), ["Notes & sketches for macOS.", nil, longText + "完整简介"])
        XCTAssertEqual(feed.items.map(\.metric), ["+1 ★", nil, "+1,428 ★"])
    }

    func testGitHubRejectsInvalidLinksAndDoesNotInventDailyGains() throws {
        func row(_ href: String, _ stars: String) -> String {
            """
            <article class="Box-row"><h2><a href="\(href)">untrusted label</a></h2>
            <p>  </p><span class="float-sm-right">\(stars)</span></article>
            """
        }
        let invalid = ["https://github.com.example.org/a/b", "//evil.test/b", "javascript:alert(1)",
                       "/owner", "/a/../b", "/a/..", "/a/.", "/a/%2Fb", "/a/b?x=y", "/a/b#readme",
                       "/a/b/stargazers", "/-bad/repo", "/a/b/"].map { row($0, "7 stars today") }.joined()
        XCTAssertThrowsError(try WorldFeeds.github(Data(invalid.utf8)))
        let mixed = invalid + row("/example/weekly", "123 stars this week") + row("/example/today", "2500 stars today")
        let feed = try WorldFeeds.github(Data(mixed.utf8))
        XCTAssertEqual(feed.items.map(\.title), ["example/weekly", "example/today"])
        XCTAssertEqual(feed.items.map(\.metric), [nil, "+2,500 ★"])
        XCTAssertNil(feed.items.first?.summary)
    }

    func testHackerNewsPreservesOrderUnscoredRowsAndDiscussionLinks() throws {
        let page = """
        <table>
          <tr class="athing submission" id="7"><td><span class="titleline"><a href="https://example.org/?a=1&amp;b=2">A&#x2F;B &amp; C</a></span></td></tr>
          <tr><td><span class="score">17 points</span></td></tr>
          <tr class="athing submission" id="8"><td><span class="titleline"><a href="item?id=8">Ask HN</a></span></td></tr>
          <tr><td>unscored</td></tr>
          <tr class="athing submission" id="9"><td><span class="titleline"><a href="http://example.org/post">HTTP only</a></span></td></tr>
          <tr><td><span class="score">1 point</span></td></tr>
          <tr class="athing submission" id="10"><td><span class="titleline"><a href="javascript:void(0)">Ignore</a></span></td></tr>
        </table>
        """
        let feed = try WorldFeeds.hackerNews(Data(page.utf8))
        XCTAssertEqual(feed.items.map(\.title), ["A/B & C", "Ask HN", "HTTP only"])
        XCTAssertEqual(feed.items.map(\.metric), ["17 分", nil, "1 分"])
        XCTAssertEqual(feed.items.map(\.kind), [.article, .post, .post])
        XCTAssertEqual(feed.items.map(\.url.absoluteString), [
            "https://example.org/?a=1&b=2", "https://news.ycombinator.com/item?id=8",
            "https://news.ycombinator.com/item?id=9"
        ])
    }

    func testNoResultsOnInterruptionOrUnrecognizedResponses() {
        let errorPage = Data("<html><body>Access denied</body></html>".utf8)
        XCTAssertThrowsError(try WorldFeeds.hackerNews(errorPage))
        XCTAssertThrowsError(try WorldFeeds.aiHot(Data(#"{"items":[]}"#.utf8)))
        XCTAssertThrowsError(try WorldFeeds.sina(Data(#"{"status":1,"msg":"retry"}"#.utf8), now: now))
    }
}
