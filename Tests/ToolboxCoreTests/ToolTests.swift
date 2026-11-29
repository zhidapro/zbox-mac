import XCTest
@testable import ToolboxCore

final class ToolTests: XCTestCase {
    func testAllThirteenLayoutsAndNegativeDisplayCoordinates() {
        XCTAssertEqual(Set(OfficialTools.layouts).count, 13)
        let work = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        let current = CGRect(x: -1800, y: 0, width: 600, height: 400)
        XCTAssertEqual(WindowLayout.frame("maximize", current: current, work: work), work)
        XCTAssertEqual(WindowLayout.frame("center", current: current, work: work), CGRect(x: -1260, y: 140, width: 600, height: 400))
        XCTAssertEqual(WindowLayout.frame("right", current: current, work: work), CGRect(x: -960, y: -200, width: 960, height: 1080))
        XCTAssertEqual(WindowLayout.frame("bottomRight", current: current, work: work), CGRect(x: -960, y: 340, width: 960, height: 540))
        let halves = ["top", "bottom", "left", "right"].map { WindowLayout.frame($0, current: current, work: work) }
        XCTAssertTrue(halves.allSatisfy { work.contains($0) && $0.width * $0.height == work.width * work.height / 2 })
    }
    func testCrossDisplayMappingKeepsSizeAndRelativePosition() {
        let from = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let to = CGRect(x: 0, y: -300, width: 2560, height: 1440)
        let window = CGRect(x: -1260, y: 340, width: 600, height: 400)
        XCTAssertEqual(WindowLayout.move(window, from: from, to: to), CGRect(x: 980, y: 220, width: 600, height: 400))
        let oversized = CGRect(x: -2000, y: -10, width: 3000, height: 2000)
        XCTAssertEqual(WindowLayout.move(oversized, from: from, to: to), CGRect(x: 0, y: -300, width: 2560, height: 1440))
        XCTAssertTrue(WindowLayout.close(window, window.offsetBy(dx: 1, dy: -1)))
        XCTAssertFalse(WindowLayout.close(window, window.offsetBy(dx: 10, dy: 0)))
    }
    func testBusinessDataRoundTripsFileReferencesAndPhraseIdentity() throws {
        let record = ClipboardRecord(kind: "files", files: ["/tmp/test.txt", "/tmp/folder"], digest: "synthetic", source: "test.app")
        XCTAssertEqual(try JSONDecoder().decode(ClipboardRecord.self, from: JSONEncoder().encode(record)), record)
        let group = PhraseGroup(name: "常用")
        let phrase = Phrase(group: group.id, title: "感谢", text: "谢谢！\nThank you!")
        XCTAssertEqual(try JSONDecoder().decode(Phrase.self, from: JSONEncoder().encode(phrase)), phrase)
    }
}
