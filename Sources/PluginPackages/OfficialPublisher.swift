import Foundation
import Security
import ToolboxCore

/// Require the host's signing identity and the application's stable identity in addition
/// to the signed catalog and package digest. Ad-hoc hosts must select a market explicitly.
public enum OfficialPublisher: Equatable {
    case unsigned
    case adHoc
    case developerID(String)

    private static let invalid = PluginPackageError("官方轻应用发布者或签名无效。 / Invalid official light app publisher or signature.")
    static let host = try? publisher(at: Bundle.main.bundleURL, identifier: "com.zhida.prototype.host")

    private static func verifiedHost() throws -> Self {
        guard let host, host != .adHoc || CatalogStore.adHocMarket != nil else { throw invalid }
        return host
    }

    public static func validate(_ manifest: Manifest, in payload: URL) throws {
        guard PluginPackage.validID(manifest.id), manifest.id.hasPrefix("official."), manifest.runtime == "native",
              let version = manifest.version, PluginCompatibility.version(version) != nil else { throw invalid }
        let entry = try manifest.resolvedEntry(in: payload)
        let bundle = entry.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let identifier = "com.zhida.prototype." + manifest.id.dropFirst("official.".count)
        guard bundle.pathExtension == "app", bundle.deletingLastPathComponent().path == payload.resolvingSymlinksInPath().path,
              try publisher(at: bundle, identifier: identifier, entry: entry, version: version) == verifiedHost()
        else { throw invalid }
    }

    static func validateMigration(current: URL, container: URL) throws {
        let host = try verifiedHost()
        guard try publisher(at: container, identifier: "com.zhida.prototype.web-container") == host else { throw invalid }
        // Legacy unsigned and ad-hoc executables have no durable publisher identity to match.
        let previous = try publisher(at: current, allowUnsigned: true)
        guard previous == .unsigned || previous == .adHoc || previous == host else { throw invalid }
    }

    private static func publisher(at url: URL, identifier: String? = nil, entry: URL? = nil, version: String? = nil,
                                  allowUnsigned: Bool = false) throws -> Self {
        let checks = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { throw invalid }
        let status = SecStaticCodeCheckValidity(code, checks, nil)
        if allowUnsigned && status == errSecCSUnsigned { return .unsigned }
        var dictionary: CFDictionary?
        guard status == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &dictionary) == errSecSuccess,
              let info = dictionary as? [String: Any], let flags = info[kSecCodeInfoFlags as String] as? NSNumber else { throw invalid }
        if let identifier {
            guard info[kSecCodeInfoIdentifier as String] as? String == identifier,
                  let plist = info[kSecCodeInfoPList as String] as? [String: Any],
                  plist["CFBundleIdentifier"] as? String == identifier else { throw invalid }
            if let entry {
                guard let executable = info[kSecCodeInfoMainExecutable as String] as? URL,
                      executable.resolvingSymlinksInPath().path == entry.path,
                      plist["CFBundleShortVersionString"] as? String == version else { throw invalid }
            }
        }
        if flags.uint32Value & SecCodeSignatureFlags.adhoc.rawValue != 0 { return .adHoc }
        var requirement: SecRequirement?
        let developerID = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        let bundleID = identifier.map { " and identifier \"\($0)\"" } ?? ""
        guard let team = info[kSecCodeInfoTeamIdentifier as String] as? String,
              team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil,
              SecRequirementCreateWithString("\(developerID) and certificate leaf[subject.OU] = \"\(team)\"\(bundleID)" as CFString,
                                             [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, checks, requirement) == errSecSuccess else { throw invalid }
        return .developerID(team)
    }
}

extension OfficialRelease {
    /// The host separately checks which ID, versions and entry points allow a runtime change.
    public func validateWebMigration(current: URL, container: URL) throws {
        try checkEligibility()
        guard manifest.runtime == "web" else { throw CodeIdentity.Mismatch() }
        do { try OfficialPublisher.validateMigration(current: current, container: container) }
        catch { throw CodeIdentity.Mismatch() }
    }
}
