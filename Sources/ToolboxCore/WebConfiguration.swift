import Foundation

/// Optional, backward-compatible Web metadata. Native packages do not use this contract.
public struct WebWindowConfiguration: Codable {
    public var width: Double
    public var height: Double
    public var minimumWidth: Double
    public var minimumHeight: Double
    public var englishTitle: String?
    public var readOnly: Bool?
    public var initialHeightFraction: Double?
}
public struct WebConfiguration: Codable {
    public var bridgeVersion: Int?
    public var networkResources: [String]?
    public var requestEndpoints: [WebRequestEndpoint]?
    public var userConfiguredModels: Bool?
    public var storageDirectories: [String]?
    public var window: WebWindowConfiguration?

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        // Legacy manifests used to ignore all extension fields. v3 requires bridgeVersion == 1.
        bridgeVersion = try? fields.decode(Int.self, forKey: .bridgeVersion)
        networkResources = try fields.decodeIfPresent([String].self, forKey: .networkResources)
        requestEndpoints = try fields.decodeIfPresent([WebRequestEndpoint].self, forKey: .requestEndpoints)
        userConfiguredModels = try fields.decodeIfPresent(Bool.self, forKey: .userConfiguredModels)
        storageDirectories = try fields.decodeIfPresent([String].self, forKey: .storageDirectories)
        window = try fields.decodeIfPresent(WebWindowConfiguration.self, forKey: .window)
    }

    public static func safeKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= 1024 && !key.contains("\\") && !key.contains(":") &&
        !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) &&
        key.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
    public func allows(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.query == nil,
              url.fragment == nil, url.port == nil || url.port == 443 else { return false }
        return (networkResources ?? []).contains { template in
            let pattern = "^" + template.components(separatedBy: "{year}")
                .map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "[0-9]{4}") + "$"
            return url.absoluteString.range(of: pattern, options: .regularExpression) != nil
        }
    }
    public func allowsKey(_ key: String) -> Bool {
        Self.safeKey(key) && (storageDirectories ?? []).contains { key.hasPrefix($0 + "/") }
    }
}

extension Manifest {
    public func validateWebConfiguration() throws {
        if schemaVersion == 3 { try validateOfflineWebManifest() }
        guard runtime == "web" else { if web != nil { throw WireError.invalid }; return }
        guard Set(capabilities).isSubset(of: ["clipboard.writeText", "clipboard.readText", "network.fetch", "network.request", "settings.read", "settings.open", "storage.readText", "storage.writeText", "archive.manage", "clipboard.writeRichText", "network.image", "file.export"]) else { throw WireError.invalid }
        let additions: Set<String> = ["clipboard.readText", "network.request", "settings.read", "settings.open"]
        if !Set(capabilities).isDisjoint(with: additions) || web?.requestEndpoints != nil {
            guard let minimum = minimumHostVersion.flatMap(PluginCompatibility.version), !minimum.lexicographicallyPrecedes([0, 8, 0]) else { throw WireError.invalid }
        }
        if !Set(capabilities).isDisjoint(with: ["archive.manage", "clipboard.writeRichText", "network.image"]) {
            guard let minimum = minimumHostVersion.flatMap(PluginCompatibility.version), !minimum.lexicographicallyPrecedes([0, 11, 19]) else { throw WireError.invalid }
        }
        if capabilities.contains("file.export") {
            guard let minimum = minimumHostVersion.flatMap(PluginCompatibility.version), !minimum.lexicographicallyPrecedes([0, 11, 37]) else { throw WireError.invalid }
        }
        if web?.userConfiguredModels == true {
            guard capabilities.contains("network.request"), capabilities.contains("settings.read"),
                  let minimum = minimumHostVersion.flatMap(PluginCompatibility.version), !minimum.lexicographicallyPrecedes([0, 9, 0]) else { throw WireError.invalid }
        }
        if let web {
            guard let minimum = minimumHostVersion.flatMap(PluginCompatibility.version),
                  !minimum.lexicographicallyPrecedes([0, 7, 0]) else { throw WireError.invalid }
            let resources = web.networkResources ?? [], directories = web.storageDirectories ?? []
            guard resources.count <= 16, directories.count <= 16 else { throw WireError.invalid }
            let endpoints = web.requestEndpoints ?? []
            guard endpoints.count <= 16, Set(endpoints.map(\.id)).count == endpoints.count else { throw WireError.invalid }
            try endpoints.forEach { try $0.validate() }
            for template in resources {
                let sample = template.replacingOccurrences(of: "{year}", with: "2026")
                guard template.utf8.count <= 2048, !sample.contains("{"), !sample.contains("}"),
                      let url = URL(string: sample), url.host?.contains(".") == true,
                      url.absoluteString == sample, web.allows(url) else { throw WireError.invalid }
            }
            guard directories.allSatisfy({ WebConfiguration.safeKey($0) && !$0.contains("/") && !["window-state"].contains($0) }) else { throw WireError.invalid }
            if let window = web.window {
                let sizes = [window.width, window.height, window.minimumWidth, window.minimumHeight]
                guard sizes.allSatisfy({ $0.isFinite && (240...4096).contains($0) }),
                      window.minimumWidth <= window.width, window.minimumHeight <= window.height,
                      window.englishTitle == nil || (!(window.englishTitle!.isEmpty) && window.englishTitle!.count <= 80) else {
                    throw WebValidationError("invalid_window", "web.window", "尺寸须在 240–4096 pt，最小尺寸不能超过初始尺寸，英文标题最多 80 字符。")
                }
                if let fraction = window.initialHeightFraction {
                    guard fraction.isFinite, (0.25...1.0).contains(fraction),
                          let minimum = minimumHostVersion.flatMap(PluginCompatibility.version),
                          !minimum.lexicographicallyPrecedes([0, 11, 24]) else {
                        throw WebValidationError("invalid_window", "web.window.initialHeightFraction", "请使用 0.25 到 1 之间的数值，最低宿主版本至少为 0.11.24。")
                    }
                }
            }
        }
        if capabilities.contains("network.fetch"), web?.networkResources?.isEmpty != false { throw WireError.invalid }
        if capabilities.contains("network.request"), web?.requestEndpoints?.isEmpty != false, web?.userConfiguredModels != true { throw WireError.invalid }
        if capabilities.contains("storage.readText") || capabilities.contains("storage.writeText") {
            guard web?.storageDirectories?.isEmpty == false else { throw WireError.invalid }
        }
    }
}
