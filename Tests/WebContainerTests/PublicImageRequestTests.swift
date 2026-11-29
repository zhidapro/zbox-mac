import XCTest
@testable import WebContainer

final class PublicImageRequestTests: XCTestCase {
    func testRejectsLocalAddressesAndCredentials() throws {
        for value in ["http://example.com/a.png", "https://127.0.0.1/a", "https://localhost/a", "https://printer.local/a", "https://x:secret@example.com/a", "https://example.com:8443/a"] { XCTAssertThrowsError(try PublicImageRequest.validatedURL(value)) }
        XCTAssertNoThrow(try PublicImageRequest.validatedURL("https://example.com/a.png?x=1"))
        for bytes: [UInt8] in [[127,0,0,1],[10,0,0,1],[192,168,1,2],[172,16,1,1],[169,254,1,1],[100,64,0,1],[203,0,113,1]] { XCTAssertFalse(PublicImageRequest.publicIPv4(bytes)) }
        XCTAssertTrue(PublicImageRequest.publicIPv4([8,8,8,8]))
        XCTAssertFalse(PublicImageRequest.publicIPv6([0xfe,0x80] + Array(repeating: 0, count: 14)))
        XCTAssertTrue(PublicImageRequest.publicIPv6([0x26,0x06] + Array(repeating: 0, count: 14)))
    }
    func testParsesBoundedPNGAndChunkedResponse() throws {
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2xoAAAAASUVORK5CYII="))
        var response = Data("HTTP/1.1 200 OK\r\nContent-Length: \(png.count)\r\n\r\n".utf8); response.append(png)
        let (decoded, mime) = try PublicImageRequest.parse(response, limit: 1024)
        XCTAssertEqual(decoded, png); XCTAssertEqual(mime, "image/png")
        var chunked = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n\(String(png.count, radix: 16))\r\n".utf8); chunked.append(png); chunked.append(Data("\r\n0\r\n\r\n".utf8))
        XCTAssertEqual(try PublicImageRequest.parse(chunked, limit: 1024).0, png)
    }
    func testRejectsInvalidHTTPAndOversizedImage() throws {
        XCTAssertThrowsError(try PublicImageRequest.parse(Data("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1\r\n\r\n".utf8), limit: 100))
        XCTAssertThrowsError(try PublicImageRequest.parse(Data("HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\ntest".utf8), limit: 100))
        XCTAssertThrowsError(try PublicImageRequest.parse(Data("HTTP/1.1 200 OK\r\nContent-Length: 20\r\n\r\ntest".utf8), limit: 100))
    }
}
