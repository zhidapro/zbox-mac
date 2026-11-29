import Foundation

/// One settings file per light app; atomic settings commits follow candidate Keychain writes.
public final class UserModelStore {
    public static let settingsKey = "userModels"
    public struct Configuration: Codable {
        public var version = 1
        public var models: [UserModelEndpoint] = []
        public init() {}
    }
    public let plugin: String, root: URL
    private let readKey: (String, String) throws -> String?
    private let saveKey: (String, String, String) throws -> Void
    private let deleteKey: (String, String) throws -> Void
    private let writeFile: (Data, URL) throws -> Void
    public init(plugin: String, root: URL,
                readKey: @escaping (String, String) throws -> String? = PluginCredentials.read,
                saveKey: @escaping (String, String, String) throws -> Void = { try PluginCredentials.save($0, $1, value: $2) },
                deleteKey: @escaping (String, String) throws -> Void = PluginCredentials.delete,
                writeFile: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {
        self.plugin = plugin; self.root = root; self.readKey = readKey; self.saveKey = saveKey; self.deleteKey = deleteKey; self.writeFile = writeFile
    }
    public func settings() throws -> [String: String] {
        try PluginSettingsFile(root: root).values
    }
    public static func configuration(_ settings: [String: String]) throws -> Configuration {
        guard let text = settings[settingsKey] else { return Configuration() }
        guard text.utf8.count <= 32768 else { throw UserModelError("invalid_configuration") }
        let value = try JSONDecoder().decode(Configuration.self, from: Data(text.utf8))
        guard value.version == 1, value.models.count <= 8, Set(value.models.map(\.id)).count == value.models.count else { throw UserModelError("invalid_configuration") }
        try value.models.forEach { try $0.validate() }; return value
    }
    public func models() throws -> [UserModelEndpoint] { try Self.configuration(settings()).models }
    public static func translatorChannels(_ settings: [String: String], models: [UserModelEndpoint]) -> String {
        let valid = ["youdao", "bing"] + models.map(\.id)
        let selected = Set((settings["channels"] ?? "youdao").split(separator: ",").map(String.init))
        return valid.filter(selected.contains).joined(separator: ",")
    }
    public func secret(for model: UserModelEndpoint) throws -> String? {
        guard model.authentication == "apiKey", let key = model.credential else { return nil }
        return try readKey(plugin, key)
    }
    private func commit(_ settings: [String: String]) throws {
        let data = try JSONEncoder().encode(settings)
        guard data.count < 60000 else { throw UserModelError("invalid_configuration") }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try writeFile(data, root.appendingPathComponent("settings.json"))
    }
    public func migrateTranslator() throws {
        guard plugin == "official.translator" else { return }
        var values = try settings(); let channels = Self.translatorChannels(values, models: try Self.configuration(values).models)
        if values["channels"] != channels { values["channels"] = channels; try commit(values) }
    }
    /// A failed cleanup remains recorded and can be retried without restoring a revoked endpoint.
    public func cleanupCredentials() throws {
        var values = try settings()
        let keys = (values["retiredModelCredentials"] ?? "").split(separator: ",").map(String.init)
        var remaining: [String] = []
        for key in keys { do { try deleteKey(plugin, key) } catch { remaining.append(key) } }
        if remaining != keys { values["retiredModelCredentials"] = remaining.joined(separator: ","); try commit(values) }
        if !remaining.isEmpty { throw UserModelError("credential_cleanup_failed") }
    }
    private func persist(_ models: [UserModelEndpoint], settings: inout [String: String], retired: String?) throws {
        var config = Configuration(); config.models = models
        let data = try JSONEncoder().encode(config)
        guard data.count <= 32768 else { throw UserModelError("invalid_configuration") }
        settings[Self.settingsKey] = String(data: data, encoding: .utf8)!
        if plugin == "official.translator" { settings["channels"] = Self.translatorChannels(settings, models: models) }
        if let retired {
            var keys = Set((settings["retiredModelCredentials"] ?? "").split(separator: ",").map(String.init)); keys.insert(retired)
            settings["retiredModelCredentials"] = keys.sorted().joined(separator: ",")
        }
        try commit(settings)
    }
    @discardableResult public func save(_ draft: UserModelEndpoint, secret: String?, removeKey: Bool = false) throws -> UserModelEndpoint {
        var values = try settings(), models = try Self.configuration(values).models
        let index = models.firstIndex { $0.id == draft.id }, old = index.map { models[$0] }
        guard index != nil || models.count < 8 else { throw UserModelError("model_limit") }
        if let old, old.revision != draft.revision { throw UserModelError("configuration_changed") }
        var next = draft; next.credential = old?.url == draft.url && !removeKey && draft.authentication == "apiKey" ? old?.credential : nil
        try next.validate()
        let secret = secret?.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate: String?
        if next.authentication == "apiKey", let secret, !secret.isEmpty {
            guard secret.utf8.count <= 4096, !secret.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) else { throw UserModelError("credential_missing") }
            candidate = "model-" + UUID().uuidString.lowercased(); try saveKey(plugin, candidate!, secret); next.credential = candidate
        }
        do {
            if next.authentication == "apiKey", next.credential == nil, !removeKey { throw UserModelError("credential_missing") }
            if let old {
                var before = old, after = next
                before.name = ""; after.name = ""; before.lastTest = nil; after.lastTest = nil; before.testedAt = nil; after.testedAt = nil
                if before != after { next.revision = old.revision + 1 }
            }
            if let index { models[index] = next } else { models.append(next) }
            if next.authentication == "apiKey" && next.credential == nil {
                values["channels"] = (values["channels"] ?? "").split(separator: ",").filter { $0 != next.id }.joined(separator: ",")
            }
            try persist(models, settings: &values, retired: old?.credential != next.credential ? old?.credential : nil)
        } catch { if let candidate { try? deleteKey(plugin, candidate) }; throw error }
        return next
    }
    public func delete(_ id: String) throws {
        var values = try settings(); let models = try Self.configuration(values).models
        guard let old = models.first(where: { $0.id == id }) else { return }
        values["channels"] = (values["channels"] ?? "").split(separator: ",").filter { $0 != id }.joined(separator: ",")
        try persist(models.filter { $0.id != id }, settings: &values, retired: old.credential)
    }
    /// Read at dispatch, rather than trusting metadata supplied by the Web page.
    public func resolve(_ id: String, revision: Int) throws -> UserModelEndpoint {
        guard let model = try models().first(where: { $0.id == id }), model.revision == revision else { throw UserModelError("configuration_changed") }
        return model
    }
}
