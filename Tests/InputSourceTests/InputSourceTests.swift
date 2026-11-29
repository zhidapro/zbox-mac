import XCTest
@testable import InputSourceCore

final class InputSourceTests: XCTestCase {
    func rule(_ bundle: String = "com.example.editor", source: String = "pinyin") -> InputSourceRule {
        InputSourceRule(bundleID: bundle, appName: "Editor", appPath: "/Applications/Editor.app", inputSourceID: source, inputSourceName: source)
    }
    func testAppRuleOverridesDefaultAndMissingRuleDoesNotFallBack() {
        XCTAssertEqual(InputSourceDecision.resolve(bundleID: "com.example.editor", rules: [rule()], defaultID: "abc", availableIDs: ["abc", "pinyin"]), .select("pinyin"))
        XCTAssertEqual(InputSourceDecision.resolve(bundleID: "com.example.editor", rules: [rule()], defaultID: "abc", availableIDs: ["abc"]), .unavailable("pinyin"))
    }
    func testUnmatchedDefaultAndKeepAndInvalidDefault() {
        XCTAssertEqual(InputSourceDecision.resolve(bundleID: "other", rules: [rule()], defaultID: "", availableIDs: ["abc"]), .keep)
        XCTAssertEqual(InputSourceDecision.resolve(bundleID: "other", rules: [rule()], defaultID: "abc", availableIDs: ["abc"]), .select("abc"))
        XCTAssertEqual(InputSourceDecision.resolve(bundleID: "other", rules: [], defaultID: "missing", availableIDs: ["abc"]), .unavailable("missing"))
    }
    func testRapidActivationAndStopInvalidateOldWork() {
        var activation = InputSourceActivation()
        let a = activation.begin(), b = activation.begin(), c = activation.begin()
        XCTAssertFalse(activation.accepts(a)); XCTAssertFalse(activation.accepts(b)); XCTAssertTrue(activation.accepts(c))
        activation.invalidate(); XCTAssertFalse(activation.accepts(c))
    }
    func testStoreRoundTripAndInvalidWritePreservesExistingRules() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = InputSourceStore(root: root)
        XCTAssertEqual(try store.load(), [])
        try store.save([rule()]); XCTAssertEqual(try store.load(), [rule()])
        XCTAssertThrowsError(try store.save([rule(), rule()])); XCTAssertEqual(try store.load(), [rule()])
        XCTAssertThrowsError(try store.save([rule(source: "")])); XCTAssertEqual(try store.load(), [rule()])
    }
    func testCorruptAndFutureDocumentAreNotSilentlyReplaced() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("rules.json"), store = InputSourceStore(root: root)
        let corrupt = Data("broken".utf8); try corrupt.write(to: url)
        XCTAssertThrowsError(try store.load()); XCTAssertEqual(try Data(contentsOf: url), corrupt)
        try Data("{\"schemaVersion\":2,\"rules\":[]}".utf8).write(to: url)
        XCTAssertThrowsError(try store.load())
    }
}
