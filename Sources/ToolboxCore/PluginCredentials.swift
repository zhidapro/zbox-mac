import Foundation
import Security

/// Credentials are isolated by light app and never included in settings or Web replies.
public enum PluginCredentials {
    private static let service = "com.zbox.light-app.credentials"
    private static func query(_ plugin: String, _ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: plugin + ":" + name]
    }
    public static func contains(_ plugin: String, _ name: String) -> Bool {
        var value = query(plugin, name); value[kSecReturnAttributes as String] = true
        value[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        return SecItemCopyMatching(value as CFDictionary, nil) == errSecSuccess
    }
    public static func read(_ plugin: String, _ name: String) throws -> String? {
        var value = query(plugin, name); value[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(value as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data, let text = String(data: data, encoding: .utf8) else { throw WireError.invalid }
        return text
    }
    public static func save(_ plugin: String, _ name: String, value: String) throws {
        guard WebRequestEndpoint.validName(name), !value.isEmpty, value.utf8.count <= 4096,
              !value.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) else { throw WireError.invalid }
        let attributes = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(query(plugin, name) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(plugin, name); item.merge(attributes) { _, new in new }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw WireError.invalid }
        } else if status != errSecSuccess { throw WireError.invalid }
    }
    public static func delete(_ plugin: String, _ name: String) throws {
        let status = SecItemDelete(query(plugin, name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw WireError.invalid }
    }
    public static func deleteAll(_ plugin: String) throws {
        let request: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { throw WireError.invalid }
        let prefix = plugin + ":"
        for item in items {
            if let account = item[kSecAttrAccount as String] as? String, account.hasPrefix(prefix) {
                try delete(plugin, String(account.dropFirst(prefix.count)))
            }
        }
    }
}
