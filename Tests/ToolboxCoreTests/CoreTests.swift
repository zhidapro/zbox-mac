import XCTest
@testable import ToolboxCore

final class CoreTests: XCTestCase {
    func testRetinaCropFlipsYAndRoundsOutward() {
        let result = Geometry.pixelRect(CGRect(x: 10.25, y: 20.25, width: 30.1, height: 40.1), points: CGSize(width: 100, height: 100), pixels: CGSize(width: 200, height: 200))
        XCTAssertEqual(result, CGRect(x: 20, y: 79, width: 61, height: 81))
    }
    func testCropClampsAndRejectsEmptySelection() {
        XCTAssertEqual(Geometry.pixelRect(CGRect(x: -5, y: -10, width: 20, height: 30), points: CGSize(width: 100, height: 100), pixels: CGSize(width: 100, height: 100)), CGRect(x: 0, y: 80, width: 15, height: 20))
        XCTAssertEqual(Geometry.pixelRect(.zero, points: .zero, pixels: .zero), .zero)
        XCTAssertEqual(Geometry.pixelRect(CGRect(x: 200, y: 200, width: 5, height: 5), points: CGSize(width: 100, height: 100), pixels: CGSize(width: 200, height: 200)), .zero)
    }
    func testNegativeDisplayOriginConversion() {
        XCTAssertEqual(Geometry.appKitRect(CGRect(x: -1920, y: -240, width: 600, height: 500), mainHeight: 1440), CGRect(x: -1920, y: 1180, width: 600, height: 500))
    }
    func testFramingHandlesSplitAndCoalescedMessages() throws {
        let a = try JSONEncoder().encode(Message("open", id: "1", ["name": "截图"])) + Data([10])
        let b = try JSONEncoder().encode(Message("stop", id: "2")) + Data([10])
        var decoder = MessageDecoder()
        XCTAssertTrue(try decoder.append(a.prefix(5)).isEmpty)
        let messages = try decoder.append(a.dropFirst(5) + b)
        XCTAssertEqual(messages.map(\.action), ["open", "stop"])
        XCTAssertEqual(messages[0].values["name"], "截图")
    }
    func testFramingRejectsOversizedMalformedAndWrongVersion() throws {
        var decoder = MessageDecoder()
        XCTAssertThrowsError(try decoder.append(Data(repeating: 65, count: MessageDecoder.limit + 1)))
        decoder = MessageDecoder(); XCTAssertThrowsError(try decoder.append(Data("not-json\n".utf8)))
        decoder = MessageDecoder()
        var message = Message("open"); message.version = 2
        XCTAssertThrowsError(try decoder.append(JSONEncoder().encode(message) + Data([10])))
    }
    func testPipeDeliversShortMessageWithoutWaitingForEOF() throws {
        let incoming = Pipe(), outgoing = Pipe()
        let channel = Channel(input: incoming.fileHandleForReading, output: outgoing.fileHandleForWriting)
        let received = expectation(description: "short control message")
        let ended = expectation(description: "parent EOF")
        channel.read(onMessage: { message in
            XCTAssertEqual(message.action, "open"); received.fulfill()
        }, onEnd: { ended.fulfill() })
        try incoming.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(Message("open")) + Data([10]))
        wait(for: [received], timeout: 2)
        try incoming.fileHandleForWriting.close()
        wait(for: [ended], timeout: 2)
    }
    func testManifestRejectsTraversalAndSymlinkEscape() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("page".utf8).write(to: root.appendingPathComponent("index.html"))
        let valid = Manifest(id: "test", name: "test", runtime: "web", entry: "index.html", capabilities: [])
        XCTAssertEqual(try valid.resolvedEntry(in: root), root.appendingPathComponent("index.html").resolvingSymlinksInPath())
        let bad = Manifest(id: "test", name: "test", runtime: "web", entry: "../outside.html", capabilities: [])
        XCTAssertThrowsError(try bad.resolvedEntry(in: root))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: root.deletingLastPathComponent())
        let escape = Manifest(id: "test", name: "test", runtime: "web", entry: "escape", capabilities: [])
        XCTAssertThrowsError(try escape.resolvedEntry(in: root))
    }
}
