import XCTest
@testable import ToolboxCore

final class OutputDirectoryTests: XCTestCase {
    func testDefaultsAndCustomDirectories() {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("zBox")
        for kind in OutputDirectory.allCases {
            XCTAssertEqual(kind.resolve().path, root.appendingPathComponent(kind.rawValue).path)
            for invalid in ["", "relative/path"] {
                XCTAssertEqual(kind.resolve(invalid), kind.resolve())
            }
            // Explicit paths (including a previously used default) remain user choices.
            for custom in ["/Volumes/外置磁盘/我的文件", "/Users/example/Movies/zBox"] {
                XCTAssertEqual(kind.resolve(custom).path, custom)
            }
        }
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
