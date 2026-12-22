import XCTest
@testable import HotNewsCore
@testable import HotNewsPlugin

@MainActor
final class NewsPerformanceTests: XCTestCase {
    func testLocalSearchAndNavigation() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ZBOX_NATIVE_PERF"] == "1")
        let feed = NewsFeed(items: (1...50).map {
            NewsItem(title: "本地合成新闻标题 第\($0)条", url: URL(string: "https://example.org/story/\($0)")!, kind: .article)
        })
        let model = NewsModel(root: nil) { _ in feed }
        model.apply(Dictionary(uniqueKeysWithValues: FeedID.allCases.map { ($0.settingKey, "true") }))
        model.open()
        defer { model.stop() }
        for _ in 0..<100 where !model.loading.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(model.boards.count, FeedID.allCases.count)
        var navigation = [Double](), search = [Double]()
        for index in 1...25 {
            var start = ProcessInfo.processInfo.systemUptime
            model.query = "第\(index)条"
            let count = model.visibleStories.count
            search.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            XCTAssertEqual(count, FeedID.allCases.count)
            model.move(1, across: false)
            start = ProcessInfo.processInfo.systemUptime
            model.move(1, across: true)
            navigation.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            XCTAssertEqual(model.cursor?.feed, .zhihu)
        }
        print("NATIVE_PERF news 550 headlines median ms n=25 search=\(search.sorted()[12]) navigate=\(navigation.sorted()[12])")
    }
}
