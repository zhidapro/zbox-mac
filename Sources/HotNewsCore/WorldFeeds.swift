import Foundation

enum WorldFeeds {
    static func load(_ id: FeedID, client: NewsClient) async throws -> NewsFeed {
        switch id {
        case .x:
            return try await XPosts.load { try await client.get($0, headers: ["Cache-Control": "no-store"]) }
        case .ai:
            return try await aiHot(client.get("https://aihot.news/api/v1/hot-topics"))
        case .sina:
            return try await sina(client.get("https://newsapp.sina.cn/api/hotlist"))
        case .hn:
            return try await hackerNews(client.get(FeedID.hn.home.absoluteString))
        case .github:
            return try await github(client.get(id.home.absoluteString, headers: ["Accept-Language": "en-US"], timeout: 15))
        default:
            throw NewsError.unavailable
        }
    }

    private static func document(_ data: Data) throws -> XMLDocument {
        guard let html = String(data: data, encoding: .utf8) else { throw NewsError.invalidData }
        return try XMLDocument(xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
    }

    // Allow clock skew and delayed updates,
    // but do not replace the last good board with an old snapshot.
    private static func checkLatest(_ published: Date, now: Date) throws {
        let age = now.timeIntervalSince(published)
        guard age >= -10 * 60, age <= 4 * 3600 else { throw NewsError.unavailable }
    }

    static func github(_ data: Data) throws -> NewsFeed {
        guard let html = String(data: data, encoding: .utf8) else { throw NewsError.invalidData }
        // Foundation's HTML tidy pass drops HTML5 article elements. Keep each
        // project in one container so missing fields cannot shift the next row.
        let normalized = html.replacingOccurrences(of: #"<article(?=\s)"#, with: "<div", options: .regularExpression)
            .replacingOccurrences(of: "</article>", with: "</div>")
        let page = try XMLDocument(xmlString: normalized, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
        let rows = try page.nodes(forXPath: "//div[contains(concat(' ', normalize-space(@class), ' '), ' Box-row ')]")
        let items = try rows.compactMap { row -> NewsItem? in
            guard let path = try row.nodes(forXPath: "./h2/a/@href").first?.stringValue,
                  let repo = path.wholeMatch(of: #/\/([A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?)\/([A-Za-z0-9_.-]{1,100})/#),
                  repo.2 != ".", repo.2 != "..", let url = NewsLinks.safe("https://github.com" + path) else { return nil }
            let summary = try row.nodes(forXPath: "./p").first?.stringValue?
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // The /stargazers link reports lifetime stars. Only use the daily gain.
            let daily = try row.nodes(forXPath: ".//span[contains(@class,'float-sm-right')]").first?
                .stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let match = daily?.wholeMatch(of: #/([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)\s+stars? today/#)
            let stars = match.flatMap { Int($0.1.replacingOccurrences(of: ",", with: "")) }
            let metric = stars.map { "+" + $0.formatted(.number.locale(Locale(identifier: "en_US"))) + " ★" }
            return NewsItem(title: String(path.dropFirst()), url: url, kind: .repository, metric: metric,
                            summary: summary == "" ? nil : summary)
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items)
    }

    // Front-page order is authoritative. The points live in the following row,
    // and some posts (including jobs) have no score at all.
    static func hackerNews(_ data: Data) throws -> NewsFeed {
        let page = try document(data)
        let links = try page.nodes(forXPath: "//span[@class='titleline']/a[@href]")
        let items = try links.compactMap { node -> NewsItem? in
            guard let link = node as? XMLElement, let title = link.stringValue,
                  let href = link.attribute(forName: "href")?.stringValue else { return nil }
            let url: URL
            let kind: LinkKind
            if let original = NewsLinks.safe(href) {
                url = original
                kind = original.host == FeedID.hn.domain && original.path == "/item" ? .post : .article
            } else if href.wholeMatch(of: #/item\?id=[0-9]+/#) != nil,
                      let post = NewsLinks.safe(FeedID.hn.home.absoluteString + href) {
                url = post
                kind = .post
            } else if href.hasPrefix("http://") {
                // Keep HTTP-only submissions accessible via their HTTPS discussion page.
                guard let id = try link.nodes(forXPath: "ancestor::tr[1]/@id").first?.stringValue,
                      id.wholeMatch(of: #/[0-9]+/#) != nil,
                      let post = NewsLinks.safe("https://news.ycombinator.com/item?id=" + id) else { return nil }
                url = post
                kind = .post
            } else {
                return nil
            }
            let score = try link.nodes(forXPath: "ancestor::tr[1]/following-sibling::tr[1]//span[@class='score']").first?.stringValue
            let points = score?.split(separator: " ").first.flatMap { Int($0) }
            return NewsItem(title: title, url: url, kind: kind, metric: points.map { "\($0) 分" })
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items)
    }

    // AIHOT's public Top 10 distinguishes original reporting, story timelines,
    // and its own item pages. sourceCount is coverage, not a popularity score.
    static func aiHot(_ data: Data) throws -> NewsFeed {
        struct Response: Decodable {
            struct Topic: Decodable {
                struct Links: Decodable { let original, story, aihot: String? }
                let rank: Int
                let title: String
                let links: Links
                let sourceCount: Int?
            }
            let items: [Topic]
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { throw NewsError.invalidData }
        let items = response.items.sorted { $0.rank < $1.rank }.compactMap { topic -> NewsItem? in
            let metric = topic.sourceCount.map { "\($0) 个来源" }
            if let original = topic.links.original.flatMap(NewsLinks.safe) {
                let isPost = original.host == "x.com" && original.path.contains("/status/")
                return NewsItem(title: topic.title, url: original, kind: isPost ? .post : .article, metric: metric)
            }
            if let story = topic.links.story.flatMap(NewsLinks.safe), story.host == "aihot.news" {
                return NewsItem(title: topic.title, url: story, kind: .event, metric: metric)
            }
            guard let item = topic.links.aihot.flatMap(NewsLinks.safe), item.host == "aihot.news" else { return nil }
            return NewsItem(title: topic.title, url: item, kind: .article, metric: metric)
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items)
    }

    static func sina(_ data: Data, now: Date = Date()) throws -> NewsFeed {
        struct Response: Decodable {
            struct Board: Decodable {
                struct Entry: Decodable {
                    struct Base: Decodable {
                        struct Target: Decodable { let url: String? }
                        let base: Target?
                    }
                    struct Info: Decodable {
                        let title, hotValue: String?
                        let showTag: [String]?
                    }
                    let base: Base?
                    let info: Info?
                }
                let date: TimeInterval
                let hotList: [Entry]
            }
            let status: Int
            let data: Board
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { throw NewsError.invalidData }
        let published = Date(timeIntervalSince1970: response.data.date)
        guard response.status == 0 else { throw NewsError.unavailable }
        try checkLatest(published, now: now)
        let items = response.data.hotList.compactMap { row -> NewsItem? in
            guard let info = row.info, let title = info.title, let raw = row.base?.base?.url else { return nil }
            // Some Sina article links still use the old HTTP scheme.
            let https = raw.hasPrefix("http://") ? "https://" + raw.dropFirst(7) : raw
            guard let url = NewsLinks.safe(https), let host = url.host,
                  host.hasSuffix(".sina.com.cn") || host.hasSuffix(".sina.cn") else { return nil }
            let tag = info.showTag?.first { !$0.isEmpty }
            let metric = info.hotValue?.replacingOccurrences(of: "万", with: " 万")
            return NewsItem(title: title, url: url, kind: host == "so.sina.cn" ? .search : .article, metric: metric, tag: tag)
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items, published: published)
    }
}
