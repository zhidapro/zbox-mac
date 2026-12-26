import Darwin
import XCTest
@testable import ComputerInfoCore

final class StorageTests: XCTestCase {
    func testOnlyStartupAndBrowsableLocalVolumes() {
        let local = UInt32(MNT_LOCAL)
        XCTAssertEqual(StorageInfo.device(source: "/dev/disk3s1s1", path: "/", flags: local | UInt32(MNT_SNAPSHOT)), "disk3s1s1")
        XCTAssertEqual(StorageInfo.device(source: "/dev/disk5s1", path: "/Volumes/Disk A", flags: local), "disk5s1")
        XCTAssertNil(StorageInfo.device(source: "/dev/disk3s5", path: "/System/Volumes/Data", flags: local))
        XCTAssertNil(StorageInfo.device(source: "/dev/disk1s2", path: "/Volumes/Hidden", flags: local | UInt32(MNT_DONTBROWSE)))
        XCTAssertNil(StorageInfo.device(source: "/dev/disk1s2", path: "/Volumes/Test", flags: 0))
        XCTAssertNil(StorageInfo.device(source: "//server/share", path: "/Volumes/Test", flags: local))
        XCTAssertNil(StorageInfo.device(source: "devfs", path: "/dev", flags: local))
    }

    func testCapacityInBytesWithoutOverflow() {
        XCTAssertEqual(StorageInfo.bytes(0, blockSize: 4096), 0)
        XCTAssertEqual(StorageInfo.bytes(250_000_000, blockSize: 4096), 1_024_000_000_000)
        XCTAssertNil(StorageInfo.bytes(1, blockSize: 0))
        XCTAssertNil(StorageInfo.bytes(.max, blockSize: 4096))
        XCTAssertNil(StorageInfo.bytes(.max, blockSize: 1))
    }
}
