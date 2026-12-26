import Foundation
import IOKit
import IOKit.ps
import SystemConfiguration

/// One in-memory snapshot. Missing properties are omitted rather than replaced with
/// guesses (e.g. a launch year inferred from an unfamiliar model identifier).
public struct HardwareInfo: Codable, Sendable {
    public struct Battery: Codable, Sendable {
        public let percent, cycles: Int?
        public let onAC: Bool?
        public let health: String?
    }

    public struct GPU: Codable, Sendable {
        public let name: String?
        public let cores, vramBytes: Int?
        public let unified: Bool?
    }

    public struct Display: Codable, Sendable {
        public let name: String?
        public let width, height, refreshHz, maxRefreshHz: Int?
        public let builtIn, main, mirrored, native: Bool
    }

    public let computerName, hostName, model, modelIdentifier, serialNumber: String?
    public let osVersion, osBuild, kernelVersion, architecture: String?
    public let language, region, timeZone: String?
    public let timeZoneOffset, uptimeSeconds: Int?
    public let cpu: String?
    public let physicalCores, logicalCores, performanceCores, efficiencyCores, memoryBytes: Int?
    public let battery: Battery?
    public let gpus: [GPU]
    public let displays: [Display]
    public let graphicsFailed: Bool

    public static func read() async throws -> HardwareInfo {
        try Task.checkCancellation()
        let process = ProcessInfo.processInfo
        let version = process.operatingSystemVersion
        let system = "\(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "")
        let modelID = string("hw.model")
        let family = modelName(identifier: modelID, product: property(
            IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product"), "product-name"))
        let serial = property(IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice")),
                              kIOPlatformSerialNumberKey) as? String
        let cores = integer("hw.physicalcpu_max") ?? integer("hw.physicalcpu")
        let levels = (0..<min(max(integer("hw.nperflevels") ?? 0, 0), 8)).compactMap { index -> (String, Int)? in
            let key = "hw.perflevel\(index)"
            guard let name = string(key + ".name"), let count = integer(key + ".physicalcpu") else { return nil }
            return (name, count)
        }
        let split = coreSplit(cores, levels)
        let power = readBattery()
        try Task.checkCancellation()
        let graphics = try readGPUs()
        let screens = try await readDisplays()
        try Task.checkCancellation()
        let zone = TimeZone.current
        return HardwareInfo(
            computerName: SCDynamicStoreCopyComputerName(nil, nil) as String?,
            hostName: (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0 + ".local" },
            model: family, modelIdentifier: modelID, serialNumber: serial,
            osVersion: system, osBuild: string("kern.osversion"), kernelVersion: string("kern.osrelease"),
            architecture: integer("hw.optional.arm64") == 1 ? "arm64" : string("hw.machine"),
            language: Locale.preferredLanguages.first, region: Locale.current.region?.identifier,
            timeZone: zone.identifier, timeZoneOffset: zone.secondsFromGMT(), uptimeSeconds: uptime(),
            cpu: string("machdep.cpu.brand_string"), physicalCores: cores,
            logicalCores: integer("hw.logicalcpu_max") ?? process.processorCount,
            performanceCores: split?.performance, efficiencyCores: split?.efficiency,
            memoryBytes: Int(exactly: process.physicalMemory), battery: power,
            gpus: graphics, displays: screens,
            graphicsFailed: graphics.isEmpty || screens.isEmpty || screens.contains { $0.width == nil || $0.height == nil })
    }

    static func coreSplit(_ total: Int?, _ levels: [(String, Int)]) -> (performance: Int, efficiency: Int)? {
        guard let performance = levels.first(where: { $0.0 == "Performance" })?.1,
              let efficiency = levels.first(where: { $0.0 == "Efficiency" })?.1,
              performance > 0, efficiency > 0, performance + efficiency == total else { return nil }
        return (performance, efficiency)
    }

    static func modelName(identifier: String?, product: Any?) -> String? {
        if let value = product as? String, !value.isEmpty { return value }
        if let data = product as? Data,
           let value = String(bytes: data.prefix { $0 != 0 }, encoding: .utf8), !value.isEmpty { return value }
        guard let identifier else { return nil }
        let family = identifier.prefix(while: { !$0.isNumber })
        switch family {
        case "MacBookPro": return "MacBook Pro"
        case "MacBookAir": return "MacBook Air"
        case "MacPro": return "Mac Pro"
        case "Macmini": return "Mac mini"
        case "iMacPro": return "iMac Pro"
        case "MacBook", "iMac": return String(family)
        default: return nil
        }
    }

    private static func integer(_ key: String) -> Int? {
        var value: Int32 = 0, size = MemoryLayout<Int32>.size
        guard sysctlbyname(key, &value, &size, nil, 0) == 0, size == MemoryLayout<Int32>.size else { return nil }
        return Int(value)
    }

    private static func string(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, (1...4096).contains(size) else { return nil }
        var value = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(key, &value, &size, nil, 0) == 0,
              let text = String(bytes: value.prefix { $0 != 0 }, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }

    private static func uptime() -> Int? {
        // ProcessInfo.systemUptime excludes sleep. Use wall time since boot instead.
        var boot = timeval(), size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        let elapsed = Int(Date().timeIntervalSince1970) - boot.tv_sec
        return elapsed >= 0 ? elapsed : nil
    }

    /// Consumes the caller's owned IOKit entry.
    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        guard entry != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(entry) }
        return IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func readBattery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  description[kIOPSIsPresentKey] as? Bool != false else { continue }
            let cycles = property(IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")),
                                  "CycleCount") as? Int
            return batteryInfo(description, cycles: cycles)
        }
        return nil
    }

    static func batteryInfo(_ description: [String: Any], cycles: Int?) -> Battery {
        var percent: Int?, onAC: Bool?, health: String?
        if let current = description[kIOPSCurrentCapacityKey] as? Int,
           let full = description[kIOPSMaxCapacityKey] as? Int, full > 0, (0...full).contains(current) {
            percent = Int((Double(current) / Double(full) * 100).rounded())
        }
        switch description[kIOPSPowerSourceStateKey] as? String {
        case kIOPSACPowerValue: onAC = true
        case kIOPSBatteryPowerValue: onAC = false
        default: break
        }
        let condition = description[kIOPSBatteryHealthConditionKey] as? String
        let status = description[kIOPSBatteryHealthKey] as? String
        if condition == kIOPSCheckBatteryValue || condition == kIOPSPermanentFailureValue || status == kIOPSPoorValue {
            health = "service"
        } else if status == kIOPSFairValue {
            health = "fair"
        } else if status == kIOPSGoodValue {
            health = "good"
        }
        return Battery(percent: percent, cycles: cycles.flatMap { $0 >= 0 ? $0 : nil }, onAC: onAC, health: health)
    }
}
