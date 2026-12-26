import IOKit.ps
import XCTest
@testable import ComputerInfoCore

final class HardwareTests: XCTestCase {
    func testProductNameAndIntelFallback() {
        let name = Data("MacBook Pro (14-inch, Nov 2023)\0extra".utf8)
        XCTAssertEqual(HardwareInfo.modelName(identifier: "Mac15,6", product: name), "MacBook Pro (14-inch, Nov 2023)")
        XCTAssertEqual(HardwareInfo.modelName(identifier: "MacBookAir9,1", product: nil), "MacBook Air")
        XCTAssertNil(HardwareInfo.modelName(identifier: "Mac99,2", product: Data()))
    }

    func testCoreBreakdownUsesLabelsAndAccountsForAllCores() {
        let split = HardwareInfo.coreSplit(10, [("Efficiency", 4), ("Performance", 6)])
        XCTAssertEqual(split?.performance, 6)
        XCTAssertEqual(split?.efficiency, 4)
        XCTAssertNil(HardwareInfo.coreSplit(8, [("Performance", 8)]))
        XCTAssertNil(HardwareInfo.coreSplit(12, [("Performance", 6), ("Efficiency", 4), ("Other", 2)]))
    }

    func testBatteryCapacityAndServiceCondition() {
        var description: [String: Any] = [kIOPSCurrentCapacityKey: 86, kIOPSMaxCapacityKey: 120,
                                          kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
                                          kIOPSBatteryHealthKey: kIOPSGoodValue]
        let battery = HardwareInfo.batteryInfo(description, cycles: 42)
        XCTAssertEqual(battery.percent, 72)
        XCTAssertEqual(battery.health, "good")
        XCTAssertEqual(battery.onAC, false)
        XCTAssertEqual(battery.cycles, 42)

        description[kIOPSBatteryHealthKey] = kIOPSFairValue
        XCTAssertEqual(HardwareInfo.batteryInfo(description, cycles: 42).health, "fair")

        description[kIOPSMaxCapacityKey] = 0
        description[kIOPSPowerSourceStateKey] = kIOPSACPowerValue
        description[kIOPSBatteryHealthConditionKey] = kIOPSCheckBatteryValue
        let servicing = HardwareInfo.batteryInfo(description, cycles: -1)
        XCTAssertNil(servicing.percent)
        XCTAssertNil(servicing.cycles)
        XCTAssertEqual(servicing.health, "service")
        XCTAssertEqual(servicing.onAC, true)

        let unknown = HardwareInfo.batteryInfo([:], cycles: nil)
        XCTAssertNil(unknown.health)
        XCTAssertNil(unknown.onAC)
        XCTAssertNil(unknown.percent)
    }

    func testCancellationBeforeOpeningWindowSkipsHardwareAccess() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await HardwareInfo.read()
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled read should not return a snapshot")
        } catch is CancellationError {}
    }
}
