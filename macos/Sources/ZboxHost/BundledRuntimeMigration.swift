import Foundation
import Security
import ToolboxCore

/// An explicit migration in the common installer, never a claim supplied by an imported package.
enum BundledRuntimeMigration {
    static func isDeclared(_ old: Manifest, _ next: Manifest) -> Bool {
        guard old.id == "official.calendar", next.id == old.id,
              old.runtime == "native", old.entry == "CalendarPlugin.app/Contents/MacOS/CalendarPlugin",
              next.runtime == "web", next.entry == "index.html",
              let previous = old.version.flatMap(PluginCompatibility.version),
              let target = next.version.flatMap(PluginCompatibility.version) else { return false }
        return !previous.lexicographicallyPrecedes([1, 0, 0]) && ![1, 1, 2].lexicographicallyPrecedes(previous)
            && !target.lexicographicallyPrecedes([1, 2, 0]) && target.lexicographicallyPrecedes([2, 0, 0])
    }
    static func validate(old: Manifest, next: Manifest, current: URL, source: URL, bundledRoot: URL, container: URL) throws {
        guard isDeclared(old, next), let resources = Bundle.main.resourceURL,
              bundledRoot.resolvingSymlinksInPath() == resources.appendingPathComponent("Bundled").resolvingSymlinksInPath(),
              source.resolvingSymlinksInPath() == bundledRoot.appendingPathComponent(next.id).resolvingSymlinksInPath() else { throw CodeIdentity.Mismatch() }
        // The running host's signed resource seal covers the source Web package. The updater
        // separately validates the host's old Designated Requirement before replacing that host.
        let publisher = try identity(Bundle.main.bundleURL, allowUnsigned: false)
        let sharedPublisher = try identity(container, allowUnsigned: false)
        guard publisher == sharedPublisher else { throw CodeIdentity.Mismatch() }
        let previousPublisher = try identity(current, allowUnsigned: true)
        if let previousPublisher { guard publisher == previousPublisher else { throw CodeIdentity.Mismatch() } }
    }
    private static func identity(_ url: URL, allowUnsigned: Bool) throws -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { throw CodeIdentity.Mismatch() }
        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), nil)
        if status == errSecCSUnsigned, allowUnsigned { return nil }
        guard status == errSecSuccess else { throw CodeIdentity.Mismatch() }
        var dictionary: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &dictionary) == errSecSuccess,
              let info = dictionary as? [String: Any], let flags = info[kSecCodeInfoFlags as String] as? NSNumber else { throw CodeIdentity.Mismatch() }
        // Valid ad-hoc packages are legacy/local-test inputs, not Developer ID evidence.
        if flags.uint32Value & SecCodeSignatureFlags.adhoc.rawValue != 0 { return nil }
        guard let team = info[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty else { throw CodeIdentity.Mismatch() }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists" as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else { throw CodeIdentity.Mismatch() }
        return team
    }
}
