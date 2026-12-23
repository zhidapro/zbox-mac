import Foundation
import ToolboxCore

/// Created only from the host's private control pipe. A local package cannot select
/// the legacy/official loader, provide its own grants, or switch packages on reuse.
final class LocalWebSession {
    private(set) var policy: LocalWebPolicy
    let manifest: Manifest
    let index: LocalWebIndex
    private(set) var revoked = false
    private var gesture: TimeInterval?
    private var requestLimit = RateLimit(maximum: 160)
    private var transferLimit = RateLimit(maximum: 1024)

    init(_ policy: LocalWebPolicy) throws {
        guard !policy.pluginID.hasPrefix("official."), !policy.pluginID.hasPrefix("dev."),
              policy.expires > Date() else { throw WireError.invalid }
        let index = try policy.verifiedIndex()
        let bytes = try index.read("manifest.json", in: policy.root)
        let manifest = try JSONDecoder().decode(Manifest.self, from: bytes)
        guard manifest.runtime == "web", manifest.id == policy.pluginID,
              policy.granted.isSubset(of: WebResource.capabilities),
              policy.granted.isSubset(of: manifest.capabilities),
              WebResource.mimeType(for: manifest.entry) == "text/html" else { throw WireError.invalid }
        _ = try manifest.resolvedEntry(in: policy.root)
        self.policy = policy
        self.manifest = manifest
        self.index = index
    }

    var active: Bool { !revoked && policy.expires > Date() && policy.authorizationIsCurrent }
    var grants: Set<String> { active ? policy.granted : [] }

    /// Refreshes extend one lease. Permission changes require a new revision.
    func update(_ next: LocalWebPolicy) throws -> Bool {
        guard !revoked, next.expires > Date(), next.pluginID == policy.pluginID,
              next.session == policy.session, next.generation == policy.generation,
              next.root == policy.root, next.businessRoot == policy.businessRoot,
              next.authorizationFile == policy.authorizationFile,
              next.indexDigest == policy.indexDigest, next.revision >= policy.revision,
              next.revision > policy.revision || next.granted == policy.granted,
              next.granted.isSubset(of: WebResource.capabilities),
              next.granted.isSubset(of: manifest.capabilities) else { throw WireError.invalid }
        let changed = !active || next.revision != policy.revision
        if changed { gesture = nil }
        policy = next
        return changed
    }

    func revoke() { revoked = true; gesture = nil }

    func publicSettings(_ values: [String: String]) -> [String: Any] {
        guard grants.contains("settings.read") else { return [:] }
        guard manifest.schemaVersion == 3 else {
            // The host has already removed private legacy keys. Never expose model
            // configuration or credential metadata to an offline local page.
            return values.filter { key, _ in
                key != UserModelStore.settingsKey && key != "retiredModelCredentials" && !key.hasPrefix("credential.")
            }
        }
        var result: [String: Any] = [:]
        for field in manifest.webSettings {
            let value = values[field.key].flatMap { field.accepts($0) ? $0 : nil } ?? field.defaultValue
            switch field.type {
            case "boolean": result[field.key] = value == "true"
            case "integer": result[field.key] = Int(value)
            default: result[field.key] = value
            }
        }
        return result
    }

    func recordGesture(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if active { gesture = now }
    }
    func clearGesture() { gesture = nil }

    func authorize(_ method: String, foreground: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) throws {
        // A failed renewal must not prevent an open page from protecting a draft.
        if method == "lifecycle.setDirty" { return }
        guard active else { throw WebServiceError(code: "permission_revoked") }
        let capability: String
        switch method {
        case "lifecycle.ready", "capabilities.get", "action.result": capability = ""
        case "transfer.begin", "transfer.append", "transfer.discard", "file.save": capability = "file.export"
        case "clipboard.writeText", "storage.readText", "storage.writeText", "settings.read", "settings.open":
            capability = method
        default: throw WebServiceError(code: "unsupported_capability")
        }
        guard capability.isEmpty || grants.contains(capability) else { throw WebServiceError(code: "permission_denied") }
        if ["clipboard.writeText", "settings.open", "file.save"].contains(method) {
            let previous = gesture
            gesture = nil
            guard foreground, let previous, now >= previous, now - previous <= (method == "file.save" ? 5 : 1) else {
                throw WebServiceError(code: "permission_denied")
            }
        }
        let allowed = method == "transfer.append" ? transferLimit.take(now) : requestLimit.take(now)
        guard allowed else { throw WebServiceError(code: "busy") }
    }

    private struct RateLimit {
        let maximum: Int
        private var start: TimeInterval = 0
        private var count = 0
        init(maximum: Int) { self.maximum = maximum }
        mutating func take(_ now: TimeInterval) -> Bool {
            if now - start >= 1 { count = 0; start = now }
            guard count < maximum else { return false }
            count += 1
            return true
        }
    }
}
