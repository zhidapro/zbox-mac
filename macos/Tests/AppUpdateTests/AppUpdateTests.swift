import XCTest
@testable import AppUpdates

final class AppUpdateTests: XCTestCase {
    func manifest(version: String = "0.3.1", url: String = "https://gitee.com/zhidapro/zbox-mac/releases/download/v0.3.1/zBox.zip", minimum: String = "15.0.0", platform: String = AppRelease.currentPlatform, sha256: String = String(repeating: "a", count: 64), bytes: Int64 = 1024) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["version": version, "platform": platform, "minimumSystemVersion": minimum, "url": url, "sha256": sha256, "bytes": bytes])
    }
    func testNumericVersionComparison() {
        XCTAssertTrue(AppRelease.newer("0.10.0", than: "0.9.9"))
        XCTAssertFalse(AppRelease.newer("0.3.0", than: "0.3.0"))
        XCTAssertFalse(AppRelease.newer("0.2.9", than: "0.3.0"))
        for version in ["01.0.0", "1.0", "1.0.0-beta", "1.2.3.4", "١.0.0", "1.-1.0"] { XCTAssertNil(AppRelease.components(version)) }
    }
    func testUniversalAndArchitectureSpecificReleases() throws {
        XCTAssertEqual(try AppRelease.parse(manifest(), version: "0.3.1", system: "15.0.0").platform, AppRelease.currentPlatform)
        for system in ["15.0.0", "15.7.0", "26.0.0", "26.7.1"] {
            XCTAssertEqual(try AppRelease.parse(manifest(platform: "macos-universal"), version: "0.3.1", system: system).platform, "macos-universal")
        }
        let other = AppRelease.currentPlatform == "macos-arm64" ? "macos-x86_64" : "macos-arm64"
        for platform in [other, "windows-x86_64", "macos"] {
            XCTAssertThrowsError(try AppRelease.parse(manifest(platform: platform), version: "0.3.1", system: "15.0.0"))
        }
        XCTAssertThrowsError(try AppRelease.parse(manifest(platform: "macos-universal"), version: "0.3.1", system: "14.7.0"))
    }
    func testManifestMustMatchReleaseVersionAndSystem() throws {
        XCTAssertEqual(try AppRelease.parse(manifest(), version: "0.3.1", system: "15.0.0").version, "0.3.1")
        XCTAssertThrowsError(try AppRelease.parse(manifest(), version: "0.3.2", system: "15.0.0"))
        XCTAssertThrowsError(try AppRelease.parse(manifest(version: "01.0.0"), version: "01.0.0", system: "15.0.0"))
        for minimum in ["16.0.0", "15.0", "invalid"] {
            XCTAssertThrowsError(try AppRelease.parse(manifest(minimum: minimum), version: "0.3.1", system: "15.0.0"))
        }
    }
    func testManifestRequiresValidDownloadMetadata() throws {
        for url in ["http://gitee.com/app.zip", "https://user:secret@gitee.com/app.zip", "https://gitee.com/app.dmg"] {
            XCTAssertThrowsError(try AppRelease.parse(manifest(url: url), version: "0.3.1", system: "15.0.0"))
        }
        for digest in ["", "invalid", String(repeating: "g", count: 64)] {
            XCTAssertThrowsError(try AppRelease.parse(manifest(sha256: digest), version: "0.3.1", system: "15.0.0"))
        }
        for bytes: Int64 in [0, -1, 512 * 1024 * 1024 + 1] {
            XCTAssertThrowsError(try AppRelease.parse(manifest(bytes: bytes), version: "0.3.1", system: "15.0.0"))
        }
    }
    func testManifestRejectsMissingFieldsAndMarkdown() throws {
        let json = String(decoding: try manifest(), as: UTF8.self)
        for value in ["{}", "<html>Sign in</html>", "```zbox-update\n\(json)\n```"] {
            XCTAssertThrowsError(try AppRelease.parse(Data(value.utf8), version: "0.3.1", system: "15.0.0"))
        }
    }
}
