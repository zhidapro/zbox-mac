import Foundation

enum ChinaFeeds {
    private typealias Object = [String: Any]
    private typealias Source = (url: String, timeout: TimeInterval, parse: (Data) throws -> NewsFeed)
    typealias Get = (String, TimeInterval) async throws -> Data

    static func load(_ id: FeedID, client: NewsClient) async throws -> NewsFeed {
        switch id {
        case .weibo:
            return try await loadWeibo { try await client.get($0, timeout: $1) }
        case .zhihu:
            return try await loadZhihu { try await client.get($0, timeout: $1) }
        case .kuaishou:
            return try await loadKuaishou { try await client.get($0, timeout: $1) }
        case .baidu:
            return try baidu(await client.get("https://top.baidu.com/api/board?platform=pc&tab=realtime"))
        case .douyin:
            return try douyin(await client.get("https://www.iesdouyin.com/web/api/v2/hotsearch/billboard/word/"))
        case .red:
            return try red(await client.get("https://xtikapi.com/zh/trends/xiaohongshu"))
        default:
            throw NewsError.unavailable
        }
    }

    static func loadWeibo(now: Date = Date(), get: Get) async throws -> NewsFeed {
        try await firstAvailable([
            ("https://weibo.com/ajax/side/hotSearch", 2, weibo),
            ("https://soso.re/weibo", 3.5, { try weiboSoso($0, now: now) }),
            ("https://solarhell.github.io/hot-search-crawler/latest.json", 3.5, { try weiboSnapshot($0, now: now) }),
            ("https://60s.viki.moe/v2/weibo", 3.5, weiboMirror)
        ], get: get)
    }

    static func loadZhihu(now: Date = Date(), get: Get) async throws -> NewsFeed {
        try await firstAvailable([
            ("https://www.zhihu.com/api/v3/feed/topstory/hot-list-web?limit=50&desktop=true", 3, zhihu),
            ("https://api.zhihu.com/topstory/hot-lists/total?limit=50", 3, zhihu),
            ("https://soso.re/zhihu", 4, { try soso($0, feed: .zhihu, now: now) })
        ], get: get)
    }

    static func loadKuaishou(now: Date = Date(), get: Get) async throws -> NewsFeed {
        try await firstAvailable([
            (FeedID.kuaishou.home.absoluteString, 5, kuaishou),
            ("https://soso.re/kuaishou", 4, { try soso($0, feed: .kuaishou, now: now) })
        ], get: get)
    }

    // A visitor challenge, a stale snapshot and an empty result all mean try the next public source.
    // Keep requests sequential so a successful source never contacts the remaining services.
    private static func firstAvailable(_ sources: [Source], get: Get) async throws -> NewsFeed {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for source in sources {
            try Task.checkCancellation()
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { break }
            do {
                let data = try await get(source.url, min(source.timeout, remaining))
                try Task.checkCancellation()
                return try source.parse(data).validated()
            } catch is CancellationError {
                throw CancellationError()
            } catch URLError.cancelled {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
            }
        }
        throw NewsError.unavailable
    }

    static func weibo(_ data: Data) throws -> NewsFeed {
        let root = try object(data)
        guard root["ok"] as? Int == 1, let body = root["data"] as? Object,
              let rows = body["realtime"] as? [Object] else { throw NewsError.invalidData }
        let items = rows.compactMap { row -> NewsItem? in
            guard integer(row["is_ad"]) != 1, let title = row["word"] as? String else { return nil }
            let topic = (row["word_scheme"] as? String).flatMap { $0.hasPrefix("#") && $0.hasSuffix("#") ? $0 : nil }
            return item(.weibo, title: title, topic: topic, value: row["num"],
                        tag: row["label_name"] as? String)
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items)
    }

    static func weiboSoso(_ data: Data, now: Date) throws -> NewsFeed {
        try soso(data, feed: .weibo, now: now)
    }

    private static func soso(_ data: Data, feed: FeedID, now: Date) throws -> NewsFeed {
        guard let html = String(data: data, encoding: .utf8) else { throw NewsError.invalidData }
        let page = try XMLDocument(xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
        let prefix: String
        switch feed {
        case .weibo: prefix = "https://s.weibo.com/weibo?q="
        case .zhihu: prefix = "https://www.zhihu.com/question/"
        case .kuaishou: prefix = "https://www.kuaishou.com/short-video/"
        default: throw NewsError.invalidData
        }
        let anchor = ".//a[starts-with(@href,'\(prefix)')]"
        // A failed sync can leave a complete list on screen marked as historical.
        guard let list = try page.nodes(forXPath: "//ol[\(anchor)]").first,
              let header = try list.nodes(forXPath: "preceding::p[1]").first?.stringValue,
              let match = header.trimmingCharacters(in: .whitespacesAndNewlines)
                .wholeMatch(of: #/(?:更新时间|上次更新)\s*[：:·]\s*(\d{4}\/\d{1,2}\/\d{1,2} \d{1,2}:\d{2})/#) else {
            throw NewsError.invalidData
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        guard let published = formatter.date(from: String(match.1)) else { throw NewsError.invalidData }
        try checkSnapshotTime(published, now: now)
        let items = try list.nodes(forXPath: "./li").compactMap { row -> NewsItem? in
            guard let link = try row.nodes(forXPath: anchor).first as? XMLElement,
                  let title = link.stringValue, let href = link.attribute(forName: "href")?.stringValue else { return nil }
            let value = try row.nodes(forXPath: "./span[2]").first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            if feed == .weibo { return weiboEntry(title: title, link: href, value: value) }
            return rankedItem(feed, title: title, href: href, metric: heat(value))
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items, source: "soso.re", published: published)
    }

    static func weiboSnapshot(_ data: Data, now: Date) throws -> NewsFeed {
        let root = try object(data)
        guard let boards = root["boards"] as? [Object],
              let board = boards.first(where: { $0["platform"] as? String == "weibo" }),
              board["ok"] as? Bool == true, let timestamp = board["fetched_at"] as? String,
              let published = try? Date(timestamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: timestamp.contains("."))),
              let rows = board["items"] as? [Object] else { throw NewsError.invalidData }
        try checkSnapshotTime(published, now: now)
        let items = rows.sorted { (integer($0["rank"]) ?? .max) < (integer($1["rank"]) ?? .max) }.compactMap { row in
            weiboEntry(title: row["title"] as? String, link: row["url"] as? String,
                       value: row["hot"], tag: row["tag"] as? String)
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items, source: "solarhell.github.io", published: published)
    }

    private static func checkSnapshotTime(_ published: Date, now: Date) throws {
        // Both mirrors update every ten minutes. Allow missed refreshes and modest clock skew.
        let age = now.timeIntervalSince(published)
        guard age >= -10 * 60, age <= 3600 else { throw NewsError.unavailable }
    }

    private static func weiboEntry(title: String?, link: String?, value: Any?, tag: String? = nil) -> NewsItem? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
        // Keep hashtag semantics, but rebuild the URL from the visible text without tracking parameters.
        let query = link.flatMap { URLComponents(string: $0) }?.queryItems?.first(where: { $0.name == "q" })?.value
        return item(.weibo, title: title, topic: query == "#\(title)#" ? query : nil, value: value, tag: tag)
    }

    static func weiboMirror(_ data: Data) throws -> NewsFeed {
        let root = try object(data)
        guard root["code"] as? Int == 200, let rows = root["data"] as? [Object] else { throw NewsError.invalidData }
        let items = rows.compactMap { item(.weibo, title: $0["title"], value: $0["hot_value"]) }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items, source: "60s.viki.moe")
    }

    static func zhihu(_ data: Data) throws -> NewsFeed {
        guard let rows = try object(data)["data"] as? [Object] else { throw NewsError.invalidData }
        let items = rows.compactMap { row -> NewsItem? in
            guard let target = row["target"] as? Object else { return nil }
            let title, href: String
            let metric: String?
            if let area = target["title_area"] as? Object {
                guard let text = area["text"] as? String, let url = (target["link"] as? Object)?["url"] as? String else {
                    return nil
                }
                title = text
                href = url
                metric = (target["metrics_area"] as? Object)?["text"] as? String
            } else {
                // The mobile API returns a numeric question ID and a link to JSON, not a web page.
                guard target["type"] as? String == "question", let id = integer(target["id"]), id > 0,
                      let text = target["title"] as? String else { return nil }
                title = text
                href = "https://www.zhihu.com/question/\(id)"
                metric = row["detail_text"] as? String
            }
            let label = (row["card_label"] as? Object)?["type"] as? String
            let tag = label == "new" ? "新" : label == "hot" || label == "boiling" ? "热" : nil
            return rankedItem(.zhihu, title: title, href: href, metric: formattedHeat(metric), tag: tag)
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items)
    }

    static func kuaishou(_ data: Data) throws -> NewsFeed {
        // Read the public page's JSON payload as data. Never execute its embedded scripts.
        guard let page = String(data: data, encoding: .utf8),
              let marker = page.firstMatch(of: #/window\.__APOLLO_STATE__\s*=\s*/#),
              let script = page[marker.range.upperBound...].range(of: "</script>") else { throw NewsError.invalidData }
        let body = page[marker.range.upperBound..<script.lowerBound]
        let end = body.range(of: ";(function()", options: .backwards)?.lowerBound ?? body.endIndex
        let json = body[..<end].trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ";")))
        guard let state = try object(Data(json.utf8))["defaultClient"] as? Object,
              let board = state.first(where: { $0.key.hasPrefix("$ROOT_QUERY.visionHotRank(") })?.value as? Object,
              integer(board["result"]) == 1, let rows = board["items"] as? [Object] else { throw NewsError.invalidData }

        var usedVideos = Set<String>(), usedTopics = Set<String>()
        let items = rows.compactMap { ref -> NewsItem? in
            guard let key = ref["id"] as? String, let row = state[key] as? Object,
                  integer(row["rank"]) != 0, let title = row["name"] as? String, !usedTopics.contains(title),
                  let videos = (row["photoIds"] as? Object)?["json"] as? [String],
                  let video = videos.first(where: { !usedVideos.contains($0) && $0.wholeMatch(of: #/[A-Za-z0-9]{1,64}/#) != nil })
            else { return nil }
            usedTopics.insert(title)
            usedVideos.insert(video)
            let tag = row["tagType"] as? String
            return rankedItem(.kuaishou, title: title, href: "https://www.kuaishou.com/short-video/\(video)",
                              metric: formattedHeat(row["hotValue"] as? String), tag: tag == "新" || tag == "热" ? tag : nil)
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items)
    }

    private static func formattedHeat(_ text: String?) -> String? {
        guard let value = text?.wholeMatch(of: #/([0-9]{1,12}(?:\.[0-9]+)?)\s*(万|亿)?(?:热度)?/#) else { return nil }
        return String(value.1) + (value.2.map { " " + $0 } ?? "")
    }

    private static func rankedItem(_ id: FeedID, title: String, href: String, metric: String?, tag: String? = nil) -> NewsItem? {
        guard let url = NewsLinks.safe(href), url.host == id.domain else { return nil }
        let kind: LinkKind
        switch id {
        case .zhihu where url.path.wholeMatch(of: #/\/question\/[0-9]{1,20}/#) != nil: kind = .question
        case .kuaishou where url.path.wholeMatch(of: #/\/short-video\/[a-zA-Z0-9]{1,64}/#) != nil: kind = .video
        default: return nil
        }
        guard let direct = NewsLinks.safe("https://" + id.domain + url.path) else { return nil }
        return NewsItem(title: title, url: direct, kind: kind, metric: metric, tag: tag)
    }

    static func baidu(_ data: Data) throws -> NewsFeed {
        let root = try object(data)
        // Only content is ranked. topContent and news are separate editorial selections.
        guard root["success"] as? Bool == true, let body = root["data"] as? Object,
              let cards = body["cards"] as? [Object],
              let board = cards.first(where: { $0["typeName"] as? String == "realtime" }),
              let rows = board["content"] as? [Object] else { throw NewsError.invalidData }
        let items = rows.compactMap { row in
            item(.baidu, title: row["word"], value: row["hotScore"], tag: tag(row["hotTag"]))
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        let published = integer(board["updateTime"]).map { Date(timeIntervalSince1970: Double($0)) }
        return NewsFeed(items: items, published: published)
    }

    static func douyin(_ data: Data) throws -> NewsFeed {
        let root = try object(data)
        guard root["status_code"] as? Int == 0, let rows = root["word_list"] as? [Object] else {
            throw NewsError.invalidData
        }
        let items = rows.compactMap { row in
            item(.douyin, title: row["word"], value: row["hot_value"], tag: tag(row["label"]))
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let published = (root["active_time"] as? String).flatMap(formatter.date(from:))
        return NewsFeed(items: items, published: published)
    }

    static func red(_ data: Data, now: Date = Date()) throws -> NewsFeed {
        // The public page is a daily snapshot. Use the ItemList timestamp, not the request time.
        guard let html = String(data: data, encoding: .utf8),
              let script = html.firstMatch(of: #/<script type="application\/ld\+json">([^<]+)<\/script>/#),
              let graph = try object(Data(script.1.utf8))["@graph"] as? [Object],
              let list = graph.first(where: { $0["@type"] as? String == "ItemList" }),
              let date = list["dateModified"] as? String,
              let published = try? Date(date, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: date.contains("."))),
              let rows = list["itemListElement"] as? [Object] else { throw NewsError.invalidData }
        // Allow a late daily refresh, but never present an old archive as today's board.
        let age = now.timeIntervalSince(published)
        guard age >= -15 * 60, age <= 36 * 3600 else { throw NewsError.unavailable }

        // Heat is only present in the rendered list. Match by keyword so missing badges cannot shift ranks.
        var scores: [String: String] = [:]
        let score = #/<a href="https:\/\/www\.xiaohongshu\.com\/search_result\?keyword=([^"&]+)"[^>]*>[^<]*<\/a>\s*(?:<span[^>]*>新<\/span>\s*)?<span[^>]*>([0-9.]{1,12})(万|亿)?<\/span>/#
        for match in html.matches(of: score) {
            guard let title = match.1.removingPercentEncoding else { continue }
            scores[title] = String(match.2) + (match.3.map { " " + $0 } ?? "")
        }
        let items = rows.compactMap { row -> NewsItem? in
            guard let title = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let url = NewsLinks.search(.red, term: title) else { return nil }
            return NewsItem(title: title, url: url, kind: .search, metric: scores[title])
        }
        guard !items.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: items, source: "xtikapi.com", published: published)
    }

    private static func object(_ data: Data) throws -> Object {
        guard let result = try? JSONSerialization.jsonObject(with: data) as? Object else { throw NewsError.invalidData }
        return result
    }

    private static func integer(_ value: Any?) -> Int? {
        (value as? Int) ?? (value as? String).flatMap(Int.init)
    }

    private static func tag(_ code: Any?) -> String? {
        switch integer(code) {
        case 1: return "新"
        case 3: return "热"
        default: return nil
        }
    }

    private static func heat(_ value: Any?) -> String? {
        guard let count = integer(value), count > 0 else { return nil }
        guard count >= 10_000 else { return String(count) }
        let text = String(format: "%.1f", Double(count) / 10_000)
        return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + " 万"
    }

    private static func item(_ id: FeedID, title: Any?, topic: String? = nil, value: Any?, tag: String? = nil) -> NewsItem? {
        guard let title = (title as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              let url = NewsLinks.search(id, term: topic ?? title) else { return nil }
        return NewsItem(title: title, url: url, kind: topic == nil ? .search : .topic, metric: heat(value),
                        tag: tag == "新" || tag == "热" ? tag : nil)
    }
}
