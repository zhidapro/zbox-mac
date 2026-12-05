import Foundation

public enum PluginCompatibility {
    public static func version(_ value: String) -> [Int]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, value.count < 32,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) && ($0 == "0" || !$0.hasPrefix("0")) }) else { return nil }
        let values = parts.compactMap { Int($0) }; return values.count == 3 ? values : nil
    }
    public static func validRange(_ manifest: Manifest) -> Bool {
        if let min = manifest.minimumHostVersion, version(min) == nil { return false }
        if let max = manifest.maximumHostVersion, version(max) == nil { return false }
        if let min = manifest.minimumHostVersion.flatMap(version), let max = manifest.maximumHostVersion.flatMap(version), max.lexicographicallyPrecedes(min) { return false }
        return true
    }
    public static func issue(_ manifest: Manifest, hostVersion: String, hostProtocol: Int = 1) -> String? {
        guard validRange(manifest), let current = version(hostVersion) else { return "版本兼容范围无效 / Invalid compatibility range" }
        if let protocolVersion = manifest.hostProtocol, protocolVersion != hostProtocol { return "通信协议不兼容 / Incompatible communication protocol" }
        if let minimum = manifest.minimumHostVersion, current.lexicographicallyPrecedes(version(minimum)!) { return "需要 ZBox ≥ \(minimum) / Requires ZBox ≥ \(minimum)" }
        if let maximum = manifest.maximumHostVersion, version(maximum)!.lexicographicallyPrecedes(current) { return "仅支持 ZBox ≤ \(maximum) / Supports ZBox ≤ \(maximum)" }
        return nil
    }
}
