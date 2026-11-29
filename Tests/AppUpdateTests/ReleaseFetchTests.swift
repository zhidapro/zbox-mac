import XCTest
@testable import AppUpdates

private final class ReleaseURLProtocol: URLProtocol {
    static var replies: [(Int, String)] = []
    static var paths: [String] = []
    static var responseURLs: [String: URL] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.paths.append(request.url!.path)
        guard !Self.replies.isEmpty else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
        }
        let (status, body) = Self.replies.removeFirst()
        let response = HTTPURLResponse(url: Self.responseURLs[request.url!.path] ?? request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class ReleaseFetchTests: XCTestCase {
    let manifest = #"{"version":"0.3.3","platform":"macos-universal","minimumSystemVersion":"15.0.0","url":"https://gitee.com/zhidapro/zbox-mac/releases/download/v0.3.3/zBox.zip","sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","bytes":1024}"#
    let attachmentPath = "/zhidapro/zbox-mac/releases/download/v0.3.3/zbox-update.json"
    let apiPath = "/api/v5/repos/zhidapro/zbox-mac/releases/latest"
    let pagePath = "/zhidapro/zbox-mac/releases"
    func feed(tag: String = "v0.3.3", assets: [[String: String]]? = nil, prerelease: Bool = false, draft: Bool = false) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: ["tag_name": tag, "prerelease": prerelease, "draft": draft,
            "body": "```zbox-update\n\(manifest.replacingOccurrences(of: "0.3.3", with: "9.0.0"))\n```",
            "assets": assets ?? [["name": "zbox-update.json", "browser_download_url": "https://gitee.com" + attachmentPath]]])
        return String(decoding: data, as: UTF8.self)
    }
    func page(tag: String = "v0.3.3", latest: Bool = true, attachments: String? = nil) -> String {
        """
        <html><body><div class='release-tag-item' data-tag='\(tag)'>
        \(latest ? "<a href='/zhidapro/zbox-mac/releases/latest'>最新版</a>" : "")
        <div class='markdown-body'><a href='https://gitee.com/body.json'>zbox-update.json</a></div>
        <div class='ui celled list releases-download-list'>
        \(attachments ?? "<div class='item'><a href='\(attachmentPath)'><i class='file archive outline icon'></i>\nzbox-update.json\n</a></div>")
        </div></div></body></html>
        """
    }
    func session(_ replies: [(Int, String)]) -> URLSession {
        ReleaseURLProtocol.replies = replies; ReleaseURLProtocol.paths = []; ReleaseURLProtocol.responseURLs = [:]
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ReleaseURLProtocol.self]
        return URLSession(configuration: config)
    }
    func assertFailure(_ replies: [(Int, String)], requests: Int, containing text: String) async {
        let session = session(replies); defer { session.invalidateAndCancel() }
        do {
            _ = try await ReleaseClient.check(current: "0.3.2", system: "15.0.0", session: session)
            XCTFail("Expected update error")
        } catch { XCTAssertTrue(error.localizedDescription.contains(text), error.localizedDescription) }
        XCTAssertEqual(ReleaseURLProtocol.paths.count, requests)
    }
    func testSuccessfulAPIReadsAttachmentAndIgnoresBody() async throws {
        let session = session([(200, try feed()), (200, manifest)]); defer { session.invalidateAndCancel() }
        let release = try await ReleaseClient.check(current: "0.3.2", system: "15.0.0", session: session)
        XCTAssertEqual(release?.version, "0.3.3")
        XCTAssertEqual(ReleaseURLProtocol.paths, [apiPath, attachmentPath])
    }
    func testDownloadUsesActualAttachmentWhenTagPrefixDiffers() async throws {
        for tag in ["0.6.4", "v0.6.4"] {
            let wrongTag = tag == "0.6.4" ? "v0.6.4" : "0.6.4"
            let base = "https://gitee.com/zhidapro/zbox-mac/releases/download/"
            let name = "zBox-0.6.4-macos-universal.zip"
            let actual = base + tag + "/" + name
            let data = manifest.replacingOccurrences(of: "0.3.3", with: "0.6.4")
                .replacingOccurrences(of: base + "v0.6.4/zBox.zip", with: base + wrongTag + "/" + name)
            let assets = [["name": "zbox-update.json", "browser_download_url": base + tag + "/zbox-update.json"],
                          ["name": name, "browser_download_url": actual]]
            for fallback in [false, true] {
                let listing = fallback ? page(tag: tag, attachments: assets.map { "<a href='\($0["browser_download_url"]!)'>\($0["name"]!)</a>" }.joined()) : try feed(tag: tag, assets: assets)
                let session = session((fallback ? [(403, "limited")] : []) + [(200, listing), (200, data)])
                defer { session.invalidateAndCancel() }
                let release = try await ReleaseClient.check(current: "0.4.3", system: "15.0.0", session: session)
                XCTAssertEqual(release?.url.absoluteString, actual)
                XCTAssertEqual(release?.bytes, 1024)
                XCTAssertEqual(release?.sha256, String(repeating: "a", count: 64))
            }
        }
    }
    func testTagCorrectionRejectsMissingDuplicateOrUntrustedZIP() async throws {
        let asset = ["name": "zBox.zip", "browser_download_url": "https://gitee.com/zhidapro/zbox-mac/releases/download/0.3.3/zBox.zip"]
        let json = ["name": "zbox-update.json", "browser_download_url": "https://gitee.com" + attachmentPath]
        for zipAssets in [[], [asset, asset],
                          [["name": "zBox.zip", "browser_download_url": "https://example.com/zBox.zip"]],
                          [["name": "zBox.zip", "browser_download_url": "https://gitee.com/zhidapro/zbox-mac/releases/download/0.3.4/zBox.zip"]]] {
            await assertFailure([(200, try feed(tag: "0.3.3", assets: [json] + zipAssets)), (200, manifest)], requests: 2, containing: "ZIP")
        }
    }
    func testRateLimitedAPIUsesPublicPageAttachment() async throws {
        let session = session([(403, "Rate Limit Exceeded"), (200, page()), (200, manifest)])
        defer { session.invalidateAndCancel() }
        let release = try await ReleaseClient.check(current: "0.3.2", system: "15.0.0", session: session)
        XCTAssertEqual(release?.bytes, 1024)
        XCTAssertEqual(ReleaseURLProtocol.paths, [apiPath, pagePath, attachmentPath])
    }
    func testManifestAcceptsGiteeAttachmentCDN() async throws {
        let session = session([(200, try feed()), (200, manifest)]); defer { session.invalidateAndCancel() }
        ReleaseURLProtocol.responseURLs[attachmentPath] = URL(string: "https://foruda.gitee.com/attach_file/123/zbox-update.json")!
        let release = try await ReleaseClient.check(current: "0.3.2", system: "15.0.0", session: session)
        XCTAssertEqual(release?.version, "0.3.3")
    }
    func testManifestRejectsInsecureOrUnrelatedFinalAddresses() async throws {
        for url in ["http://foruda.gitee.com/zbox-update.json", "https://example.com/zbox-update.json", "https://gitee.com.example.com/zbox-update.json"] {
            let session = session([(200, try feed()), (200, manifest)]); defer { session.invalidateAndCancel() }
            ReleaseURLProtocol.responseURLs[attachmentPath] = URL(string: url)!
            do {
                _ = try await ReleaseClient.check(current: "0.3.2", system: "15.0.0", session: session)
                XCTFail("Expected an invalid final attachment address error")
            } catch { XCTAssertTrue(error.localizedDescription.contains("无效地址")) }
        }
    }
    func testCurrentOlderDraftAndPrereleaseDoNotFetchManifest() async throws {
        for body in [try feed(tag: "0.3.2", assets: []), try feed(tag: "v0.3.1", assets: []), try feed(prerelease: true), try feed(draft: true)] {
            let session = session([(200, body)]); defer { session.invalidateAndCancel() }
            let release = try await ReleaseClient.check(current: "0.3.2", system: "15.0.0", session: session)
            XCTAssertNil(release); XCTAssertEqual(ReleaseURLProtocol.paths, [apiPath])
        }
    }
    func testTagWithoutPrefixAndPlainReleaseDescription() async throws {
        let body = #"{"tag_name":"0.3.3","body":"更新说明","assets":[{"name":"zbox-update.json","browser_download_url":"https://gitee.com/zhidapro/zbox-mac/releases/download/0.3.3/zbox-update.json"}]}"#
        let session = session([(200, body), (200, manifest.replacingOccurrences(of: "/v0.3.3/", with: "/0.3.3/"))]); defer { session.invalidateAndCancel() }
        let release = try await ReleaseClient.check(current: "0.3.2", system: "15.0.0", session: session)
        XCTAssertEqual(release?.version, "0.3.3")
    }
    func testMissingAndDuplicateAttachmentsNeverUseBody() async throws {
        let asset = ["name": "zbox-update.json", "browser_download_url": "https://gitee.com" + attachmentPath]
        for assets in [[], [asset, asset], [["name": "update.json", "browser_download_url": "https://gitee.com" + attachmentPath]]] {
            await assertFailure([(200, try feed(assets: assets))], requests: 1, containing: "zbox-update.json")
        }
        await assertFailure([(200, #"{"tag_name":"v0.3.3","body":"no assets"}"#)], requests: 1, containing: "zbox-update.json")
    }
    func testInvalidAttachmentAddressesAreNotRequested() async throws {
        for address in ["http://gitee.com/file.json", "https://example.com/file.json", "https://user:secret@gitee.com/file.json", "/file.json"] {
            await assertFailure([(200, try feed(assets: [["name": "zbox-update.json", "browser_download_url": address]]))], requests: 1, containing: "附件地址")
        }
    }
    func testAttachmentFailureDoesNotFallBackOrReportNoUpdate() async throws {
        for (status, body, message) in [(404, "Not found", "无法下载"), (403, "Forbidden", "403"), (200, "<html>Sign in</html>", "格式无效"), (200, "", "大小限制"), (200, String(repeating: "a", count: 1024 * 1024 + 1), "大小限制")] {
            await assertFailure([(200, try feed()), (status, body)], requests: 2, containing: message)
        }
        await assertFailure([(200, try feed(tag: "v0.3.4")), (200, manifest)], requests: 2, containing: "不兼容")
    }
    func testBothEndpointsLimitedReportRateLimit() async {
        await assertFailure([(403, "Rate Limit Exceeded"), (429, "Too Many Requests")], requests: 2, containing: "429")
    }
    func testMissingReleaseIsNotAnError() async throws {
        let session = session([(404, "not found")]); defer { session.invalidateAndCancel() }
        let release = try await ReleaseClient.check(current: "0.3.2", system: "15.0.0", session: session)
        XCTAssertNil(release); XCTAssertEqual(ReleaseURLProtocol.paths, [apiPath])
    }
    func testServerFailureFallsBackForCurrentVersionWithoutAttachment() async throws {
        let session = session([(503, "Unavailable"), (200, page(attachments: ""))]); defer { session.invalidateAndCancel() }
        let release = try await ReleaseClient.check(current: "0.3.3", system: "15.0.0", session: session)
        XCTAssertNil(release); XCTAssertEqual(ReleaseURLProtocol.paths, [apiPath, pagePath])
    }
    func testUnrecognizedFallbackPageIsNotReportedAsNoUpdate() async {
        for html in ["<html>Sign in</html>", page(latest: false), page(tag: "invalid"), page() + page()] {
            await assertFailure([(403, "Rate Limit Exceeded"), (200, html)], requests: 2, containing: "正式版本")
        }
    }
    func testPageRequiresAttachmentInDownloadList() async {
        await assertFailure([(403, "Rate Limit Exceeded"), (200, page(attachments: ""))], requests: 2, containing: "zbox-update.json")
    }
    func nestedPage(latest: String, historical: String, historicalFirst: Bool = false) -> String {
        let inner = (historicalFirst ? latest : historical)
            .replacingOccurrences(of: "<html><body>", with: "")
            .replacingOccurrences(of: "</body></html>", with: "")
        let outer = historicalFirst ? historical : latest
        // HTML tidying can nest subsequent releases inside an earlier download list.
        return outer.replacingOccurrences(of: "</div></div></body>", with: inner + "</div></div></body>")
    }
    func testNestedHistoricalReleasesDoNotDuplicateLatestManifest() async throws {
        let old = page(tag: "v0.3.1", latest: false)
            .replacingOccurrences(of: attachmentPath, with: "/zhidapro/zbox-mac/releases/download/v0.3.1/zbox-update.json")
        for historicalFirst in [false, true] {
            let html = nestedPage(latest: page(), historical: old, historicalFirst: historicalFirst)
            let listing = try ReleaseListing.parsePage(Data(html.utf8))
            XCTAssertEqual(listing.assets?.count, 1)
            let session = session([(403, "limited"), (200, html), (200, manifest)])
            defer { session.invalidateAndCancel() }
            let release = try await ReleaseClient.check(current: "0.3.2", system: "15.0.0", session: session)
            XCTAssertEqual(release?.version, "0.3.3")
            XCTAssertEqual(ReleaseURLProtocol.paths, [apiPath, pagePath, attachmentPath])
        }
    }
    func testNestedHistoricalManifestCannotReplaceMissingLatestManifest() async {
        let html = nestedPage(latest: page(attachments: ""), historical: page(tag: "v0.3.1", latest: false))
        await assertFailure([(403, "limited"), (200, html)], requests: 2, containing: "zbox-update.json")
    }
    func testDuplicateManifestsWithinLatestPageStillFail() async {
        let link = "<a href='\(attachmentPath)'>zbox-update.json</a>"
        let html = nestedPage(latest: page(attachments: link + link), historical: page(tag: "v0.3.1", latest: false))
        await assertFailure([(403, "limited"), (200, html)], requests: 2, containing: "zbox-update.json")
    }
    func testOnlyMarkedLatestReleaseIsSelected() throws {
        let html = page(tag: "v9.0.0", latest: false).replacingOccurrences(of: "</body>", with: page() + "</body>")
        let attachment = try ReleaseListing.parsePage(Data(html.utf8)).update(current: "0.3.2")
        XCTAssertEqual(attachment?.version, "0.3.3")
        XCTAssertEqual(attachment?.url.path, attachmentPath)
    }
    func testPageResolvesAbsoluteLinksAndEntities() throws {
        let html = page(attachments: "<a href='https://gitee.com/file.json?a=1&amp;b=2'>&#122;box-update.json</a>")
        let attachment = try ReleaseListing.parsePage(Data(html.utf8)).update(current: "0.3.2")
        XCTAssertEqual(attachment?.url.absoluteString, "https://gitee.com/file.json?a=1&b=2")
    }
}
