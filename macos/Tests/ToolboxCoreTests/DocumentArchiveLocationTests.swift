import Foundation
import XCTest
@testable import ToolboxCore

final class DocumentArchiveLocationTests: XCTestCase {
    func testMovedArchiveCanBeReattachedWithoutCreatingAnEmptyLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let one = root.appendingPathComponent("one"), two = root.appendingPathComponent("two")
        for directory in [one, two] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        let location = try DocumentArchiveLocation(configurationRoot: root.appendingPathComponent("settings"), archiveName: "archive")
        let original = try location.select(parent: one, migrate: true), id = UUID().uuidString.lowercased()
        _ = try DocumentArchive(root: original).commit(document: id, title: "文章", files: ["draft.md": Data("原文".utf8), "images/pic.png": Data([1, 2, 3])])
        let moved = two.appendingPathComponent("archive")
        try FileManager.default.moveItem(at: original, to: moved)
        XCTAssertEqual(try location.select(parent: two, migrate: true).resolvingSymlinksInPath(), moved.resolvingSymlinksInPath())
        XCTAssertEqual(try DocumentArchive(root: moved).list().map(\.id), [id])
        XCTAssertEqual(try DocumentArchive(root: moved).read(document: id, path: "images/pic.png"), Data([1, 2, 3]))
        XCTAssertEqual(try location.selectedParent().resolvingSymlinksInPath(), two.resolvingSymlinksInPath())
    }
    func testMissingSelectedArchiveDoesNotCreateOrSwitchToEmptyLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let one = root.appendingPathComponent("one"), two = root.appendingPathComponent("two")
        for directory in [one, two] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        let location = try DocumentArchiveLocation(configurationRoot: root.appendingPathComponent("settings"), archiveName: "archive")
        let original = try location.select(parent: one, migrate: true)
        try FileManager.default.removeItem(at: original)
        XCTAssertThrowsError(try location.select(parent: two, migrate: true)) { XCTAssertEqual($0 as? DocumentArchiveLocation.LocationError, .archiveMissing) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: two.appendingPathComponent("archive").path))
        XCTAssertEqual(try location.selectedParent().resolvingSymlinksInPath(), one.resolvingSymlinksInPath())
    }

    func testMissingInitializedDefaultCannotBeMigratedToAnEmptyLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaultParent = root.appendingPathComponent("zBox"), destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let location = try DocumentArchiveLocation(configurationRoot: root.appendingPathComponent("settings"), archiveName: "archive", defaultParent: defaultParent)
        _ = try location.selectedParent()
        try location.markArchiveInitialized()
        XCTAssertThrowsError(try location.select(parent: destination, migrate: true)) { XCTAssertEqual($0 as? DocumentArchiveLocation.LocationError, .archiveMissing) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("archive").path))
    }
    func testDefaultLocationMigratesArticlesWithoutRemovingSource() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaultParent = root.appendingPathComponent("zBox"), destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let location = try DocumentArchiveLocation(configurationRoot: root.appendingPathComponent("settings"), archiveName: "zBox-articles", defaultParent: defaultParent)
        XCTAssertEqual(try location.selectedParent(), defaultParent)
        let original = DocumentArchive(root: defaultParent.appendingPathComponent("zBox-articles")), id = UUID().uuidString.lowercased()
        _ = try original.commit(document: id, title: "文章", files: ["draft.md": Data("原文".utf8), "images/image.png": Data([0, 1, 2])])
        let migrated = try location.select(parent: destination, migrate: true)
        XCTAssertEqual(try DocumentArchive(root: migrated).list().map(\.id), [id])
        XCTAssertEqual(try DocumentArchive(root: migrated).read(document: id, path: "images/image.png"), Data([0, 1, 2]))
        XCTAssertEqual(try original.read(document: id, path: "draft.md"), Data("原文".utf8))
        XCTAssertEqual(try location.selectedParent().resolvingSymlinksInPath(), destination.resolvingSymlinksInPath())
    }

    func testDefaultMigrationDoesNotOverwriteAnExistingArchive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("default"), destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let location = try DocumentArchiveLocation(configurationRoot: root.appendingPathComponent("settings"), archiveName: "archive", defaultParent: source)
        let old = DocumentArchive(root: try location.selectedParent().appendingPathComponent("archive"))
        let id = UUID().uuidString.lowercased()
        _ = try old.commit(document: id, title: "保留", files: ["draft.md": Data("原稿".utf8)])
        try DocumentArchive(root: destination.appendingPathComponent("archive")).prepare()
        XCTAssertThrowsError(try location.select(parent: destination, migrate: true))
        XCTAssertEqual(try location.selectedParent(), source)
        XCTAssertEqual(try old.read(document: id, path: "draft.md"), Data("原稿".utf8))
    }
    func testSelectionMigrationAndIndependentOldCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let one = root.appendingPathComponent("one"), two = root.appendingPathComponent("two")
        for folder in [one, two] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let location = try DocumentArchiveLocation(configurationRoot: root.appendingPathComponent("settings"), archiveName: "zBox-articles")
        let old = try location.select(parent: one, migrate: true), id = UUID().uuidString.lowercased()
        let store = DocumentArchive(root: old)
        _ = try store.commit(document: id, title: "标题", files: ["original/file.md": Data("原稿".utf8), "images/pic.png": Data([0,1,2])])
        let new = try location.select(parent: two, migrate: true)
        XCTAssertEqual(try location.selectedParent().resolvingSymlinksInPath(), two.resolvingSymlinksInPath())
        XCTAssertEqual(try DocumentArchive(root: new).read(document: id, path: "images/pic.png"), Data([0,1,2]))
        XCTAssertEqual(try store.read(document: id, path: "original/file.md"), Data("原稿".utf8))
    }
    func testCollisionAndUnsafeEntryKeepOldSelection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let one = root.appendingPathComponent("one"), two = root.appendingPathComponent("two")
        for folder in [one, two] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let location = try DocumentArchiveLocation(configurationRoot: root.appendingPathComponent("settings"), archiveName: "archive")
        let old = try location.select(parent: one, migrate: false)
        try DocumentArchive(root: old).prepare()
        try FileManager.default.createDirectory(at: two.appendingPathComponent("archive"), withIntermediateDirectories: false)
        XCTAssertThrowsError(try location.select(parent: two, migrate: true))
        XCTAssertEqual(try location.selectedParent().resolvingSymlinksInPath(), one.resolvingSymlinksInPath())
        try FileManager.default.removeItem(at: two.appendingPathComponent("archive"))
        try FileManager.default.createSymbolicLink(at: old.appendingPathComponent("link"), withDestinationURL: root)
        XCTAssertThrowsError(try location.select(parent: two, migrate: true))
        XCTAssertEqual(try location.selectedParent().resolvingSymlinksInPath(), one.resolvingSymlinksInPath())
        XCTAssertFalse(FileManager.default.fileExists(atPath: two.appendingPathComponent("archive").path))
    }
}
