import AppKit
import PromptLibraryCore
@testable import PromptLibraryPlugin
import XCTest

@MainActor
final class LibraryModelTests: XCTestCase {
    private func fresh() throws -> LibraryModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let model = LibraryModel(root: directory)
        model.load()
        XCTAssertFalse(model.readFailed)
        return model
    }

    func testMarketCollectionAndEditingWhileFiltered() throws {
        let model = try fresh()
        var changes = 0
        model.countChanged = { changes += 1 }
        model.market = true
        model.create(source: "https://www.aishort.top/")
        guard case .prompt(var prompt, true, true) = model.editor else { return XCTFail("Missing collection form") }
        XCTAssertEqual(prompt.source, "https://www.aishort.top/")
        let group = PromptGroup(name: "市场收藏")
        prompt.title = "Saved"
        prompt.text = "Test {{name}}"
        prompt.tags = ["tag", "saved"]
        XCTAssertNil(model.save(prompt, group: group))
        XCTAssertFalse(model.market)
        XCTAssertEqual(model.current?.groupID, group.id)
        XCTAssertEqual(model.counts[.group(group.id)], 1)
        XCTAssertEqual(changes, 1)
        model.star(try XCTUnwrap(model.current))
        model.show(.starred)
        model.toggle("tag")
        model.query = "Saved"
        XCTAssertEqual(model.visible.count, 1)
        var saved = try XCTUnwrap(model.current)
        model.values[saved.id] = ["name": "temp"]
        saved.title = "Renamed"
        saved.text = "New {{topic}}"
        saved.tags = []
        model.edit(saved)
        XCTAssertNil(model.save(saved, group: nil))
        XCTAssertEqual(model.scope, .all)
        XCTAssertFalse(model.filtering)
        XCTAssertEqual(model.current, try model.store?.load().prompts.first)
        XCTAssertNil(model.values[saved.id])
        XCTAssertEqual(changes, 1)
        model.edit(try XCTUnwrap(model.current), duplicate: true)
        guard case .prompt(let copy, true, false) = model.editor else { return XCTFail("Missing duplicate form") }
        XCTAssertNotEqual(copy.id, saved.id)
        XCTAssertEqual(copy.source, saved.source)
        XCTAssertFalse(copy.starred)
        XCTAssertNil(model.save(copy, group: nil))
        XCTAssertEqual(changes, 2)
        model.show(.starred)
        model.star(try XCTUnwrap(model.current))
        XCTAssertNil(model.selection)
        XCTAssertTrue(model.visible.isEmpty)
    }

    func testCopyUsesOnlyTheRequestedTemplateAndLeavesClipboardAloneOnValidationFailure() throws {
        let model = try fresh()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let template = Prompt(title: "Recipe", text: "{{food}} for {{people}}, more {{food}}")
        XCTAssertNil(model.save(template, group: nil))
        board.clearContents()
        board.setString("unchanged", forType: .string)
        model.values[template.id] = ["food": "rice"]
        model.copy(to: board)
        XCTAssertEqual(board.string(forType: .string), "unchanged")
        XCTAssertEqual(model.missing, "people")
        XCTAssertEqual(model.current?.copyCount, 0)
        model.copy(template: true, to: board)
        XCTAssertEqual(board.string(forType: .string), template.text)
        model.values[template.id]?["people"] = "three"
        model.copy(to: board)
        XCTAssertEqual(board.string(forType: .string), "rice for three, more rice")
        model.show(.recent)
        XCTAssertEqual(model.current?.text, template.text)
        XCTAssertEqual(model.current?.copyCount, 2)
        let disk = try XCTUnwrap(model.store?.load())
        XCTAssertEqual(disk.prompts, model.visible)
    }

    func testFailedCommitLeavesDraftAndNewGroupUncommitted() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = LibraryModel(root: dir)
        model.load()
        model.create()
        model.dirty = true
        try Data("blocked".utf8).write(to: dir)
        let new = Prompt(title: "Keep editing", text: "Text")
        let group = PromptGroup(name: "New group")
        XCTAssertNotNil(model.save(new, group: group))
        XCTAssertNotNil(model.editor)
        XCTAssertTrue(model.dirty)
        XCTAssertTrue(model.library.groups.isEmpty)
        XCTAssertTrue(model.visible.isEmpty)
        try FileManager.default.removeItem(at: dir)
        XCTAssertNil(model.save(new, group: group))
        XCTAssertNil(model.editor)
        XCTAssertFalse(model.dirty)
        XCTAssertEqual(model.current?.groupID, group.id)
    }
}
