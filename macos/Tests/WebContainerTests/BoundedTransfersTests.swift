import XCTest
@testable import WebContainer

final class BoundedTransfersTests: XCTestCase {
    func testChunkTransferRoundTripAndCleanup() throws {
        let transfer = BoundedTransfers(), bytes = Data((0..<50_000).map { UInt8($0 % 251) })
        let id = try transfer.begin(size: bytes.count)
        XCTAssertThrowsError(try transfer.data(id: id))
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + BoundedTransfers.maximumChunk, bytes.count)
            try transfer.append(id: id, offset: offset, base64: bytes.subdata(in: offset..<end).base64EncodedString()); offset = end
        }
        var read = Data(); offset = 0
        while offset < bytes.count {
            let chunk = try transfer.chunk(id: id, offset: offset)
            read.append(try XCTUnwrap(Data(base64Encoded: chunk.data))); offset = chunk.next
        }
        XCTAssertEqual(read, bytes); transfer.discard(id: id); XCTAssertEqual(transfer.reserved, 0)
    }
    func testRejectsInvalidChunksAndOversizedResources() throws {
        let transfer = BoundedTransfers(), id = try transfer.begin(size: 2)
        XCTAssertThrowsError(try transfer.append(id: id, offset: 1, base64: Data([1]).base64EncodedString()))
        XCTAssertThrowsError(try transfer.append(id: id, offset: 0, base64: "!"))
        XCTAssertThrowsError(try transfer.append(id: id, offset: 0, base64: Data([1,2,3]).base64EncodedString()))
        XCTAssertThrowsError(try transfer.begin(size: BoundedTransfers.maximumItem + 1))
        transfer.clear(); XCTAssertEqual(transfer.reserved, 0)
    }
}
