import Foundation
import XCTest
@testable import ToolboxCore

final class DocumentArchiveTests: XCTestCase {
    func testMoreThanTwentyArticlesRemainAccessible() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentArchive(root: root)
        var ids: [String] = []
        for index in 0..<25 {
            let id = UUID().uuidString.lowercased()
            ids.append(id)
            _ = try store.commit(document: id, title: "文章 \(index)", files: ["draft.md": Data("内容 \(index)".utf8)])
        }
        XCTAssertEqual(try store.list().count, 25)
        for (index, id) in ids.enumerated() {
            XCTAssertEqual(try store.read(document: id, path: "draft.md"), Data("内容 \(index)".utf8))
        }
    }

    func testRevisionsRetainOriginalAndImages() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentArchive(root: root), id = UUID().uuidString.lowercased()
        let first = try store.commit(document: id, title: "文章", files: ["original/source.md": Data("原稿".utf8), "images/原图.png": Data([0, 1, 2]), "draft.md": Data("初稿".utf8)])
        let second = try store.commit(document: id, title: "文章", files: ["original/source.md": Data("原稿".utf8), "images/原图.png": Data([0, 1, 2]), "draft.md": Data("修改".utf8), "formatted.html": Data("<p>修改</p>".utf8)])
        XCTAssertEqual(try store.list(), [second])
        XCTAssertEqual(Set(try store.revisions(document: id).map(\.revision)), Set([first.revision, second.revision]))
        try store.rename(document: id, title: "新标题")
        XCTAssertEqual(try store.list().first?.title, "新标题")
        XCTAssertEqual(try store.read(document: id, path: "draft.md"), Data("修改".utf8))
        XCTAssertEqual(try store.read(document: id, revision: first.revision, path: "draft.md"), Data("初稿".utf8))
        XCTAssertEqual(try store.read(document: id, path: "original/source.md"), Data("原稿".utf8))
        XCTAssertEqual(try store.read(document: id, path: "images/原图.png"), Data([0, 1, 2]))
    }

    func testRestoreAndDeleteDoNotTouchOtherDocumentsOrOriginalFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let original = root.appendingPathComponent("original.md")
        try Data("用户原文件".utf8).write(to: original)
        let store = DocumentArchive(root: root.appendingPathComponent("archive"))
        let a = UUID().uuidString.lowercased(), b = UUID().uuidString.lowercased()
        let first = try store.commit(document: a, title: "文章 A", files: ["draft.md": Data("第一版".utf8)])
        _ = try store.commit(document: a, title: "文章 A", files: ["draft.md": Data("第二版".utf8)])
        _ = try store.commit(document: b, title: "文章 B", files: ["draft.md": Data("另一篇".utf8)])
        try store.restore(document: a, revision: first.revision)
        XCTAssertEqual(try store.read(document: a, path: "draft.md"), Data("第一版".utf8))
        try store.remove(document: a)
        XCTAssertEqual(try store.list().map(\.id), [b])
        XCTAssertEqual(try Data(contentsOf: original), Data("用户原文件".utf8))
    }

    func testAutoDraftReplacesPriorDraftButKeepsPublishedVersions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentArchive(root: root), id = UUID().uuidString.lowercased()
        let saved = try store.commit(document: id, title: "文章", files: ["draft.md": Data("已发布".utf8)])
        let firstDraft = try store.commit(document: id, title: "文章", files: ["draft.md": Data("草稿一".utf8)], draft: true)
        _ = try store.commit(document: id, title: "文章", files: ["draft.md": Data("草稿二".utf8)], draft: true)
        XCTAssertEqual(try store.revisions(document: id).map(\.revision), [saved.revision])
        XCTAssertThrowsError(try store.read(document: id, revision: firstDraft.revision, path: "draft.md"))
        XCTAssertEqual(try store.read(document: id, path: "draft.md"), Data("草稿二".utf8))
        XCTAssertEqual(try store.read(document: id, revision: saved.revision, path: "draft.md"), Data("已发布".utf8))
    }

    func testReusedResourcesMakeIndependentCompleteRevisions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentArchive(root: root), id = UUID().uuidString
        let path = "images/photo.png", image = Data([1, 2, 3])
        let first = try store.commit(document: id, title: "Draft", files: ["draft.md": Data([1]), path: image, "removed": Data()])
        let second = try store.commit(document: id, title: "Draft", files: ["draft.md": Data([2])], draft: true, baseRevision: first.revision, retaining: [path])
        XCTAssertEqual(try store.read(document: id, path: path), image)
        XCTAssertThrowsError(try store.read(document: id, path: "removed"))
        let previousFile = root.appendingPathComponent("documents/\(id)/revisions/\(first.revision)/\(path)")
        let handle = try FileHandle(forWritingTo: previousFile)
        try handle.write(contentsOf: Data([9]))
        try handle.close()
        XCTAssertEqual(try store.read(document: id, path: path), image)
        for (base, retained) in [(first.revision, [path]), (second.revision, ["absent"]), (second.revision, ["draft.md"]), (second.revision, ["../other"]), (second.revision, [path, path])] {
            XCTAssertThrowsError(try store.commit(document: id, title: "Invalid", files: ["draft.md": Data([3])], draft: true, baseRevision: base, retaining: retained))
            XCTAssertEqual(try store.list(), [second])
        }
        let rejected = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("documents/\(id)/revisions").path)
        XCTAssertEqual(Set(rejected), [first.revision, second.revision])
        let final = try store.commit(document: id, title: "Updated", files: ["draft.md": Data([3])], draft: true, baseRevision: second.revision, retaining: [path])
        XCTAssertEqual(try store.list(), [final])
        XCTAssertThrowsError(try store.read(document: id, revision: second.revision, path: path))
        XCTAssertEqual(try store.read(document: id, path: path), image)
    }

    func testOnlyOneConcurrentCommitCanUseCurrentRevision() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentArchive(root: root), id = UUID().uuidString
        let first = try store.commit(document: id, title: "Draft", files: ["original": Data([1])], draft: true)
        let lock = NSLock()
        var outcomes: [Result<DocumentArchive.Document, Error>] = []
        DispatchQueue.concurrentPerform(iterations: 4) { index in
            let result = Result { try store.commit(document: id, title: "Draft", files: ["draft.md": Data([UInt8(index)])], draft: true, baseRevision: first.revision, retaining: ["original"]) }
            lock.lock(); outcomes.append(result); lock.unlock()
        }
        let winners = outcomes.compactMap { try? $0.get() }
        XCTAssertEqual(winners.count, 1)
        XCTAssertEqual(try store.list(), winners)
        XCTAssertEqual(outcomes.filter {
            if case .failure(let error) = $0 { return error as? DocumentArchive.ArchiveError == .revisionChanged }
            return false
        }.count, 3)
    }

    func testCheckpointKeepsDraftWhenRestoringOlderVersion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentArchive(root: root), id = UUID().uuidString.lowercased()
        let original = try store.commit(document: id, title: "文章", files: ["draft.md": Data("旧版".utf8)])
        _ = try store.commit(document: id, title: "文章", files: ["draft.md": Data("当前未发布内容".utf8)], draft: true)
        try store.checkpoint(document: id)
        try store.restore(document: id, revision: original.revision)
        let versions = try store.revisions(document: id)
        XCTAssertEqual(versions.count, 2)
        let preserved = try XCTUnwrap(versions.first(where: { $0.revision != original.revision }))
        XCTAssertEqual(try store.read(document: id, revision: preserved.revision, path: "draft.md"), Data("当前未发布内容".utf8))
    }

    func testInvalidWritePreservesPublishedDocument() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentArchive(root: root), id = UUID().uuidString.lowercased()
        let saved = try store.commit(document: id, title: "保留", files: ["draft.md": Data("旧内容".utf8)])
        for invalid in ["../outside", "/absolute", "images/../../escape", "images//bad"] {
            XCTAssertThrowsError(try store.commit(document: id, title: "新标题", files: [invalid: Data("bad".utf8)]))
        }
        XCTAssertThrowsError(try store.commit(document: "../other", title: "x", files: ["draft.md": Data()]))
        XCTAssertEqual(try store.list(), [saved])
        XCTAssertEqual(try store.read(document: id, path: "draft.md"), Data("旧内容".utf8))
    }

    func testFailedFirstCommitDoesNotLeaveAnUnreadableDocument() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentArchive(root: root), id = UUID().uuidString.lowercased()
        XCTAssertThrowsError(try store.commit(document: id, title: "失败", files: ["conflict": Data(), "conflict/child": Data()]))
        XCTAssertEqual(try store.list(), [])
        _ = try store.commit(document: id, title: "重试", files: ["draft.md": Data("ok".utf8)])
        XCTAssertEqual(try store.list().count, 1)
    }

    func testRefusesUnrelatedFolderAndSymlink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: root.appendingPathComponent("user.txt"))
        XCTAssertThrowsError(try DocumentArchive(root: root).prepare())
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("user.txt"), encoding: .utf8), "keep")
        let archive = root.appendingPathComponent("archive"), store = DocumentArchive(root: archive)
        try store.prepare()
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        try FileManager.default.createSymbolicLink(at: archive.appendingPathComponent("documents/" + id), withDestinationURL: outside)
        XCTAssertThrowsError(try store.commit(document: id, title: "拒绝", files: ["draft.md": Data("bad".utf8)]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("current.json").path))
    }
}
