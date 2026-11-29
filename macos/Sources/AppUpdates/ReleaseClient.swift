import Foundation

public enum ReleaseClient {
    public static func check(current: String, system: String, session: URLSession = .shared) async throws -> AppRelease? {
        let data: Data?
        let listing: ReleaseListing
        do {
            data = try await fetch("https://gitee.com/api/v5/repos/zhidapro/zbox-mac/releases/latest", accept: "application/json", session: session)
        } catch {
            // The public release page remains available when Gitee's anonymous API is rate limited.
            guard let page = try await fetch("https://gitee.com/zhidapro/zbox-mac/releases", accept: "text/html", session: session) else {
                throw UpdateError("发行页面暂时不可用，请稍后重试。 / Release page unavailable. Try again later.")
            }
            listing = try ReleaseListing.parsePage(page)
            return try await loadManifest(listing, current: current, system: system, session: session)
        }
        guard let data else { return nil }
        listing = try JSONDecoder().decode(ReleaseListing.self, from: data)
        return try await loadManifest(listing, current: current, system: system, session: session)
    }
    private static func loadManifest(_ listing: ReleaseListing, current: String, system: String, session: URLSession) async throws -> AppRelease? {
        guard let attachment = try listing.update(current: current) else { return nil }
        guard let data = try await fetch(attachment.url.absoluteString, accept: "application/json", session: session, attachment: true) else {
            throw UpdateError("更新清单附件 zbox-update.json 无法下载，请等待发布者补全。 / The zbox-update.json attachment is unavailable. Please wait for the publisher to fix it.")
        }
        let release = try AppRelease.parse(data, version: attachment.version, system: system)
        return try listing.resolveDownload(release)
    }
    private static func fetch(_ address: String, accept: String, session: URLSession, attachment: Bool = false) async throws -> Data? {
        var request = URLRequest(url: URL(string: address)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.url?.scheme == "https",
              response.url?.host == "gitee.com" || (attachment && response.url?.host == "foruda.gitee.com") else {
            throw UpdateError("更新服务返回了无效地址，请稍后重试。 / Invalid update service address. Try again later.")
        }
        if response.statusCode == 404 { return nil }
        guard response.statusCode == 200 else {
            if [403, 429].contains(response.statusCode) {
                throw UpdateError("更新服务暂时限制访问（HTTP \(response.statusCode)），请稍后重试。 / Update service access is temporarily limited (HTTP \(response.statusCode)). Try again later.")
            }
            throw UpdateError("更新服务暂时不可用（HTTP \(response.statusCode)），请稍后重试。 / Update service unavailable (HTTP \(response.statusCode)). Try again later.")
        }
        guard !data.isEmpty, data.count <= 1024 * 1024 else {
            throw UpdateError("版本信息为空或超出大小限制，请稍后重试。 / Release information is empty or exceeds the size limit. Try again later.")
        }
        return data
    }
}

struct ReleaseListing: Decodable {
    struct Asset: Decodable {
        let name: String
        let browser_download_url: String
    }
    let tag_name: String
    let prerelease: Bool?
    let draft: Bool?
    let assets: [Asset]?

    /// Older build scripts always added `v`, even when the published tag did not.
    /// Resolve only that mismatch, using the actual attachment on this release.
    func resolveDownload(_ release: AppRelease) throws -> AppRelease {
        let prefix = "/zhidapro/zbox-mac/releases/download/"
        let wrongTag = tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : "v" + tag_name
        let name = release.url.lastPathComponent
        guard release.url.host == "gitee.com",
              release.url.path == prefix + wrongTag + "/" + name else { return release }
        let matches = (assets ?? []).filter { $0.name == name }
        guard matches.count == 1, let url = URL(string: matches[0].browser_download_url),
              url.scheme == "https", url.host == "gitee.com", url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil,
              url.path == prefix + tag_name + "/" + name else {
            throw UpdateError("更新清单的 ZIP 地址与发行标签不一致，且未找到唯一有效的 ZIP 附件，请等待发布者修正。 / The ZIP URL does not match the release tag and no unique valid ZIP attachment was found. Please wait for the publisher to fix it.")
        }
        return AppRelease(version: release.version, platform: release.platform,
                          minimumSystemVersion: release.minimumSystemVersion, url: url,
                          sha256: release.sha256, bytes: release.bytes)
    }

    func update(current: String) throws -> (version: String, url: URL)? {
        guard prerelease != true, draft != true else { return nil }
        let version = tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name
        guard AppRelease.components(version) != nil, AppRelease.newer(version, than: current) else { return nil }
        let manifests = (assets ?? []).filter { $0.name == "zbox-update.json" }
        guard manifests.count == 1 else {
            throw UpdateError("新版发行附件必须包含唯一的 zbox-update.json 更新清单，请等待发布者补全。 / The release must contain exactly one zbox-update.json attachment.")
        }
        guard let url = URL(string: manifests[0].browser_download_url), url.scheme == "https", url.host == "gitee.com",
              url.user == nil, url.password == nil else {
            throw UpdateError("更新清单附件地址无效。 / Invalid update manifest attachment URL.")
        }
        return (version, url)
    }

    /// Read attachments only from the download list of the release marked as latest.
    static func parsePage(_ data: Data) throws -> ReleaseListing {
        guard let html = String(data: data, encoding: .utf8) else { throw invalidPage }
        let document = try XMLDocument(xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
        let items = try document.nodes(forXPath: "//div[contains(concat(' ', normalize-space(@class), ' '), ' release-tag-item ')]")
        let latest = try items.filter { item in
            try item.nodes(forXPath: ".//a[@href='/zhidapro/zbox-mac/releases/latest']").contains {
                try owningRelease($0) === item
            }
        }
        guard latest.count == 1, let item = latest.first as? XMLElement,
              let tag = item.attribute(forName: "data-tag")?.stringValue,
              AppRelease.components(tag.hasPrefix("v") ? String(tag.dropFirst()) : tag) != nil else { throw invalidPage }
        // HTML tidying may nest historical releases inside the latest download list.
        // Each marker and attachment must belong to its nearest release ancestor.
        let lists = try item.nodes(forXPath: ".//*[contains(concat(' ', normalize-space(@class), ' '), ' releases-download-list ')]").filter {
            try owningRelease($0) === item
        }
        let links = try lists.flatMap { try $0.nodes(forXPath: ".//a[@href]") }.filter {
            try owningRelease($0) === item
        }
        let assets = links.compactMap { node -> Asset? in
            guard let link = node as? XMLElement, let href = link.attribute(forName: "href")?.stringValue,
                  let url = URL(string: href, relativeTo: URL(string: "https://gitee.com"))?.absoluteURL else { return nil }
            return Asset(name: (link.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines), browser_download_url: url.absoluteString)
        }
        return ReleaseListing(tag_name: tag, prerelease: false, draft: false, assets: assets)
    }
    private static func owningRelease(_ node: XMLNode) throws -> XMLNode? {
        try node.nodes(forXPath: "ancestor::div[contains(concat(' ', normalize-space(@class), ' '), ' release-tag-item ')][1]").first
    }
    private static var invalidPage: UpdateError {
        UpdateError("发行页面未提供可识别的正式版本信息，请稍后重试。 / No recognizable stable release was found. Try again later.")
    }
}
