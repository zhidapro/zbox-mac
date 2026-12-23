import Foundation

public struct WebPublisher: Codable {
    /// A display name supplied by the package. This is never a verified identity.
    public let name: String
}

public struct WebIntegration: Codable {
    public let home: String?
    public let settings: [WebSetting]?
    public let locales: [String: WebLocale]?
}

public struct WebLocale: Codable {
    public let name: String?
    public let summary: String?
    public let settings: [String: String]?
    public let actions: [String: String]?
    public let purposes: [String: String]?
}

public struct WebSetting: Codable {
    public let key: String
    public let type: String
    public fileprivate(set) var title: String
    public let description: String?
    public let group: String
    public let minimum: Int?
    public let maximum: Int?
    public let options: [String]?
    private let `default`: Value

    /// JSON defaults have a type, while the existing on-disk settings dictionary stores strings.
    private enum Value: Codable {
        case boolean(Bool), integer(Int), text(String)
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let value = try? c.decode(Bool.self) { self = .boolean(value) }
            else if let value = try? c.decode(Int.self) { self = .integer(value) }
            else { self = .text(try c.decode(String.self)) }
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .boolean(let b): try c.encode(b)
            case .integer(let i): try c.encode(i)
            case .text(let text): try c.encode(text)
            }
        }
    }

    public var storageKey: String { "web." + key }
    public var defaultValue: String {
        switch self.default {
        case .boolean(let b): return String(b)
        case .integer(let i): return String(i)
        case .text(let text): return text
        }
    }

    public func accepts(_ value: String) -> Bool {
        switch type {
        case "boolean": return value == "true" || value == "false"
        case "integer":
            guard let i = Int(value), String(i) == value, let minimum, let maximum else { return false }
            return i >= minimum && i <= maximum
        case "enum": return options?.contains(value) == true
        case "text": return value.utf8.count <= 1024 && !value.contains("\0")
        default: return false
        }
    }

    fileprivate var valid: Bool {
        guard validKey(key), label(title, 100), description.map({ label($0, 200) }) ?? true,
              ["basic", "reminders", "appearance"].contains(group), accepts(defaultValue) else { return false }
        switch (type, self.default) {
        case ("boolean", .boolean), ("text", .text):
            return minimum == nil && maximum == nil && options == nil
        case ("integer", .integer):
            guard let minimum, let maximum, minimum <= maximum else { return false }
            return Int32(exactly: minimum) != nil && Int32(exactly: maximum) != nil && options == nil
        case ("enum", .text):
            guard let options, (1...20).contains(options.count), Set(options).count == options.count else { return false }
            return minimum == nil && maximum == nil && options.allSatisfy { label($0, 100) }
        default: return false
        }
    }
}

private func validKey(_ value: String) -> Bool {
    value.count <= 100 && value.range(of: #"^[a-z][a-z0-9]*(?:[.-][a-z0-9]+)*\z"#, options: .regularExpression) != nil
}

private func label(_ text: String, _ maximum: Int) -> Bool {
    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= maximum &&
        !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0.properties.isBidiControl }
}

/// Stable machine-readable fields for the CLI and the local-import preview.
public struct WebValidationError: LocalizedError {
    public let code: String
    public let field: String
    public let suggestion: String
    public let actual: String?
    public init(_ code: String, _ field: String, _ suggestion: String, actual: String? = nil) {
        self.code = code
        self.field = field
        self.suggestion = suggestion
        self.actual = actual.map { String($0.prefix(120)) }
    }
    public var errorDescription: String? { [code, field, suggestion].joined(separator: " · ") }
}

extension Manifest {
    public static let minimumOfflineWebHost = "2.0.5"
    public static let offlineWebHosts = ["macos": minimumOfflineWebHost, "windows-x86_64": "1.1.2"]
    public var webSettings: [WebSetting] { integration?.settings ?? [] }

    private func locale(_ language: String) -> WebLocale? {
        integration?.locales?[language.hasPrefix("en") ? "en" : "zh-CN"]
    }

    public func localizedName(_ language: String) -> String { locale(language)?.name ?? name }
    public func localizedSummary(_ language: String) -> String? { locale(language)?.summary ?? summary }
    public func localizedWebSettings(_ language: String) -> [WebSetting] {
        guard let translations = locale(language)?.settings else { return webSettings }
        return webSettings.map { setting in
            var copy = setting
            copy.title = translations[setting.key] ?? setting.title
            return copy
        }
    }
    public func localizedPurposes(_ language: String) -> [String: String] {
        (purposes ?? [:]).merging(locale(language)?.purposes ?? [:]) { _, translated in translated }
    }
    public func localizedActionTitle(_ action: PluginAction, language: String) -> String {
        locale(language)?.actions?[action.id] ?? action.title
    }

    func validateOfflineWebManifest() throws {
        func check(_ ok: Bool, _ field: String, _ hint: String, _ actual: String? = nil,
                   code: String = "invalid_manifest") throws {
            if !ok { throw WebValidationError(code, field, hint, actual: actual) }
        }
        try check(runtime == "web", "runtime", "v3 仅支持 web。", runtime)
        try check(validKey(id) && id.contains(".") && !id.hasPrefix("official.") && !id.hasPrefix("dev."),
                  "id", "请使用自己的小写反向域名，避开 official.* 和 dev.*。", id)
        try check(label(name, 80), "name", "请填写不超过 80 字符的名称。")
        try check(label(publisher?.name ?? "", 80), "publisher.name", "请填写不超过 80 字符的作者名。")
        try check(summary.map({ label($0, 160) }) ?? true, "summary", "简介不能超过 160 字符。")
        try check(hostProtocol == 1, "hostProtocol", "需要 1。")
        let targets = platforms ?? []
        try check(!targets.isEmpty && targets.count == Set(targets).count &&
                  targets.allSatisfy { Self.offlineWebHosts[$0] != nil },
                  "platforms", "请声明 macos 或 windows-x86_64，支持双端时同时列出两项，不能重复。")
        try check(platformVersions?.keys.allSatisfy { targets.contains($0) } ?? true,
                  "platformVersions", "只为已声明的平台指定版本范围。")
        try check(version.flatMap(PluginCompatibility.version) != nil, "version", "请使用 x.y.z 版本号。", version)
        try check(minimumHostVersion != nil, "minimumHostVersion", "请声明默认最低宿主版本。")
        try check(PluginCompatibility.validRange(self), "maximumHostVersion", "请检查默认范围及平台版本范围。")
        for platform in targets {
            let required = Self.offlineWebHosts[platform]!
            let value = hostRange(for: platform).minimum
            guard let minimum = value.flatMap(PluginCompatibility.version),
                  !minimum.lexicographicallyPrecedes(PluginCompatibility.version(required)!) else {
                let prefix = platformVersions?[platform] == nil ? "" : "platformVersions." + platform + "."
                throw WebValidationError("incompatible_host", prefix + "minimumHostVersion", platform + " 至少需要 " + required, actual: value)
            }
        }
        if targets.contains("windows-x86_64") {
            try check(WebResource.windowsPath(id), "id", "请勿使用 Windows 保留设备名。", id)
            try check((web?.storageDirectories ?? []).allSatisfy(WebResource.windowsPath),
                      "web.storageDirectories", "请使用 Windows 和 macOS 都支持的目录名。")
            try check(!declaredActions.contains { $0.id == "usage.performed" }, "actions", "请勿使用保留动作 usage.performed。")
        }
        try check((dataVersion ?? 1) > 0, "dataVersion", "数据格式版本必须是正整数。")
        try check(WebResource.mimeType(for: entry) == "text/html", "entry", "入口必须为包内 HTML 文件。", entry)
        try check(icon != nil && hoverIcon != nil && appearanceIcons == nil, "icon", "请声明 icon 和 hoverIcon，移除旧版 appearanceIcons。")
        try check(background == nil, "background", "Web 轻应用不能启用后台任务。")
        try check(web?.bridgeVersion == 1, "web.bridgeVersion", "需要 1。")
        try check(web?.requestEndpoints == nil && web?.networkResources == nil && web?.userConfiguredModels == nil,
                  "web", "离线包不能声明联网端点或模型。", code: "unsupported_capability")
        let declared = Set(capabilities)
        try check(declared.count == capabilities.count, "capabilities", "请移除重复能力。")
        if let unsupported = capabilities.first(where: { !WebResource.capabilities.contains($0) }) {
            throw WebValidationError("unsupported_capability", "capabilities", "此版本不支持 " + unsupported, actual: unsupported)
        }
        let reasons = purposes ?? [:]
        try check(Set(reasons.keys) == declared && reasons.values.allSatisfy { label($0, 200) },
                  "purposes", "每项声明的能力必须对应一个 1–200 字符的用途。")
        let directories = web?.storageDirectories ?? []
        let folded = Set(directories.map { $0.precomposedStringWithCanonicalMapping.lowercased() })
        let usesStorage = !declared.isDisjoint(with: ["storage.readText", "storage.writeText"])
        try check(usesStorage == !directories.isEmpty && folded.count == directories.count && directories.count <= 16 &&
                  folded.isDisjoint(with: ["window-state", "settings.json"]) &&
                  directories.allSatisfy { WebConfiguration.safeKey($0) && !$0.contains("/") },
                  "web.storageDirectories", "使用存储时声明 1–16 个不重复的业务子目录，避开 settings.json 和 window-state。")
        try check(integration?.home == nil || integration?.home == "window", "integration.home", "仅支持 window 入口。")
        let keys = Set(webSettings.map(\.key))
        try check(webSettings.count <= 32 && keys.count == webSettings.count,
                  "integration.settings", "设置项最多 32 个，键名不可重复。")
        for (i, setting) in webSettings.enumerated() where !setting.valid {
            throw WebValidationError("invalid_setting", "integration.settings[\(i)]", "请检查设置类型、分组、选项、范围和默认值。", actual: setting.key)
        }
        for (language, locale) in integration?.locales ?? [:] {
            let valid = ["zh-CN", "en"].contains(language) && (locale.name.map { label($0, 80) } ?? true) &&
                (locale.summary.map { label($0, 160) } ?? true) &&
                (locale.settings ?? [:]).allSatisfy { keys.contains($0.key) && label($0.value, 100) } &&
                (locale.purposes ?? [:]).allSatisfy { declared.contains($0.key) && label($0.value, 200) } &&
                (locale.actions ?? [:]).allSatisfy { item in declaredActions.contains { $0.id == item.key } && label(item.value, 100) }
            try check(valid, "integration.locales." + language, "仅支持 zh-CN 或 en，请检查译文及其对应的声明。")
        }
        try check(declaredActions.allSatisfy { !$0.agentCallable && $0.requiresUI && label($0.title, 100) },
                  "actions", "Web 动作需要有效标题、requiresUI 为 true、agentCallable 为 false。", code: "invalid_action")
    }
}
