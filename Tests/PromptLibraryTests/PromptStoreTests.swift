import XCTest
import PromptLibraryCore

final class PromptStoreTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var business: URL { root.appendingPathComponent("business") }
    private var libraryURL: URL { business.appendingPathComponent("library.json") }
    private var backup: URL { root.appendingPathComponent("export.json") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testFreshLibrarySharedReadsAndExportUseSavedTemplateOnly() throws {
        let app = PromptStore(root: business), host = PromptStore(root: business)
        var library = try app.load()
        XCTAssertEqual(library, PromptLibrary())
        try host.export(to: backup)
        XCTAssertFalse(FileManager.default.fileExists(atPath: business.path))
        XCTAssertEqual(try JSONDecoder().decode(PromptLibrary.self, from: Data(contentsOf: backup)), library)

        let group = PromptGroup(name: "文案")
        try library.saveGroup(group)
        let prompt = Prompt(title: "推文", text: "请扩写 {{内容}}", groupID: group.id, tags: ["写作"],
                            source: "https://www.aishort.top/", starred: true)
        try library.upsert(prompt)
        try app.save(library)
        XCTAssertEqual(try host.load(), library)
        _ = prompt.rendered(["内容": "仅供本次使用"])
        library.recordCopy(prompt.id)
        try app.save(library)
        let before = try Data(contentsOf: libraryURL)
        try host.export(to: backup)
        XCTAssertEqual(try Data(contentsOf: libraryURL), before)
        let saved = try Data(contentsOf: backup)
        XCTAssertEqual(try JSONDecoder().decode(PromptLibrary.self, from: saved), library)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("仅供本次使用"))
    }

    func testCorruptionAndUnknownVersionsDoNotOverwriteLibraryOrBackup() throws {
        let store = PromptStore(root: business)
        try store.save(PromptLibrary())
        let previous = Data("backup".utf8)
        try previous.write(to: backup)
        for json in ["{", "{}", #"{"version":2,"groups":[],"prompts":[]}"#] {
            let data = Data(json.utf8)
            try data.write(to: libraryURL)
            XCTAssertThrowsError(try store.load())
            XCTAssertThrowsError(try store.save(PromptLibrary()))
            XCTAssertThrowsError(try store.export(to: backup))
            XCTAssertEqual(try Data(contentsOf: libraryURL), data)
            XCTAssertEqual(try Data(contentsOf: backup), previous)
        }
    }

    func testSaveChecksChangedBytesEvenWithTheSameSizeAndTimestamp() throws {
        let store = PromptStore(root: business)
        try store.save(PromptLibrary())
        let library = try store.load()
        let original = try Data(contentsOf: libraryURL)
        let date = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: libraryURL.path)[.modificationDate] as? Date)
        let newer = Data(String(decoding: original, as: UTF8.self)
            .replacingOccurrences(of: #""version":1"#, with: #""version":2"#).utf8)
        XCTAssertNotEqual(newer, original)
        XCTAssertEqual(newer.count, original.count)
        try newer.write(to: libraryURL)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: libraryURL.path)
        XCTAssertThrowsError(try store.save(library))
        XCTAssertEqual(try Data(contentsOf: libraryURL), newer)
    }

    func testDuplicateIDsAndBrokenReferencesAreRejected() throws {
        let store = PromptStore(root: business)
        let prompt = Prompt(title: "记录", text: "内容")
        var library = PromptLibrary()
        library.prompts = [prompt, prompt]
        XCTAssertThrowsError(try store.save(library))
        library.prompts = [prompt]
        library.prompts[0].groupID = UUID()
        XCTAssertThrowsError(try store.save(library))
        try FileManager.default.createDirectory(at: business, withIntermediateDirectories: true)
        for invalid in [library.prompts[0], Prompt(title: "标题", text: "正文", tags: ["重复", "重复"]),
                        Prompt(title: "标题", text: "正文", source: "file:///tmp/example")] {
            library.prompts = [invalid]
            try JSONEncoder().encode(library).write(to: libraryURL)
            XCTAssertThrowsError(try store.load())
        }
    }

    func testExportCannotOverwriteLibrarySettingsOrTheirAliases() throws {
        let store = PromptStore(root: business)
        try store.save(PromptLibrary())
        let settings = business.appendingPathComponent("settings.json")
        let settingsData = Data("{}".utf8)
        try settingsData.write(to: settings)
        try FileManager.default.createSymbolicLink(at: backup, withDestinationURL: libraryURL)
        let before = try Data(contentsOf: libraryURL)
        for destination in [libraryURL, business.appendingPathComponent("LIBRARY.json"), settings, backup] {
            XCTAssertThrowsError(try store.export(to: destination))
        }
        XCTAssertEqual(try Data(contentsOf: libraryURL), before)
        XCTAssertEqual(try Data(contentsOf: settings), settingsData)
    }
}
