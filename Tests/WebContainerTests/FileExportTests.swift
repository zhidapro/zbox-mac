import XCTest
@testable import WebContainer

final class FileExportTests: XCTestCase {
    func testDefaultExportDirectories() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for (id, path) in [("official.image-workbench", "ZBox/image"), ("official.json", "ZBox/file"), ("official.sql", "ZBox/file")] {
            XCTAssertEqual(FileExport.defaultDirectory(for: id).resolve().path, home.appendingPathComponent(path).path)
        }
    }

    func testExportPreservesExistingFilesAndRejectsUnsafeNames() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("photo.jpg")
        try Data("original".utf8).write(to: original)
        XCTAssertEqual(try FileExport.write(Data("new".utf8), name: "photo.jpg", directory: root), "photo-1.jpg")
        XCTAssertEqual(try Data(contentsOf: original), Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("photo-1.jpg")), Data("new".utf8))
        let target = root.appendingPathComponent("target.txt")
        try Data("protected".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.txt"), withDestinationURL: target)
        XCTAssertEqual(try FileExport.write(Data("replacement".utf8), name: "link.txt", directory: root), "link-1.txt")
        XCTAssertEqual(try Data(contentsOf: target), Data("protected".utf8))
        for name in ["../photo.jpg", ".", "a/b", "a\\b", "x:y"] {
            XCTAssertThrowsError(try FileExport.write(Data(), name: name, directory: root))
        }
    }
}

extension FileExportTests {
    func testInterruptedTemporaryFileIsRecoveredWithoutTouchingOtherFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = ExportJournal(root: root.appendingPathComponent("business"))
        let temp = root.appendingPathComponent(".zbox-export-" + UUID().uuidString)
        let original = root.appendingPathComponent("original.jpg")
        try Data("partial".utf8).write(to: temp); try Data("safe".utf8).write(to: original)
        try journal.record(temp); journal.cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path))
        XCTAssertEqual(try Data(contentsOf: original), Data("safe".utf8))
        XCTAssertThrowsError(try journal.record(original))
        let result = try FileExport.write(Data("result".utf8), name: "out.jpg", directory: root, journal: journal)
        XCTAssertEqual(result, "out.jpg")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("business/export-journal.json").path))
    }
}

extension FileExportTests {
    func testJournalRejectsTraversalPaths() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let name = ".zbox-export-" + UUID().uuidString
        let victim = root.appendingPathComponent(name)
        try Data("keep".utf8).write(to: victim)
        let journalFile = root.appendingPathComponent("export-journal.json")
        try JSONEncoder().encode([root.path + "/child/../" + name]).write(to: journalFile)
        let journal = ExportJournal(root: root)
        journal.cleanup()
        XCTAssertEqual(try Data(contentsOf: victim), Data("keep".utf8))
        XCTAssertThrowsError(try journal.record(root.appendingPathComponent(".zbox-export-" + UUID().uuidString)))
    }

    func testExportWithPrivateTemporaryDirectoryPath() throws {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = ExportJournal(root: root.appendingPathComponent("business"))
        XCTAssertEqual(try FileExport.write(Data("result".utf8), name: "out.jpg", directory: root, journal: journal), "out.jpg")
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("out.jpg")), Data("result".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("business/export-journal.json").path))
    }
}
