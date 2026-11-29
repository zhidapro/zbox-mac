import Foundation

public struct UpdateError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The `zbox-update.json` release attachment produced by build.py.
public struct AppRelease: Codable, Sendable {
    static let currentPlatform: String = {
        #if arch(arm64)
        return "macos-arm64"
        #else
        return "macos-x86_64"
        #endif
    }()
    public let version: String
    public let platform: String
    public let minimumSystemVersion: String
    public let url: URL
    public let sha256: String
    public let bytes: Int64

    public static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, version.count < 32,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) && ($0 == "0" || !$0.hasPrefix("0")) }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == 3 ? numbers : nil
    }
    public static func newer(_ candidate: String, than current: String) -> Bool {
        guard let a = components(candidate), let b = components(current) else { return false }
        return b.lexicographicallyPrecedes(a)
    }
    public static func parse(_ data: Data, version: String, system: String) throws -> AppRelease {
        guard let value = try? JSONDecoder().decode(AppRelease.self, from: data) else {
            throw UpdateError("更新清单 zbox-update.json 格式无效。 / Invalid zbox-update.json manifest format.")
        }
        guard components(version) != nil, value.version == version, [currentPlatform, "macos-universal"].contains(value.platform), components(value.minimumSystemVersion) != nil,
              !newer(value.minimumSystemVersion, than: system), value.url.scheme == "https",
              value.url.user == nil, value.url.password == nil, value.url.path.hasSuffix(".zip"),
              value.sha256.range(of: "^[a-fA-F0-9]{64}$", options: .regularExpression) != nil,
              value.bytes > 0, value.bytes <= 512 * 1024 * 1024 else {
            throw UpdateError("更新不兼容当前系统或发布资料无效。 / Invalid or incompatible update.")
        }
        return value
    }
}
