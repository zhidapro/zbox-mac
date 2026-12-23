import Foundation

/// A platform override replaces the complete default range. Host releases are numbered independently.
public struct HostVersionRange: Codable {
    public let minimumHostVersion: String
    public let maximumHostVersion: String?
}

extension Manifest {
    public func hostRange(for platform: String = "macos") -> (minimum: String?, maximum: String?) {
        let key = platform.hasPrefix("macos-") ? "macos" : platform
        if schemaVersion == 3, let range = platformVersions?[key] {
            return (range.minimumHostVersion, range.maximumHostVersion)
        }
        return (minimumHostVersion, maximumHostVersion)
    }
}

public enum PluginCompatibility {
    public static func version(_ value: String) -> [Int]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, value.count < 32,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) && ($0 == "0" || !$0.hasPrefix("0")) }) else { return nil }
        let values = parts.compactMap { Int($0) }; return values.count == 3 ? values : nil
    }
    public static func validRange(_ manifest: Manifest) -> Bool {
        func valid(_ lower: String?, _ upper: String?) -> Bool {
            if let lower, version(lower) == nil { return false }
            guard let upper else { return true }
            guard let max = version(upper) else { return false }
            return lower.flatMap(version).map { !max.lexicographicallyPrecedes($0) } ?? true
        }
        return valid(manifest.minimumHostVersion, manifest.maximumHostVersion) &&
            (manifest.platformVersions?.values.allSatisfy { valid($0.minimumHostVersion, $0.maximumHostVersion) } ?? true)
    }

    public static func issue(_ manifest: Manifest, hostVersion: String, hostProtocol: Int = 1, platform: String = "macos") -> String? {
        guard validRange(manifest), let current = version(hostVersion) else { return "版本兼容范围无效 / Invalid compatibility range" }
        if let protocolVersion = manifest.hostProtocol, protocolVersion != hostProtocol { return "通信协议不兼容 / Incompatible communication protocol" }
        if manifest.schemaVersion == 3, manifest.platforms?.contains(platform.hasPrefix("macos-") ? "macos" : platform) != true {
            return "此轻应用不支持当前平台 / Unsupported platform"
        }
        let range = manifest.hostRange(for: platform)
        if let minimum = range.minimum, let bound = version(minimum), current.lexicographicallyPrecedes(bound) {
            return "需要 ZBox ≥ \(minimum) / Requires ZBox ≥ \(minimum)"
        }
        if let maximum = range.maximum, let bound = version(maximum), bound.lexicographicallyPrecedes(current) {
            return "仅支持 ZBox ≤ \(maximum) / Supports ZBox ≤ \(maximum)"
        }
        return nil
    }
}
