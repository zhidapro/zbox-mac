import XCTest
import Foundation
@testable import NotesExportCore

final class NotesMediaTests: XCTestCase {
    func testFindsExactFileRejectsAmbiguityAndSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let mediaID = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"
        let dir = root.appendingPathComponent("Accounts/LocalAccount/Media/\(mediaID)/1_generation")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let metadata = AttachmentMetadata(identifier: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA", mediaIdentifier: mediaID, fileName: "sample.pdf")
        try Data("sample".utf8).write(to: dir.appendingPathComponent("sample.pdf"))
        XCTAssertEqual(try NotesMedia.open(container: root, metadata: metadata).read(), Data("sample".utf8))
        let opened = try NotesMedia.open(container: root, metadata: metadata)
        var changed = false
        XCTAssertThrowsError(try opened.read(shouldCancel: {
            if !changed {
                changed = true
                try? Data("changed contents".utf8).write(to: dir.appendingPathComponent("sample.pdf"))
            }
            return false
        })) { XCTAssertEqual($0 as? NotesMediaError, .changed) }
        try Data("sample".utf8).write(to: dir.appendingPathComponent("sample.pdf"))
        XCTAssertThrowsError(try NotesMedia.open(container: root, metadata: metadata).read(shouldCancel: { true })) { XCTAssertEqual($0 as? NotesMediaError, .interrupted) }
        XCTAssertThrowsError(try NotesMedia.open(container: root, metadata: metadata).read(maximumBytes: 3)) { XCTAssertEqual($0 as? NotesMediaError, .tooLarge) }
        let other = dir.deletingLastPathComponent().appendingPathComponent("2_generation")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: other.appendingPathComponent("sample.pdf"), withDestinationURL: dir.appendingPathComponent("sample.pdf"))
        XCTAssertEqual(try NotesMedia.open(container: root, metadata: metadata).read(), Data("sample".utf8))
        try FileManager.default.removeItem(at: other.appendingPathComponent("sample.pdf"))
        try Data("different".utf8).write(to: other.appendingPathComponent("sample.pdf"))
        XCTAssertThrowsError(try NotesMedia.open(container: root, metadata: metadata)) { XCTAssertEqual($0 as? NotesMediaError, .ambiguous) }
    }
}
