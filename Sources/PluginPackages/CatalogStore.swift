import CryptoKit
import Foundation
import ToolboxCore

/// A verified directory entry. Keep the untrusted wire types and all initializers private to
/// this file so a local package or caller-supplied PluginRelease cannot claim official status.
public struct OfficialRelease {
    public let manifest: Manifest
    public var id: String { manifest.id }
    public let version: String
    public let downloadURL: URL
    public let bytes: Int
    public let sha256: String
    public let recommended: Bool
    public let preselected: Bool
    public let order: Int
    public let notes: String
    public let screenshots: [URL]
    public let permissions: [String]
    public let publishedAt: Date
    public let compatibilityIssue: String?
    private let validity: Range<Date>
    private let versionNumbers: [Int]

    fileprivate init(_ record: CatalogRecord, validity: Range<Date>, hostVersion: String) throws {
        let manifest = record.manifest
        guard PluginPackage.validID(manifest.id), manifest.id.hasPrefix("official."),
              let version = manifest.version, let numbers = PluginCompatibility.version(version),
              let platforms = manifest.platforms, !platforms.isEmpty, manifest.hostProtocol != nil,
              PluginCompatibility.validRange(manifest), ["web", "native"].contains(manifest.runtime),
              record.order >= 0, (1...PluginPackage.maxArchiveBytes).contains(record.bytes),
              record.sha256.utf8.count == 64, record.sha256.allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase }),
              record.downloadURL.absoluteString == CatalogStore.packageURL(id: manifest.id, version: version).absoluteString,
              record.screenshots.allSatisfy(CatalogStore.isScreenshotURL) else {
            throw PluginPackageError("目录中的轻应用记录无效。 / Invalid catalog entry.")
        }
        self.manifest = manifest
        self.version = version
        self.versionNumbers = numbers
        self.validity = validity
        downloadURL = record.downloadURL
        bytes = record.bytes
        sha256 = record.sha256
        recommended = record.recommended
        preselected = record.preselected
        order = record.order
        notes = record.notes
        screenshots = record.screenshots
        permissions = record.permissions ?? manifest.capabilities
        publishedAt = record.publishedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? validity.lowerBound
        if !platforms.contains(PluginPackage.platform) && !(manifest.runtime == "web" && platforms.contains("macos")) {
            compatibilityIssue = "不支持本机平台 / Unsupported platform (\(PluginPackage.platform))"
        } else {
            compatibilityIssue = PluginCompatibility.issue(manifest, hostVersion: hostVersion)
        }
    }

    // Keep incompatible entries for display only when no compatible version is available.
    fileprivate func preferred(over other: OfficialRelease) -> Bool {
        if (compatibilityIssue == nil) != (other.compatibilityIssue == nil) { return compatibilityIssue == nil }
        return other.versionNumbers.lexicographicallyPrecedes(versionNumbers)
    }

    func checkEligibility() throws {
        guard validity.contains(Date()) else { throw CatalogStore.expired }
        if let issue = compatibilityIssue { throw PluginPackageError(issue) }
    }
}

public struct CatalogSnapshot {
    public let releases: [String: OfficialRelease]
    public let serial: Int
    public var publishedAt: Date { validity.lowerBound }
    public var expiresAt: Date { validity.upperBound }
    public var isCurrent: Bool { validity.contains(Date()) }
    fileprivate let validity: Range<Date>
    fileprivate let payloadDigest: SHA256.Digest
}

private struct CatalogEnvelope: Decodable {
    let payload: Data
    let signature: Data
}

private struct CatalogPayload: Decodable {
    let schemaVersion, serial, publishedAt, expiresAt: Int
    let releases: [CatalogRecord]
}

private struct CatalogRecord: Decodable {
    let manifest: Manifest
    var downloadURL: URL
    let bytes: Int
    let sha256, notes: String
    let recommended, preselected: Bool
    let order: Int
    var screenshots: [URL]
    let permissions: [String]?
    let publishedAt: Int?
}

/// Verifies signed bytes before decoding their contents. The last accepted envelope is
/// itself the persistent serial floor, even when it is too old to authorize an install.
public final class CatalogStore {
    // The signed host selects its channel. Neither preferences nor the catalog can redirect it.
    enum AdHocMarket: String, CaseIterable {
        case local = "ZBoxLocalMarket"
        case beta = "ZBoxBetaMarket"
        case cos = "ZBoxCOSMarket"
    }
    static let adHocMarket: AdHocMarket? = {
        let selected = AdHocMarket.allCases.filter { Bundle.main.object(forInfoDictionaryKey: $0.rawValue) as? Bool == true }
        guard selected.count == 1, OfficialPublisher.host == .adHoc else { return nil }
        return selected.first
    }()
    public static let isBetaMarket = adHocMarket == .beta
    private static let root = URL(string: "https://zbox-1311786908.cos.ap-guangzhou.myqcloud.com/apps")!
    private static let lastLegacyBucketSerial = 1797919908
    private static let baseURL = isBetaMarket ? root.appendingPathComponent("beta") : root
    public static let catalogURL = baseURL.appendingPathComponent("macos/catalog.json")
    public static let maxCatalogBytes = 2 * 1024 * 1024
    fileprivate static let expired = PluginPackageError("目录已过期或尚未生效，请联网重试。 / Refresh the catalog and try again.")
    private static let invalid = PluginPackageError("轻应用目录校验失败。 / Invalid light app catalog.")

    /// Only an explicitly marked and validated ad-hoc build reads packages from disk.
    public static let localMarketURL: URL? = {
        guard adHocMarket == .local else { return nil }
        return Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("apps/macos", isDirectory: true)
    }()

    private let publicKey: Curve25519.Signing.PublicKey
    private let embedded: URL
    private let cache: URL
    private let hostVersion: String
    private let allowedIDs: Set<String>
    private let lock = NSLock()
    private var current: CatalogSnapshot?

    public init(resources: URL, dataRoot: URL, hostVersion: String, allowedIDs: Set<String>) throws {
        let root = resources.appendingPathComponent("Market", isDirectory: true)
        publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: Data(contentsOf: root.appendingPathComponent("public.key")))
        embedded = root.appendingPathComponent("catalog.json")
        cache = dataRoot.appendingPathComponent("market/catalog.json")
        self.hostVersion = hostVersion
        self.allowedIDs = allowedIDs
    }

    /// A still-authentic expired snapshot remains browsable, but cannot authorize downloads.
    public func load() throws -> CatalogSnapshot {
        try lock.withLock {
            guard let latest = latestLocal() else { throw Self.invalid }
            return latest
        }
    }

    public func accept(_ data: Data) throws -> CatalogSnapshot {
        let next = try verified(data)
        return try lock.withLock {
            guard next.isCurrent else { throw Self.expired }
            if let previous = latestLocal() {
                guard next.serial > previous.serial ||
                      (next.serial == previous.serial && next.payloadDigest == previous.payloadDigest) else {
                    throw PluginPackageError("轻应用目录发布序号回退或冲突。 / Stale or conflicting catalog revision.")
                }
                if next.serial == previous.serial { return previous }
            }
            try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: cache, options: .atomic)
            current = next
            return next
        }
    }

    private func latestLocal() -> CatalogSnapshot? {
        if let current { return current }
        // Never merge entries from older catalogs: a later revision may withdraw a release.
        current = [embedded, cache].compactMap { try? read($0) }.max { $0.serial < $1.serial }
        return current
    }

    private func read(_ url: URL) throws -> CatalogSnapshot {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try verified(handle.read(upToCount: Self.maxCatalogBytes + 1) ?? Data())
    }

    private func verified(_ data: Data) throws -> CatalogSnapshot {
        let decoder = JSONDecoder()
        guard data.count <= Self.maxCatalogBytes,
              let envelope = try? decoder.decode(CatalogEnvelope.self, from: data),
              publicKey.isValidSignature(envelope.signature, for: envelope.payload),
              let payload = try? decoder.decode(CatalogPayload.self, from: envelope.payload),
              payload.schemaVersion == 1, payload.serial > 0, payload.publishedAt > 0,
              payload.expiresAt > payload.publishedAt else { throw Self.invalid }
        let start = Date(timeIntervalSince1970: TimeInterval(payload.publishedAt))
        let end = Date(timeIntervalSince1970: TimeInterval(payload.expiresAt))
        var selected = [String: OfficialRelease]()
        var seen = Set<URL>()
        // Newer hosts may know more IDs. Never grant a new ID an official entry route here.
        for var record in payload.releases where allowedIDs.contains(record.manifest.id) {
            // The last catalog copied to the new bucket still signs the former URLs.
            // Keep the signed bytes for revision checks and validate the mapped paths as usual.
            if payload.serial <= Self.lastLegacyBucketSerial {
                record.downloadURL = Self.migratedURL(record.downloadURL)
                record.screenshots = record.screenshots.map(Self.migratedURL)
            }
            let release = try OfficialRelease(record, validity: start..<end, hostVersion: hostVersion)
            guard seen.insert(release.downloadURL).inserted else { throw Self.invalid }
            if let previous = selected[release.id], !release.preferred(over: previous) { continue }
            selected[release.id] = release
        }
        return CatalogSnapshot(releases: selected, serial: payload.serial, validity: start..<end,
                               payloadDigest: SHA256.hash(data: envelope.payload))
    }

    private static func migratedURL(_ url: URL) -> URL {
        let prefix = "https://zbox-app-1311786908.cos.ap-guangzhou.myqcloud.com/apps/"
        guard url.absoluteString.hasPrefix(prefix) else { return url }
        return URL(string: root.absoluteString + "/" + url.absoluteString.dropFirst(prefix.count)) ?? url
    }

    fileprivate static func packageURL(id: String, version: String) -> URL {
        baseURL.appendingPathComponent("macos/packages/\(id)/\(version).zbox")
    }

    fileprivate static func isScreenshotURL(_ url: URL) -> Bool {
        let prefix = baseURL.absoluteString + "/assets/screenshots/"
        let relative = String(url.absoluteString.dropFirst(prefix.count))
        return url.absoluteString.hasPrefix(prefix) && PluginPackage.safePath(relative)
            && relative.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "/-._".contains($0)) }
            && ["png", "jpg", "jpeg", "webp"].contains(url.pathExtension.lowercased())
    }
}
