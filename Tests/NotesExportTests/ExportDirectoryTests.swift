import XCTest
import Foundation
@testable import NotesExportCore

final class ExportDirectoryTests: XCTestCase {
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
