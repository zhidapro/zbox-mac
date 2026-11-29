import XCTest
import Security
@testable import ToolboxCore

final class CodeIdentityTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func fixture(_ name: String, executable: String = "/usr/bin/true") throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.copyItem(atPath: executable, toPath: url.path)
        return url
    }
    func signAdHoc(_ url: URL, identifier: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", "--identifier", identifier, url.path]
        process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
    func testCertificateIdentityAcceptsCopyAndRejectsDifferentIdentity() throws {
        let current = URL(fileURLWithPath: "/usr/bin/true")
        XCTAssertNoThrow(try CodeIdentity.validateUpdate(current: current, candidate: fixture("same")))
        XCTAssertThrowsError(try CodeIdentity.validateUpdate(current: current, candidate: fixture("different", executable: "/usr/bin/false")))
        let adHoc = try fixture("ad-hoc")
        try signAdHoc(adHoc, identifier: "com.apple.true")
        XCTAssertThrowsError(try CodeIdentity.validateUpdate(current: current, candidate: adHoc))
    }
    func testRequirementAllowsChangedCodeButRejectsChangedIdentifier() throws {
        var requirement: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString("identifier \"com.zbox.identity.fixture\"" as CFString, [], &requirement), errSecSuccess)
        let first = try fixture("first"), second = try fixture("second", executable: "/usr/bin/false")
        try signAdHoc(first, identifier: "com.zbox.identity.fixture")
        try signAdHoc(second, identifier: "com.zbox.identity.fixture")
        try CodeIdentity.validate(candidate: first, requirement: XCTUnwrap(requirement))
        try CodeIdentity.validate(candidate: second, requirement: XCTUnwrap(requirement))
        let different = try fixture("different")
        try signAdHoc(different, identifier: "com.zbox.other")
        XCTAssertThrowsError(try CodeIdentity.validate(candidate: different, requirement: XCTUnwrap(requirement)))
    }
    func testLegacyUnsignedAndAdHocMigrationRemainsSupported() throws {
        let unsigned = root.appendingPathComponent("unsigned")
        try Data("legacy executable".utf8).write(to: unsigned)
        let adHoc = try fixture("ad-hoc")
        try signAdHoc(adHoc, identifier: "com.zbox.identity.fixture")
        let candidate = URL(fileURLWithPath: "/usr/bin/true")
        XCTAssertNoThrow(try CodeIdentity.validateUpdate(current: unsigned, candidate: candidate))
        XCTAssertNoThrow(try CodeIdentity.validateUpdate(current: adHoc, candidate: candidate))
    }
}
