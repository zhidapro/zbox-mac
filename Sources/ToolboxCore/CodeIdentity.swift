import Foundation
import Security

/// Preserve the identity used by macOS privacy grants when replacing signed code.
public enum CodeIdentity {
    public struct Mismatch: LocalizedError {
        public init() {}
        public var errorDescription: String? {
            "更新的签名身份与原版本不一致，可能使系统授权失效，已保留原版本。 / Signing identity changed; the previous version was retained to protect privacy permissions."
        }
    }

    public static func validateUpdate(current: URL, candidate: URL) throws {
        guard let requirement = try designatedRequirement(current) else { return }
        try validate(candidate: candidate, requirement: requirement)
    }

    private static func designatedRequirement(_ current: URL) throws -> SecRequirement? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(current as CFURL, [], &code) == errSecSuccess, let code else { throw Mismatch() }
        let validity = SecStaticCodeCheckValidity(code, [], nil)
        if validity == errSecCSUnsigned { return nil }
        guard validity == errSecSuccess else { throw Mismatch() }
        var information: CFDictionary?
        let status = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
        // Legacy unsigned/ad-hoc packages have no stable certificate identity to preserve.
        // Their first certificate-signed update may require one more user authorization.
        if status == errSecCSUnsigned { return nil }
        guard status == errSecSuccess, let info = information as? [String: Any],
              let flags = info[kSecCodeInfoFlags as String] as? NSNumber else { throw Mismatch() }
        if flags.uint32Value & SecCodeSignatureFlags.adhoc.rawValue != 0 { return nil }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement else { throw Mismatch() }
        return requirement
    }

    /// Save the designated requirement when a local uninstall removes the last executable.
    public static func signingRequirement(_ current: URL) throws -> Data? {
        guard let requirement = try designatedRequirement(current) else { return nil }
        var bytes: CFData?
        guard SecRequirementCopyData(requirement, [], &bytes) == errSecSuccess, let bytes else { throw Mismatch() }
        return bytes as Data
    }

    public static func validate(candidate: URL, identity: Data) throws {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithData(identity as CFData, [], &requirement) == errSecSuccess, let requirement else { throw Mismatch() }
        try validate(candidate: candidate, requirement: requirement)
    }

    static func validate(candidate: URL, requirement: SecRequirement) throws {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(candidate as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), requirement) == errSecSuccess else {
            throw Mismatch()
        }
    }
}
