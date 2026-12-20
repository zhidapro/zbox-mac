import Foundation
import XCTest
@testable import NetworkAssistantCore

final class CatalogTests: XCTestCase {
    private func catalog() throws -> NetworkCatalog {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try NetworkCatalog(data: Data(contentsOf: root.appendingPathComponent("Sources/NetworkAssistantPlugin/Resources/sites.json")))
    }

    func testApprovedSitesAndTargets() throws {
        let catalog = try catalog()
        XCTAssertEqual(catalog.sites.count, 100)
        XCTAssertEqual(catalog.sites.filter { $0.g == "国内" }.count, 42)
        XCTAssertEqual(Dictionary(grouping: catalog.sites, by: \.type).mapValues(\.count),
                       ["搜索引擎": 12, "社交社区": 24, "影音娱乐": 24, "AI": 24, "综合": 8, "开发资源": 8])
        let domains = Set(catalog.sites.map(\.domain))
        let timingOnly = Set(catalog.timingOnlyIDs)
        XCTAssertLessThanOrEqual(timingOnly.count, 65)
        for site in catalog.sites {
            if ["www.youtube.com", "gemini.google.com", "www.facebook.com"].contains(site.domain) {
                XCTAssertTrue(timingOnly.contains(site.id))
            }
            if ["x.com", "api.bilibili.com", "www.163.com", "www.producthunt.com",
                "chat.deepseek.com", "dns-detect.alicdn.com", "perfops.byte-test.com", "www.sogou.com",
                "www.zhihu.com", "www.doubao.com", "v.qq.com", "www.kuaishou.com", "chatglm.cn",
                "jimeng.jianying.com"].contains(site.domain) {
                XCTAssertFalse(timingOnly.contains(site.id))
            }
        }
        XCTAssertTrue(domains.isSuperset(of: ["dns-detect.alicdn.com", "perfops.byte-test.com"]))
        XCTAssertTrue(["www.youtube.com", "www.pinterest.com", "www.producthunt.com", "www.reddit.com",
                       "gemini.google.com", "www.facebook.com", "x.com", "cdn.jsdelivr.net"].allSatisfy(domains.contains))
        let jobs = try catalog.jobs(page: .split, ids: catalog.sites.map(\.id))
        for (job, site) in zip(jobs, catalog.sites) {
            guard case .website(let host) = job.target else { return XCTFail("Expected a website") }
            XCTAssertEqual(host, site.domain)
        }
        let links = NetworkCatalog.connectivity
        XCTAssertEqual(links.count, 8)
        XCTAssertEqual(links[5].name, "X/Twitter")
        XCTAssertEqual(links[5].english, "X/Twitter")
        guard case .connectivity("x.com") = try catalog.jobs(page: .home, ids: ["l5"]).first?.target else {
            return XCTFail("X/Twitter must check x.com")
        }
    }

    func testRejectEmptyDuplicateCrossPageAndArbitraryRequests() throws {
        let catalog = try catalog()
        XCTAssertEqual(try catalog.jobs(page: .home, ids: ["v4", "local"]).map(\.target), [.ipv4, .local])
        XCTAssertThrowsError(try catalog.jobs(page: .home, ids: ["v6"]))
        XCTAssertThrowsError(try catalog.jobs(page: .split, ids: ["local"]))
        for ids in [[], ["r0", "r0"], ["r0", "v4"], ["https://example.com"], ["r100"]] {
            XCTAssertThrowsError(try catalog.jobs(page: .split, ids: ids))
        }
        XCTAssertThrowsError(try catalog.jobs(page: .home, ids: ["r2"]))
        XCTAssertThrowsError(try NetworkCatalog(data: Data("[]".utf8)))
    }

    func testPreferencesAreOptIn() {
        let settings = NetworkPreferences([:])
        XCTAssertFalse(settings.autoCheck)
        XCTAssertFalse(settings.hideIP)
        XCTAssertEqual(settings.timeout, 5)
        XCTAssertEqual(NetworkPreferences(["timeout": "999"]).timeout, 5)
        XCTAssertEqual(NetworkPreferences(["timeout": "15"]).timeout, 15)
        XCTAssertTrue(NetworkPreferences(["autoCheck": "true", "hideIP": "true"]).autoCheck)
    }

    @MainActor func testPartialFailureDoesNotStopBatch() async throws {
        let jobs = try catalog().jobs(page: .split, ids: (0..<24).map { "r\($0)" })
        var received = [String: ProbeResult]()
        let meter = Meter()
        await ProbeBatch.run(jobs, probe: { job in
            await meter.begin()
            try await Task.sleep(nanoseconds: 10_000_000)
            await meter.end()
            if job.id == "r2" { throw URLError(.badServerResponse) }
            return ProbeResult(ms: 14)
        }, onResult: { received[$0] = $1 })
        let peak = await meter.peak
        XCTAssertLessThanOrEqual(peak, ProbeBatch.parallelism)
        XCTAssertEqual(received.count, jobs.count)
        XCTAssertEqual(received["r2"]?.error, "failed")
        XCTAssertEqual(received["r23"]?.ms, 14)
    }

    @MainActor func testCancelDiscardsLateResults() async throws {
        let jobs = try catalog().jobs(page: .split, ids: ["r0", "r3"])
        let running = Task {
            await ProbeBatch.run(jobs, probe: { _ in
                try await Task.sleep(nanoseconds: 1_000_000_000)
                return ProbeResult(ms: 1)
            }, onResult: { _, _ in XCTFail("Result after cancel") })
        }
        running.cancel()
        await running.value
    }

    private actor Meter {
        var active = 0, peak = 0
        func begin() { active += 1; peak = max(active, peak) }
        func end() { active -= 1 }
    }
}
