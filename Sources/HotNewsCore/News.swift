import Foundation

public enum FeedID: String, CaseIterable, Codable, Sendable {
    case weibo, zhihu, baidu, github, ai, douyin, red, kuaishou, x, sina, hn

    public static let orderKey = "feedOrder"
    public var settingKey: String { "feed." + rawValue }
    public var defaultEnabled: Bool { self != .sina && self != .hn }

    public static func encodeOrder(_ feeds: [Self]) -> String {
        feeds.map(\.rawValue).joined(separator: ",")
    }

    public static func ordered(in settings: [String: String]) -> [Self] {
        guard let order = settings[orderKey], !order.isEmpty else { return allCases }
        // Restore hidden sources in place and append newly supported ones only once.
        let saved = order.split(separator: ",").compactMap { Self(rawValue: String($0)) }
        var seen = Set<Self>()
        return (saved + allCases).filter { seen.insert($0).inserted }
    }

    public static func enabled(in settings: [String: String]) -> [Self] {
        ordered(in: settings).filter { id in settings[id.settingKey].flatMap(Bool.init) ?? id.defaultEnabled }
    }

    public func name(english: Bool) -> String {
        switch self {
        case .weibo: return english ? "Weibo" : "微博热搜"
        case .zhihu: return english ? "Zhihu" : "知乎热榜"
        case .baidu: return english ? "Baidu" : "百度热搜"
        case .github: return english ? "GitHub Trending" : "GitHub 热门仓库"
        case .kuaishou: return english ? "Kuaishou" : "快手热榜"
        case .douyin: return english ? "Douyin" : "抖音热榜"
        case .red: return english ? "Xiaohongshu" : "小红书热搜"
        case .x: return english ? "X Hot Posts" : "X 热议帖"
        case .ai: return english ? "AIHOT" : "AIHOT 热点"
        case .sina: return english ? "Sina News" : "新浪新闻热榜"
        case .hn: return "Hacker News"
        }
    }

    public var domain: String { home.host! }

    public var home: URL {
        let address: String
        switch self {
        case .weibo: address = "https://s.weibo.com/top/summary?cate=realtimehot"
        case .zhihu: address = "https://www.zhihu.com/hot"
        case .baidu: address = "https://top.baidu.com/board?tab=realtime"
        case .github: address = "https://github.com/trending?since=daily"
        case .kuaishou: address = "https://www.kuaishou.com/brilliant"
        case .douyin: address = "https://www.douyin.com/share/billboard"
        case .red: address = "https://www.xiaohongshu.com/explore"
        case .x: address = "https://x.com/"
        case .ai: address = "https://aihot.news/hot"
        case .sina: address = "https://sinanews.sina.cn/h5/top_news_list.d.html"
        case .hn: address = "https://news.ycombinator.com/"
        }
        return URL(string: address)!
    }
}

public enum LinkKind: String, Codable, Sendable {
    case article, topic, search, video, post, note, event, question, repository
}

public struct XPost: Codable, Equatable, Sendable {
    public let author: String
    public let handle: String
    public let createdAt: Date
    public let replyCount: Int
    public let language: String
    public var mention: String { "@" + handle }
}

public struct NewsItem: Codable, Equatable, Sendable {
    public let title: String
    public let url: URL
    public let kind: LinkKind
    public let metric: String?
    public let tag: String?
    public let summary: String?
    public let post: XPost?

    init(title: String, url: URL, kind: LinkKind, metric: String? = nil, tag: String? = nil,
         summary: String? = nil, post: XPost? = nil) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.url = url
        self.kind = kind
        self.metric = metric
        self.tag = tag
        self.summary = summary
        self.post = post
    }
}

public struct NewsFeed: Codable, Equatable, Sendable {
    public let items: [NewsItem]
    public let source: String?
    public let published: Date?
    public let fetched: Date

    init(items: [NewsItem], source: String? = nil, published: Date? = nil, fetched: Date = Date()) {
        self.items = items
        self.source = source
        self.published = published
        self.fetched = fetched
    }

    // Apply the same checks to the network response and to previously saved boards.
    func validated() throws -> NewsFeed {
        var seen = Set<URL>()
        let valid = items.filter {
            !$0.title.isEmpty && $0.title.count <= 1000 && NewsLinks.safe($0.url.absoluteString) != nil &&
                seen.insert($0.url).inserted
        }
        guard !valid.isEmpty else { throw NewsError.invalidData }
        return NewsFeed(items: valid, source: source, published: published, fetched: fetched)
    }
}

public enum NewsError: Error { case invalidData, unavailable }

public enum NewsLinks {
    public static func safe(_ raw: String) -> URL? {
        guard raw.utf8.count <= 8192, !raw.contains("\\"),
              let url = URL(string: raw), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased(), host.contains("."), !host.hasSuffix(".local"),
              !host.hasSuffix(".localhost"), host.last?.isLetter == true, !host.contains("%") else { return nil }
        return url
    }

    static func search(_ id: FeedID, term: String) -> URL? {
        let prefix: String
        switch id {
        case .weibo: prefix = "https://s.weibo.com/weibo?q="
        case .baidu: prefix = "https://www.baidu.com/s?wd="
        case .douyin: prefix = "https://www.douyin.com/search/"
        case .red: prefix = "https://www.xiaohongshu.com/search_result?keyword="
        default: return nil
        }
        guard !term.isEmpty, let escaped = term.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return safe(prefix + escaped)
    }
}
