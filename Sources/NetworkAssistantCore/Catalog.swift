import Foundation

public struct NetworkPreferences: Equatable {
    public let autoCheck: Bool
    public let hideIP: Bool
    public let timeout: Int

    public init(_ values: [String: String]) {
        autoCheck = values["autoCheck"] == "true"
        hideIP = values["hideIP"] == "true"
        let seconds = Int(values["timeout"] ?? "") ?? 5
        timeout = [3, 5, 10, 15].contains(seconds) ? seconds : 5
    }
}

public enum NetworkPage: String, CaseIterable, Sendable {
    case home, split
}

public struct ProbeJob: Sendable {
    public let id: String
    public let target: ProbeTarget
}

/// Only IDs from this bundled catalog cross the UI boundary. Search strings never become URLs.
public struct NetworkCatalog {
    public struct Site: Codable {
        public let id, name, english, domain, type, g, alias: String
    }

    public struct Link: Encodable {
        public let id, name, english, domain: String
    }

    public static let connectivity = [
        Link(id: "l0", name: "字节跳动", english: "ByteDance", domain: "www.bytedance.com"),
        Link(id: "l1", name: "哔哩哔哩", english: "Bilibili", domain: "www.bilibili.com"),
        Link(id: "l2", name: "微信", english: "WeChat", domain: "weixin.qq.com"),
        Link(id: "l3", name: "淘宝", english: "Taobao", domain: "www.taobao.com"),
        Link(id: "l4", name: "GitHub", english: "GitHub", domain: "github.com"),
        Link(id: "l5", name: "X/Twitter", english: "X/Twitter", domain: "x.com"),
        Link(id: "l6", name: "Cloudflare", english: "Cloudflare", domain: "www.cloudflare.com"),
        Link(id: "l7", name: "YouTube", english: "YouTube", domain: "www.youtube.com")
    ]
    private static let overview: [String: ProbeTarget] = [
        "v4": .ipv4, "local": .local, "s0": .ip138, "s1": .ipcn, "s2": .cloudflare, "s3": .ipinfo
    ].merging(connectivity.map { ($0.id, .connectivity($0.domain)) }) { existing, _ in existing }

    public let sites: [Site]
    private let websites: [String: ProbeTarget]
    public var timingOnlyIDs: [String] {
        sites.filter { ProbeEndpoint(.website($0.domain))?.format == .reachability }.map(\.id)
    }

    public init(data: Data) throws {
        let rows = try JSONDecoder().decode([Site].self, from: data)
        var targets: [String: ProbeTarget] = [:]
        guard !rows.isEmpty, Set(rows.map(\.domain)).count == rows.count else { throw CatalogError.invalid }
        for site in rows {
            guard !site.id.isEmpty, targets[site.id] == nil, ["国内", "国际"].contains(site.g),
                  site.domain.count <= 253, site.domain.range(of: #"^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$"#, options: .regularExpression) != nil
            else { throw CatalogError.invalid }
            targets[site.id] = .website(site.domain)
        }
        sites = rows
        websites = targets
    }

    public func jobs(page: NetworkPage, ids: [String]) throws -> [ProbeJob] {
        let targets = page == .home ? Self.overview : websites
        guard !ids.isEmpty, ids.count <= targets.count, Set(ids).count == ids.count else { throw CatalogError.invalid }
        return try ids.map { id in
            guard let target = targets[id] else { throw CatalogError.invalid }
            return ProbeJob(id: id, target: target)
        }
    }

    private enum CatalogError: Error { case invalid }
}
