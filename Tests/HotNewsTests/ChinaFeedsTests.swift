import XCTest
@testable import HotNewsCore

final class ChinaFeedsTests: XCTestCase {
    func testWeiboOmitsAdsAndDistinguishesTopicsFromKeywords() throws {
        let data = Data("""
            {"ok":1,"data":{"realtime":[
                {"word":"冬夜","word_scheme":"#冬夜#","num":1201200,"label_name":"热"},
                {"word":"推广","is_ad":1},{"word":"置入","is_ad":"1"},
                {"word":"A+B & C","num":"9400","label_name":"其他"}
            ]}}
            """.utf8)
        let board = try ChinaFeeds.weibo(data)
        XCTAssertNil(board.source)
        XCTAssertEqual(board.items.map(\.title), ["冬夜", "A+B & C"])
        XCTAssertEqual(board.items.map(\.kind), [.topic, .search])
        XCTAssertEqual(board.items.map(\.metric), ["120.1 万", "9400"])
        XCTAssertEqual(board.items.map(\.tag), ["热", nil])
        XCTAssertEqual(board.items.first?.url, NewsLinks.search(.weibo, term: "#冬夜#"))
        XCTAssertEqual(board.items.last?.url.absoluteString, "https://s.weibo.com/weibo?q=A%2BB%20%26%20C")
    }

    func testWeiboMirrorUsesPlatformLinkOnly() throws {
        let data = Data("""
            {"code":200,"data":[{"title":"  冬日  ","hot_value":340000,"link":"https://example.com/"},{"title":" "}]}
            """.utf8)
        let board = try ChinaFeeds.weiboMirror(data)
        XCTAssertEqual(board.source, "60s.viki.moe")
        XCTAssertEqual(board.items.map(\.title), ["冬日"])
        XCTAssertEqual(board.items.first?.url, NewsLinks.search(.weibo, term: "冬日"))
        XCTAssertEqual(board.items.first?.metric, "34 万")
    }

    private let weiboPage = """
        <html><body><header><p>更新时间：2026/12/20 16:23</p></header><ol>
        <li><span>1</span><div><a href="https://s.weibo.com/weibo?q=%23AI%23&amp;t=31">AI</a>
        <p>摘要</p></div><span>2003000</span></li>
        <li><span>2</span><div><a href="https://s.weibo.com/weibo?q=bad">A &amp; B</a></div><span>9500</span></li>
        <li><span>3</span><div><a href="https://example.org/">推广</a></div></li>
        </ol></body></html>
        """

    private let weiboJSON = """
        {"boards":[{"platform":"douyin","ok":true,"items":[{"title":"其他平台"}]},
          {"platform":"weibo","ok":true,"fetched_at":"2026-12-20T16:29:03.000000000+08:00","items":[
            {"rank":2,"title":"晚霞","hot":9100,"url":"https://example.org/"},
            {"rank":1,"title":"云海","hot":300000,"tag":"新"}
          ]}]}
        """

    func testWeiboSourcesStopAtFirstUsableBoard() async throws {
        let now = try Date("2026-12-20T08:33:00Z", strategy: .iso8601)
        let hosts = ["weibo.com", "soso.re", "solarhell.github.io", "60s.viki.moe"]
        let valid = [#"{"ok":1,"data":{"realtime":[{"word":"官方"}]}}"#, weiboPage, weiboJSON,
                     #"{"code":200,"data":[{"title":"热榜"}]}"#]
        for index in valid.indices {
            var requested: [String] = []
            let board = try await ChinaFeeds.loadWeibo(now: now) { address, timeout in
                requested.append(try XCTUnwrap(URL(string: address)?.host))
                XCTAssertTrue(timeout > 0 && timeout <= 4)
                if requested.count == index + 1 { return Data(valid[index].utf8) }
                if requested.count == 1 { throw URLError(.timedOut) }
                if requested.count == 2 { return Data("<html>验证</html>".utf8) }
                return Data()
            }
            XCTAssertEqual(requested, Array(hosts.prefix(index + 1)))
            XCTAssertEqual(board.source, index == 0 ? nil : hosts[index])
            XCTAssertTrue(board.items.allSatisfy { $0.url.host == "s.weibo.com" })
        }
    }

    func testWeiboPublicPagePreservesHeatTopicsAndCollectionTime() throws {
        let now = try Date("2026-12-20T08:33:00Z", strategy: .iso8601)
        let data = Data(weiboPage.utf8)
        let board = try ChinaFeeds.weiboSoso(data, now: now)
        XCTAssertEqual(board.published, now.addingTimeInterval(-600))
        XCTAssertEqual(board.items.map(\.metric), ["200.3 万", "9500"])
        XCTAssertEqual(board.items.map(\.kind), [.topic, .search])
        XCTAssertEqual(board.items.first?.url.absoluteString, "https://s.weibo.com/weibo?q=%23AI%23")
        XCTAssertEqual(board.items.last?.url, NewsLinks.search(.weibo, term: "A & B"))
        XCTAssertThrowsError(try ChinaFeeds.weiboSoso(data, now: now.addingTimeInterval(3600)))
        XCTAssertThrowsError(try ChinaFeeds.weiboSoso(data, now: now.addingTimeInterval(-1800)))
    }

    func testWeiboSkipsHistoricalListAndUsesSuccessfulWeiboSnapshotOnly() async throws {
        let now = try Date("2026-12-20T08:33:00Z", strategy: .iso8601)
        let history = weiboPage.replacingOccurrences(of: "更新时间", with: "历史数据 · 上次成功")
        let board = try await ChinaFeeds.loadWeibo(now: now) { address, _ in
            if address.contains("soso.re") { return Data(history.utf8) }
            if address.contains("solarhell.github.io") { return Data(self.weiboJSON.utf8) }
            throw NewsError.unavailable
        }
        XCTAssertEqual(board.source, "solarhell.github.io")
        XCTAssertEqual(board.published, try Date("2026-12-20T08:29:03Z", strategy: .iso8601))
        XCTAssertEqual(board.items.map(\.title), ["云海", "晚霞"])
        XCTAssertEqual(board.items.map(\.metric), ["30 万", "9100"])
        XCTAssertEqual(board.items.first?.tag, "新")
        XCTAssertEqual(board.items.last?.url, NewsLinks.search(.weibo, term: "晚霞"))
        let failed = weiboJSON.replacingOccurrences(of: "true", with: "false")
        XCTAssertThrowsError(try ChinaFeeds.weiboSnapshot(Data(failed.utf8), now: now))
        XCTAssertThrowsError(try ChinaFeeds.weiboSnapshot(Data(weiboJSON.utf8), now: now.addingTimeInterval(3600)))
    }

    func testWeiboCancellationNeverStartsAnotherSource() async throws {
        for error: Error in [CancellationError(), URLError(.cancelled)] {
            var requests = 0
            do {
                _ = try await ChinaFeeds.loadWeibo { _, _ in requests += 1; throw error }
                XCTFail("Cancelled load returned a result")
            } catch is CancellationError {}
            XCTAssertEqual(requests, 1)
        }
    }

    func testZhihuWebOpensOnlyQuestionsAndRemovesTracking() throws {
        let data = Data("""
            {"data":[
              {"card_label":{"type":"new"},"target":{"title_area":{"text":"为什么冬天有雾凇？"},
                "metrics_area":{"text":"127 万热度"},"link":{"url":"https://www.zhihu.com/question/123?source=feed"}}},
              {"target":{"title_area":{"text":"其他站点"},"link":{"url":"https://www.zhihu.com.example.org/question/9"}}},
              {"target":{"title_area":{"text":"非问题页"},"link":{"url":"https://www.zhihu.com/question/123/answer/4"}}}
            ]}
            """.utf8)
        let board = try ChinaFeeds.zhihu(data)
        XCTAssertEqual(board.items.map(\.kind), [.question])
        XCTAssertEqual(board.items.first?.url.absoluteString, "https://www.zhihu.com/question/123")
        XCTAssertEqual(board.items.first?.metric, "127 万")
        XCTAssertEqual(board.items.first?.tag, "新")
    }

    func testZhihuUsesOfficialMobileDataBeforeMirrorAndPreservesLongIDs() async throws {
        var hosts: [String] = []
        let board = try await ChinaFeeds.loadZhihu { url, _ in
            hosts.append(try XCTUnwrap(URL(string: url)?.host))
            if hosts.count == 1 { return Data("<html>请登录</html>".utf8) }
            return Data("""
                {"data":[{"target":{"type":"question","id":2117593105037893837,"title":"星星为什么会闪？"},
                    "detail_text":"3024 万热度","card_label":{"type":"hot"}},
                    {"target":{"type":"answer","id":123,"title":"回答"}}]}
                """.utf8)
        }
        XCTAssertEqual(hosts, ["www.zhihu.com", "api.zhihu.com"])
        XCTAssertNil(board.source)
        XCTAssertEqual(board.items.map(\.url.absoluteString), ["https://www.zhihu.com/question/2117593105037893837"])
        XCTAssertEqual(board.items.first?.metric, "3024 万")
        XCTAssertEqual(board.items.first?.tag, "热")
    }

    func testKuaishouFollowsRankedReferencesAndFindsUniqueVideoForEachTopic() throws {
        let page = """
            <script>window.__APOLLO_STATE__={"defaultClient":{
              "$ROOT_QUERY.visionHotRank({})":{"result":1,"items":[
                {"id":"pin"},{"id":"first"},{"id":"missing"},{"id":"second"},{"id":"first"},{"id":"invalid"}]},
              "pin":{"rank":0,"name":"置顶","photoIds":{"json":["3pin"]}},
              "second":{"rank":2,"name":"日落","photoIds":{"json":["3snow","3sun"]}},
              "first":{"rank":1,"name":"大雪","tagType":"新","hotValue":"1199.1万","photoIds":{"json":["3snow"]}},
              "invalid":{"rank":3,"name":"无效","photoIds":{"json":["../other","https://example.org/"]}}
            }};(function(){})();</script>
            """
        let board = try ChinaFeeds.kuaishou(Data(page.utf8))
        XCTAssertEqual(board.items.map(\.title), ["大雪", "日落"])
        XCTAssertEqual(board.items.map(\.kind), [.video, .video])
        XCTAssertEqual(board.items.map(\.url.absoluteString), [
            "https://www.kuaishou.com/short-video/3snow", "https://www.kuaishou.com/short-video/3sun"
        ])
        XCTAssertEqual(board.items.map(\.metric), ["1199.1 万", nil])
        XCTAssertEqual(board.items.first?.tag, "新")
        XCTAssertThrowsError(try ChinaFeeds.kuaishou(Data("<html>验证</html>".utf8)))
    }

    func testZhihuAndKuaishouFallbacksValidateTimeAndRouteToTheirOwnPlatforms() async throws {
        let page = Data("""
            <p>更新时间：2026/12/20 16:23</p><ol>
            <li><span>1</span><a href="https://www.kuaishou.com/short-video/3abc">视频</a></li>
            <li><span>2</span><a href="https://www.zhihu.com/question/1">问题</a><span>1270000</span></li>
            <li><a href="https://www.kuaishou.com/short-video/3bad/redirect">额外路径</a></li>
            </ol>
            """.utf8)
        let now = try Date("2026-12-20T08:33:00Z", strategy: .iso8601)
        let get: ChinaFeeds.Get = { url, _ in
            guard url.hasPrefix("https://soso.re/") else { throw NewsError.unavailable }
            return page
        }
        let zhihu = try await ChinaFeeds.loadZhihu(now: now, get: get)
        let kuaishou = try await ChinaFeeds.loadKuaishou(now: now, get: get)
        XCTAssertEqual(zhihu.items.map(\.metric), ["127 万"])
        XCTAssertEqual(kuaishou.items.map(\.title), ["视频"])
        XCTAssertNil(kuaishou.items.first?.metric)
        for feed in [zhihu, kuaishou] {
            XCTAssertEqual(feed.source, "soso.re")
            XCTAssertEqual(feed.published, now.addingTimeInterval(-600))
        }
        do {
            _ = try await ChinaFeeds.loadKuaishou(now: now.addingTimeInterval(3600), get: get)
            XCTFail("Stale snapshot accepted")
        } catch NewsError.unavailable {}
    }

    func testBaiduUsesOnlyRankedRealtimeEntries() throws {
        let data = Data("""
            {"success":true,"data":{"cards":[{"typeName":"movie","content":[{"word":"电影榜"}]},
                {"typeName":"realtime","updateTime":"1750000000","topContent":[{"word":"置顶"}],
                 "content":[{"word":"晚霞","hotTag":"1","hotScore":"7809416"},{"word":"日出","hotTag":"3"}]}]}}
            """.utf8)
        let board = try ChinaFeeds.baidu(data)
        XCTAssertEqual(board.items.map(\.title), ["晚霞", "日出"])
        XCTAssertEqual(board.items.map(\.metric), ["780.9 万", nil])
        XCTAssertEqual(board.items.map(\.tag), ["新", "热"])
        XCTAssertEqual(board.items.first?.url.host, "www.baidu.com")
        XCTAssertEqual(board.published?.timeIntervalSince1970, 1_750_000_000)
    }

    func testDouyinTimestampIsInBeijingTimeAndSlashStaysInSearchTerm() throws {
        let data = Data("""
            {"status_code":0,"active_time":"2026-12-20 15:47:21","word_list":[
                {"word":"冬/夏","label":3,"hot_value":10000000},{"word":"雪场","label":9}]}
            """.utf8)
        let board = try ChinaFeeds.douyin(data)
        XCTAssertEqual(board.published, try Date("2026-12-20T07:47:21Z", strategy: .iso8601))
        XCTAssertEqual(board.items.map(\.tag), ["热", nil])
        XCTAssertEqual(board.items.first?.metric, "1000 万")
        XCTAssertEqual(board.items.first?.url.absoluteString, "https://www.douyin.com/search/%E5%86%AC%2F%E5%A4%8F")
    }

    func testDailyBoardKeepsSourceTimeAndPairsHeatByKeyword() throws {
        let data = Data("""
            <script type="application/ld+json">{"@graph":[
              {"@type":"BreadcrumbList","itemListElement":[{"name":"导航"}]},
              {"@type":"ItemList","dateModified":"2026-12-20T06:00:13.000Z","itemListElement":[
                {"name":"冬日","url":"https://example.com/"},{"name":"AI 摄影"}]}]}</script>
            <ol><li><a href="https://www.xiaohongshu.com/search_result?keyword=AI%20%E6%91%84%E5%BD%B1">AI 摄影</a>
                <span>新</span><span>212.9万</span></li></ol>
            """.utf8)
        let captured = try Date("2026-12-20T06:00:13Z", strategy: .iso8601)
        let board = try ChinaFeeds.red(data, now: captured.addingTimeInterval(3600))
        XCTAssertEqual(board.source, "xtikapi.com")
        XCTAssertEqual(board.published, captured)
        XCTAssertEqual(board.items.map(\.title), ["冬日", "AI 摄影"])
        XCTAssertEqual(board.items.map(\.metric), [nil, "212.9 万"])
        XCTAssertEqual(board.items.first?.url, NewsLinks.search(.red, term: "冬日"))
        XCTAssertThrowsError(try ChinaFeeds.red(data, now: captured.addingTimeInterval(48 * 3600)))
        XCTAssertThrowsError(try ChinaFeeds.red(data, now: captured.addingTimeInterval(-3600)))
    }

    func testErrorPagesAndEmptyResultsAreNotBoards() {
        XCTAssertThrowsError(try ChinaFeeds.weibo(Data("<html>登录</html>".utf8)))
        XCTAssertThrowsError(try ChinaFeeds.weiboMirror(Data(#"{"code":500,"data":[{"title":"错误"}]}"#.utf8)))
        XCTAssertThrowsError(try ChinaFeeds.baidu(Data(#"{"success":true,"data":{"cards":[]}}"#.utf8)))
        XCTAssertThrowsError(try ChinaFeeds.douyin(Data(#"{"status_code":0,"word_list":[{"word":" "} ]}"#.utf8)))
        XCTAssertThrowsError(try ChinaFeeds.red(Data("<html>访问受限</html>".utf8)))
    }
}
