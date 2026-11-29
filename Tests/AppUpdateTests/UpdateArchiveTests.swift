import XCTest
import CryptoKit
import ZIPFoundation
@testable import AppUpdates

final class UpdateArchiveTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func release(_ file: URL, version: String = "0.3.1", digest: String? = nil) throws -> AppRelease {
        let data = try Data(contentsOf: file)
        return AppRelease(version: version, platform: "macos-arm64", minimumSystemVersion: "15.0.0", url: URL(string: "https://gitee.com/update.zip")!, sha256: digest ?? SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), bytes: Int64(data.count))
    }
    func testUnsafeArchivesRejectedBeforeExtraction() throws {
        for (path, type) in [("../escape", Entry.EntryType.file), ("zBox.app/../../escape", .file), ("/tmp/escape", .file), ("other.app/file", .file), ("zBox.app/link", .symlink)] {
            let file = root.appendingPathComponent(UUID().uuidString + ".zip")
            let zip = try Archive(url: file, accessMode: .create)
            let data = Data("payload".utf8)
            try zip.addEntry(with: path, type: type, uncompressedSize: Int64(data.count)) { position, count in data.subdata(in: Int(position)..<(Int(position) + count)) }
            XCTAssertThrowsError(try UpdateArchive.prepare(file: file, release: release(file), directory: root.appendingPathComponent("unpacked"), currentApp: root))
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("unpacked").path))
        }
    }
    func testSignedBundleValidationAndChecksumFailure() throws {
        let app = root.appendingPathComponent("zBox.app"), contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "com.zbox.test.fixture", "CFBundleName": "zBox", "CFBundleExecutable": "Fixture", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "0.3.1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: contents.appendingPathComponent("MacOS/Fixture").path)
        _ = try UpdateArchive.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        let zip = root.appendingPathComponent("update.zip")
        _ = try UpdateArchive.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", "--zlibCompressionLevel", "9", app.path, zip.path])
        let candidate = try UpdateArchive.prepare(file: zip, release: release(zip), directory: root.appendingPathComponent("valid"), currentApp: app)
        XCTAssertEqual(Bundle(url: candidate)?.bundleIdentifier, "com.zbox.test.fixture")
        XCTAssertThrowsError(try UpdateArchive.prepare(file: zip, release: release(zip, digest: String(repeating: "0", count: 64)), directory: root.appendingPathComponent("bad-hash"), currentApp: app))
        XCTAssertThrowsError(try UpdateArchive.prepare(file: zip, release: release(zip, version: "0.3.2"), directory: root.appendingPathComponent("bad-version"), currentApp: app))
    }
}
