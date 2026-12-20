import XCTest
@testable import HotNewsCore

final class XPostsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_767_227_400) // 2026-01-01 00:30 UTC
    private typealias Row = [String: Any]

    private func row(_ id: String, _ replies: Int, _ text: String, lang: String = "zh",
                     time: String = "2026-01-01T00:05:00.000Z") -> Row {
        ["id": id, "screenName": "user_1", "authorName": "作者", "lang": lang, "text": text,
         "sourceUrl": "https://x.com/user_1/status/\(id)", "tweetCreatedAt": time, "repliesCount": replies]
    }

    private func page(_ rising: [Row], hot: [Row] = [], range: String = "24h", extra: String = "") throws -> Data {
        let props: Row = ["range": range, "risingTweets": rising, "hotTweets": hot]
        let fields: [Any] = ["$", "$Lf", NSNull(), props]
        let json = try JSONSerialization.data(withJSONObject: fields)
        let payload = "a:[1]\n23:" + String(decoding: json, as: UTF8.self) + "\n" + extra
        let parts = [payload.prefix(37), payload.dropFirst(37)]
        let html = try parts.map {
            let chunk = try JSONSerialization.data(withJSONObject: [1, String($0)] as [Any])
            return "<script>self.__next_f.push(\(String(decoding: chunk, as: UTF8.self)))</script>"
        }.joined()
        return Data(html.utf8)
    }

    func testCombinesPublicListsDeduplicatesAndRanksByRepliesThenTime() async throws {
        let general = try page([row("9", 2, "旧的讨论"), row("10", 4, "星空\n摄影 https://t.co/link")],
                               hot: [row("9", 7, "更新的讨论"), row("11", 4, "更新", time: "2026-01-01T00:09:00Z")])
        let english = try page([row("12", 12, "News https://\nexample.org", lang: "en")], hot: [row("10", 3, "重复")])
        let board = try await XPosts.load(now: now) { address in
            switch address {
            case "https://sopilot.net/zh/rank/tweets?range=24h": return general
            case "https://sopilot.net/rank/tweets?range=24h&category=English": return english
            default: XCTFail("Unexpected source"); throw NewsError.unavailable
            }
        }
        XCTAssertEqual(board.source, "SoPilot")
        XCTAssertEqual(board.items.map(\.title), ["News", "更新的讨论", "更新", "星空 摄影"])
        XCTAssertEqual(board.items.map(\.post?.replyCount), [12, 7, 4, 4])
        XCTAssertEqual(board.items.map(\.post?.language), ["en", "zh", "zh", "zh"])
        XCTAssertTrue(board.items.allSatisfy { $0.kind == .post && $0.metric == nil && $0.post?.author == "作者" })
        XCTAssertEqual(board.items.first?.post?.handle, "user_1")
        XCTAssertEqual(board.items.first?.url.absoluteString, "https://x.com/user_1/status/12")
        XCTAssertEqual(board.items.first?.post?.createdAt, now.addingTimeInterval(-1500))
    }

    func testRejectsStaleFutureMissingContentAndMismatchedLinks() async throws {
        var rows = [row("1", 7, "保留"), row("2", 8, "https://t.co/only"), row("3", 55, "无效", lang: "ja"),
                    row("4", 0, "没有回复"), row("5", 7, "过期", time: "2025-12-31T00:29:59Z"),
                    row("6", 9, "未来", time: "2026-01-01T01:00:00Z"), row("7", 8, "   "), row("bad", 5, "错误 ID")]
        for url in ["https://x.com.example.org/user_1/status/8", "https://x.com/user_1/status/99",
                    "https://x.com/user_1/status/8?track=1", "https://x.com/other/status/8",
                    "http://x.com/user_1/status/8", "https://x.com/user_1/status/8/photo/1"] {
            var entry = row("8", 7, "无效链接")
            entry["sourceUrl"] = url
            rows.append(entry)
        }
        let valid = try page(rows)
        let stale = try page([row("99", 100, "周榜")], range: "7d")
        let board = try await XPosts.load(now: now) { $0.contains("English") ? stale : valid }
        XCTAssertEqual(board.items.map(\.title), ["保留"])
    }

    func testMultibyteLongTextReferencesAndPartialFailure() async throws {
        let body = "雪🌨️\n下一行" + String(repeating: "长", count: 1200)
        let extra = "2b:T\(String(body.utf8.count, radix: 16)),\(body)2c:[1]\n"
        let data = try page([row("51", 7, "$2b"), row("52", 32, "$missing"), row("53", 2, "$$12 only", lang: "en")],
                            extra: extra)
        let board = try await XPosts.load(now: now) { address in
            if !address.contains("English") { throw URLError(.timedOut) }
            return data
        }
        XCTAssertEqual(board.items.count, 2)
        XCTAssertEqual(board.items.first?.title.count, 1000)
        XCTAssertTrue(board.items.first?.title.hasPrefix("雪🌨️ 下一行") == true)
        XCTAssertEqual(board.items.last?.title, "$12 only")
    }

    func testNoFakeFallbackForInvalidPagesOrCancellation() async throws {
        let empty = try page([])
        do {
            _ = try await XPosts.load { $0.contains("English") ? empty : Data("<html>登录</html>".utf8) }
            XCTFail("No discussion posts were available")
        } catch NewsError.unavailable {}
        let valid = try page([row("1", 1, "测试")])
        do {
            _ = try await XPosts.load(now: now) { address in
                if address.contains("English") { throw URLError(.cancelled) }
                return valid
            }
            XCTFail("Cancelled requests must not publish partial results")
        } catch is CancellationError {}
    }
}
