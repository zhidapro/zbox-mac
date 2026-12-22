import XCTest
import ToolboxCore
@testable import zBox

final class BundledRuntimeMigrationTests: XCTestCase {
    func testOnlyDeclaredCalendarRuntimeAndVersionPairCanMigrate() throws {
        let old = Manifest(id: "official.calendar", name: "中华日历", runtime: "native", entry: "CalendarPlugin.app/Contents/MacOS/CalendarPlugin", capabilities: [], version: "1.1.2")
        var next = Manifest(id: "official.calendar", name: "中华日历", runtime: "web", entry: "index.html", capabilities: [], version: "1.2.0")
        XCTAssertTrue(BundledRuntimeMigration.isDeclared(old, next))
        next.version = "1.1.2"; XCTAssertFalse(BundledRuntimeMigration.isDeclared(old, next))
        next.version = "2.0.0"; XCTAssertFalse(BundledRuntimeMigration.isDeclared(old, next))
        for id in ["official.json", "example.calendar"] {
            let other = Manifest(id: id, name: "Calendar", runtime: "native", entry: old.entry, capabilities: [], version: "1.1.2")
            XCTAssertFalse(BundledRuntimeMigration.isDeclared(other, next))
        }
        next.version = "1.2.0"
        let wrongEntry = Manifest(id: old.id, name: old.name, runtime: "native", entry: "other", capabilities: [], version: "1.1.2")
        XCTAssertFalse(BundledRuntimeMigration.isDeclared(wrongEntry, next))
        let wrongTarget = Manifest(id: next.id, name: next.name, runtime: "web", entry: "subpage.html", capabilities: [], version: "1.2.0")
        XCTAssertFalse(BundledRuntimeMigration.isDeclared(old, wrongTarget))
    }
}
