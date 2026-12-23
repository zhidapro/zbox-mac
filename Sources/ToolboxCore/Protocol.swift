import Foundation
import CoreGraphics
import Darwin

public struct Message: Codable, Sendable {
    public var version = 1
    public var id: String
    public var action: String
    public var values: [String: String]
    public init(_ action: String, id: String = UUID().uuidString, _ values: [String: String] = [:]) {
        self.id = id; self.action = action; self.values = values
    }
}

public enum WireError: Error { case oversized, invalid }

/// One UTF-8 JSON message per line. Image bytes never enter the control channel.
public struct MessageDecoder {
    public static let limit = 65_536
    private var pending = Data()
    public init() {}
    public mutating func append(_ bytes: Data) throws -> [Message] {
        var result: [Message] = []
        // Check before allocating a second unbounded buffer.
        guard bytes.count <= Self.limit else { throw WireError.oversized }
        pending.append(bytes)
        while let end = pending.firstIndex(of: 10) {
            guard end <= Self.limit else { throw WireError.oversized }
            let value = try JSONDecoder().decode(Message.self, from: pending.prefix(upTo: end))
            guard value.version == 1 else { throw WireError.invalid }
            result.append(value)
            pending.removeSubrange(...end)
        }
        guard pending.count <= Self.limit else { throw WireError.oversized }
        return result
    }
}

public final class Channel {
    private let input: FileHandle
    private let output: FileHandle
    private let lock = NSLock()
    public init(input: FileHandle = .standardInput, output: FileHandle = .standardOutput) {
        self.input = input; self.output = output
    }
    public func send(_ message: Message) {
        guard var data = try? JSONEncoder().encode(message), data.count <= MessageDecoder.limit else { return }
        data.append(10)
        lock.lock(); defer { lock.unlock() }
        try? output.write(contentsOf: data)
    }
    public func read(onMessage: @escaping (Message) -> Void, onEnd: @escaping () -> Void) {
        DispatchQueue(label: "toolbox.ipc.reader").async { [input] in
            var decoder = MessageDecoder()
            do {
                var buffer = [UInt8](repeating: 0, count: 8192)
                while true {
                    let count = Darwin.read(input.fileDescriptor, &buffer, buffer.count)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { break }
                    let data = Data(buffer.prefix(count))
                    for message in try decoder.append(data) {
                        DispatchQueue.main.async { onMessage(message) }
                    }
                }
            } catch { /* Broken/malformed control stream ends this instance. */ }
            DispatchQueue.main.async(execute: onEnd)
        }
    }
}

public struct AppearanceIcons: Codable {
    public var icon: String
    public var hoverIcon: String
    public init(icon: String, hoverIcon: String) { self.icon = icon; self.hoverIcon = hoverIcon }
}

public struct NativeBackground: Codable, Equatable {
    public var action: String
    public var enabledSetting: String
    public init(action: String, enabledSetting: String) { self.action = action; self.enabledSetting = enabledSetting }
}

public struct Manifest: Codable {
    public let schemaVersion: Int
    public let id: String
    public let name: String
    public let runtime: String
    public let entry: String
    public let capabilities: [String]
    public var version: String?
    public var hostProtocol: Int?
    public var minimumHostVersion: String?
    public var maximumHostVersion: String?
    public var platforms: [String]?
    public var platformVersions: [String: HostVersionRange]?
    public var summary: String?
    public var icon: String?
    public var hoverIcon: String?
    public var appearanceIcons: [String: AppearanceIcons]?
    public var actions: [PluginAction]?
    public var preparesClose: Bool?
    public var web: WebConfiguration?
    public var background: NativeBackground?
    public var publisher: WebPublisher?
    public var purposes: [String: String]?
    public var integration: WebIntegration?
    public var dataVersion: Int?
    public init(id: String, name: String, runtime: String, entry: String, capabilities: [String], version: String? = nil, schemaVersion: Int = 1) {
        self.schemaVersion = schemaVersion; self.id = id; self.name = name; self.runtime = runtime
        self.entry = entry; self.capabilities = capabilities
        self.version = version
    }
    public func resolvedEntry(in root: URL) throws -> URL {
        try validateWebConfiguration()
        try validateBackgroundConfiguration()
        guard [1, 2, 3].contains(schemaVersion), ["native", "web"].contains(runtime), !entry.hasPrefix("/") else { throw WireError.invalid }
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let url = base.appendingPathComponent(entry).resolvingSymlinksInPath().standardizedFileURL
        guard url.path.hasPrefix(base.path + "/"), FileManager.default.fileExists(atPath: url.path) else { throw WireError.invalid }
        return url
    }
    public func validateBackgroundConfiguration() throws {
        guard let background else { return }
        guard runtime == "native", background.enabledSetting.range(of: "^[a-z][A-Za-z0-9]{0,63}$", options: .regularExpression) != nil,
              let action = declaredActions.first(where: { $0.id == background.action }), action.id != "open",
              !action.requiresUI, !action.agentCallable, action.input.isEmpty,
              let minimum = minimumHostVersion.flatMap(PluginCompatibility.version), !minimum.lexicographicallyPrecedes([0, 10, 0]) else { throw WireError.invalid }
    }
    // Legacy appearanceIcons remain decodable and validated, but never override the main icon.
    public func iconPath(hovered: Bool = false) -> String? {
        return hovered ? hoverIcon : icon
    }
}

extension Manifest {
    // A v1/v2 author could use arbitrary extension keys (including "publisher").
    // Read the new contract only for v3, never granting legacy metadata a new meaning.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id),
                  name: try c.decode(String.self, forKey: .name),
                  runtime: try c.decode(String.self, forKey: .runtime),
                  entry: try c.decode(String.self, forKey: .entry),
                  capabilities: try c.decode([String].self, forKey: .capabilities),
                  version: try c.decodeIfPresent(String.self, forKey: .version),
                  schemaVersion: try c.decode(Int.self, forKey: .schemaVersion))
        hostProtocol = try c.decodeIfPresent(Int.self, forKey: .hostProtocol)
        minimumHostVersion = try c.decodeIfPresent(String.self, forKey: .minimumHostVersion)
        maximumHostVersion = try c.decodeIfPresent(String.self, forKey: .maximumHostVersion)
        platforms = try c.decodeIfPresent([String].self, forKey: .platforms)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        hoverIcon = try c.decodeIfPresent(String.self, forKey: .hoverIcon)
        appearanceIcons = try c.decodeIfPresent([String: AppearanceIcons].self, forKey: .appearanceIcons)
        actions = try c.decodeIfPresent([PluginAction].self, forKey: .actions)
        preparesClose = try c.decodeIfPresent(Bool.self, forKey: .preparesClose)
        web = try c.decodeIfPresent(WebConfiguration.self, forKey: .web)
        background = try c.decodeIfPresent(NativeBackground.self, forKey: .background)
        if schemaVersion == 3 {
            platformVersions = try c.decodeIfPresent([String: HostVersionRange].self, forKey: .platformVersions)
            publisher = try c.decode(WebPublisher.self, forKey: .publisher)
            purposes = try c.decodeIfPresent([String: String].self, forKey: .purposes)
            integration = try c.decodeIfPresent(WebIntegration.self, forKey: .integration)
            dataVersion = try c.decodeIfPresent(Int.self, forKey: .dataVersion)
        }
    }
}

public enum Geometry {
    /// AppKit local bottom-left points -> CGImage top-left pixels. Outward rounding preserves edge pixels.
    public static func pixelRect(_ selection: CGRect, points: CGSize, pixels: CGSize) -> CGRect {
        guard points.width > 0, points.height > 0 else { return .zero }
        let r = selection.standardized.intersection(CGRect(origin: .zero, size: points))
        guard !r.isNull, !r.isEmpty else { return .zero }
        let sx = pixels.width / points.width, sy = pixels.height / points.height
        let x = floor(r.minX * sx), y = floor((points.height - r.maxY) * sy)
        return CGRect(x: x, y: y, width: ceil(r.maxX * sx) - x,
                      height: ceil((points.height - r.minY) * sy) - y)
            .intersection(CGRect(origin: .zero, size: pixels))
    }
    public static func appKitRect(_ quartz: CGRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: quartz.minX, y: mainHeight - quartz.maxY, width: quartz.width, height: quartz.height)
    }
}

public func monotonicMS() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

public func processMetrics() -> [String: String] {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
    let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
        + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    var result = ["pid": String(getpid()), "cpuSeconds": String(cpu), "uptimeMS": String(monotonicMS())]
    if status == KERN_SUCCESS {
        result["footprintBytes"] = String(info.phys_footprint)
        result["residentBytes"] = String(info.resident_size)
        result["peakFootprintBytes"] = String(info.ledger_phys_footprint_peak)
    }
    var power = task_power_info_data_t()
    var powerCount = mach_msg_type_number_t(MemoryLayout<task_power_info_data_t>.size / MemoryLayout<natural_t>.size)
    let powerStatus = withUnsafeMutablePointer(to: &power) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(powerCount)) {
            task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), $0, &powerCount)
        }
    }
    if powerStatus == KERN_SUCCESS {
        result["interruptWakeups"] = String(power.task_interrupt_wakeups)
        result["idleWakeups"] = String(power.task_platform_idle_wakeups)
    }
    return result
}
