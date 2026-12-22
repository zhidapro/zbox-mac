import XCTest
import Foundation
@testable import NotesExportCore

final class ExportDirectoryTests: XCTestCase {
    func testRepeatedNamesUseCleanedBaseAndRespectExistingFilesInEachDirectory() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: parent) }
        let export = try ExportDirectory(parent: parent)
        for index in 1...3 {
            let components = try export.folder(id: String(index), name: "周报")
            XCTAssertEqual(components, [index == 1 ? "周报" : "周报 (\(index))"])
        }
        let base = String(repeating: "猫", count: 60)
        func write(_ suffix: String, folder: String = "1", ext: String = "md") throws -> String {
            try export.write(Data(suffix.utf8), title: base + suffix, fileExtension: ext, folderID: folder)
        }
        XCTAssertEqual(try write("a"), base + ".md")
        XCTAssertEqual(try write("b"), base + " (2).md")
        let existing = export.url.appendingPathComponent("周报").appendingPathComponent(base + " (3).md")
        try Data("existing".utf8).write(to: existing)
        XCTAssertEqual(try write("c"), base + " (4).md")
        XCTAssertEqual(try write("d"), base + " (5).md")
        XCTAssertEqual(try write("d", folder: "2"), base + ".md")
        XCTAssertEqual(try write("d", ext: "html"), base + ".html")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing")
    }

    func testConcurrentSameNameWritesPublishEveryPayloadOnce() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: parent) }
        let export = try ExportDirectory(parent: parent)
        DispatchQueue.concurrentPerform(iterations: 24) { index in
            do { try export.write(Data(String(index).utf8), title: "周报", fileExtension: "md") }
            catch { XCTFail("Write failed: \(error)") }
        }
        let urls = try FileManager.default.contentsOfDirectory(at: export.url, includingPropertiesForKeys: nil)
        XCTAssertEqual(urls.count, 24)
        XCTAssertEqual(Set(try urls.map { try String(contentsOf: $0, encoding: .utf8) }), Set((0..<24).map(String.init)))
    }

    func testRepeatedNameExportLatency() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ZBOX_NOTES_BENCHMARK"] == "1")
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: parent) }
        for count in [100, 500, 1000] {
            for repeated in [false, true] {
                var samples = [Double]()
                for _ in 0..<3 {
                    let start = ProcessInfo.processInfo.systemUptime
                    let export = try ExportDirectory(parent: parent)
                    for index in 0..<count {
                        let title = repeated ? "周报" : "周报\(index)"
                        let result = try export.write(Data("本周例会".utf8), title: title, fileExtension: "md")
                        XCTAssertEqual(result, repeated && index > 0 ? "周报 (\(index + 1)).md" : title + ".md")
                    }
                    samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                }
                print("NOTES_PERF count=\(count) repeated=\(repeated) medianMS=\(samples.sorted()[1])")
            }
        }
    }

    func testSeparatesSameNamesAndNeverOverwrites() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: parent) }
        let export = try ExportDirectory(parent: parent, date: Date(timeIntervalSince1970: 0))
        let other = try ExportDirectory(parent: parent, date: Date(timeIntervalSince1970: 0))
        XCTAssertNotEqual(export.url, other.url)
        try export.folder(id: "first", name: "同名")
        try export.folder(id: "second", name: "同名")
        let first = try export.write(Data("first".utf8), title: "../note", fileExtension: "md", folderID: "first")
        let second = try export.write(Data("second".utf8), title: "../note", fileExtension: "md", folderID: "first")
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(first.contains("/"))
        let folders = try FileManager.default.contentsOfDirectory(atPath: export.url.path)
        XCTAssertEqual(folders.count, 2)
        let output = export.url.appendingPathComponent("同名").appendingPathComponent(first)
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "first")
        XCTAssertThrowsError(try export.write(Data(), title: "x", fileExtension: "../bad"))
    }
    func testRejectsSymlinkParentAndTruncatesUnicodeAtCharacterBoundaries() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: parent) }
        let alias = parent.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: parent)
        XCTAssertThrowsError(try ExportDirectory(parent: alias))
        let name = ExportDirectory.clean(String(repeating: "猫", count: 200))
        XCTAssertLessThanOrEqual(name.utf8.count, 180)
        XCTAssertEqual(ExportDirectory.clean(".."), "未命名")
    }
}
