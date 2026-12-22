import XCTest
@testable import ToolboxCore

final class OutputDirectoryTests: XCTestCase {
    func testDefaultsAndCustomDirectories() {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ZBox")
        for kind in OutputDirectory.allCases {
            XCTAssertEqual(kind.resolve().path, root.appendingPathComponent(kind.rawValue).path)
            for invalid in ["", "relative/path"] {
                XCTAssertEqual(kind.resolve(invalid), kind.resolve())
            }
            for custom in ["/Volumes/外置磁盘/我的文件", "/Users/example/Movies/zBox", "/tmp/zBox/video"] {
                XCTAssertEqual(kind.resolve(custom).path, custom)
            }
        }
    }

    func testRememberedDefaultUsesNewSpellingOnlyOnCaseInsensitiveVolumes() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let sensitive = try home.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames
        for kind in OutputDirectory.allCases {
            let old = home.appendingPathComponent("zBox/" + kind.rawValue).path
            XCTAssertEqual(kind.resolve(old).path, sensitive == false ? kind.resolve().path : old)
        }
    }

    func testLegacyFolderKeepsFilesAndManagedStores() throws {
        let fm = FileManager.default
        let base = ProcessInfo.processInfo.environment["ZBOX_CASE_SENSITIVE_TMP"].map { URL(fileURLWithPath: $0) } ?? fm.temporaryDirectory
        let home = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        let legacy = home.appendingPathComponent("zBox", isDirectory: true)
        let current = OutputDirectory.root(in: home)
        let store = "backgrounds/official.screenshot"
        try fm.createDirectory(at: legacy.appendingPathComponent(store), withIntermediateDirectories: true)
        try Data("original".utf8).write(to: legacy.appendingPathComponent("keep"))
        let separate = !fm.fileExists(atPath: current.path)
        OutputDirectory.normalizeRootName(in: home)
        OutputDirectory.normalizeRootName(in: home)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.path), [separate ? "zBox" : "ZBox"])
        let original = OutputDirectory.root(in: home, preserving: [store])
        XCTAssertEqual(original.path, (separate ? legacy : current).path)
        XCTAssertEqual(try Data(contentsOf: original.appendingPathComponent("keep")), Data("original".utf8))
        if separate {
            try fm.createDirectory(at: current.appendingPathComponent(store), withIntermediateDirectories: true)
            OutputDirectory.normalizeRootName(in: home)
            XCTAssertEqual(OutputDirectory.root(in: home, preserving: [store]), current)
            XCTAssertFalse(fm.fileExists(atPath: current.appendingPathComponent("keep").path))
            XCTAssertTrue(fm.fileExists(atPath: legacy.appendingPathComponent("keep").path))
        }
    }

    func testNormalizationLeavesUnrelatedDirectoriesAndSymlinksAlone() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let legacy = home.appendingPathComponent("zBox")
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        OutputDirectory.normalizeRootName(in: home)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.path), ["zBox"])
        let target = home.appendingPathComponent("target")
        try fm.moveItem(at: legacy, to: target)
        try fm.createDirectory(at: target.appendingPathComponent("video"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: legacy, withDestinationURL: target)
        OutputDirectory.normalizeRootName(in: home)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.path).sorted(), ["target", "zBox"])
    }

    func testPrepareCreatesNestedDirectoriesAndReportsFailure() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("中文目录/image")
        XCTAssertEqual(try OutputDirectory.image.prepare(folder.path).path, folder.path)
        let output = folder.appendingPathComponent("existing.txt")
        try Data("keep".utf8).write(to: output)
        _ = try OutputDirectory.image.prepare(folder.path)
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "keep")
        XCTAssertThrowsError(try OutputDirectory.file.prepare(output.appendingPathComponent("child").path))
    }

    func testRecordingRoutesByFormatAndPreservesCustomChoice() {
        for format in ["mp4", "mov", "gif", "invalid"] {
            let expected = format == "gif" ? OutputDirectory.image : .video
            XCTAssertEqual(RecordingSettings(["format": format]).saveDirectory, expected.resolve())
            XCTAssertEqual(RecordingSettings(["format": format, "saveDirectory": "/tmp/custom"]).saveDirectory.path, "/tmp/custom")
        }
    }
}
