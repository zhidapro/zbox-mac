import Foundation
import CryptoKit
import ToolboxCore
import ZIPFoundation

public struct PluginPackageError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
    public init(_ message: String) { self.message = message }
}

/// Expected metadata for a third-party package. These values never grant official status.
public struct PluginRelease: Codable {
    public let id: String
    public let version: String
    public let downloadURL: URL
    public let sha256: String
    public init(id: String, version: String, downloadURL: URL, sha256: String) {
        self.id = id; self.version = version; self.downloadURL = downloadURL; self.sha256 = sha256
    }
}

public struct PluginInstallRequest {
    public let file: URL
    public let release: PluginRelease?
    public init(file: URL, release: PluginRelease? = nil) { self.file = file; self.release = release }
}

public final class PreparedPlugin {
    public let root: URL
    public let manifest: Manifest
    public let sha256: String
    public let archiveBytes: Int64
    init(root: URL, manifest: Manifest, sha256: String, archiveBytes: Int64) {
        self.root = root; self.manifest = manifest; self.sha256 = sha256
        self.archiveBytes = archiveBytes
    }
    deinit { try? FileManager.default.removeItem(at: root) }
}

public enum PluginPackage {
    public static let maxArchiveBytes = 128 * 1024 * 1024
    public static let maxExpandedBytes = 256 * 1024 * 1024
    public static let maxEntries = 4096
    public static let platform: String = {
        #if arch(arm64)
        return "macos-arm64"
        #else
        return "macos-x86_64"
        #endif
    }()

    public static func validID(_ value: String) -> Bool {
        value.range(of: "^[a-z][a-z0-9]*(?:[.-][a-z0-9]+)*$", options: .regularExpression) != nil && value.count <= 100
    }
    public static func safePath(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 1024 && !value.contains("\\") && !value.contains(":") &&
        !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) &&
        value.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    public static func validate(_ manifest: Manifest, in root: URL) throws {
        try validate(manifest, in: root, official: nil, targetPlatform: platform)
    }

    private static func validate(_ manifest: Manifest, in root: URL, official: OfficialRelease?, targetPlatform: String) throws {
        if targetPlatform == "windows-x86_64", manifest.schemaVersion != 3 {
            throw WebValidationError("unsupported_platform", "schemaVersion", "跨平台校验仅适用于 v3 离线 Web 包。")
        }
        if manifest.schemaVersion == 3 {
            try manifest.validateWebConfiguration()
            let target = targetPlatform == "windows-x86_64" ? targetPlatform : "macos"
            guard manifest.platforms?.contains(target) == true else {
                throw WebValidationError("unsupported_platform", "platforms", "此文件不支持 " + target + "，请选择适用于该平台的安装包。")
            }
            for (field, path) in [("entry", manifest.entry), ("icon", manifest.icon ?? ""), ("hoverIcon", manifest.hoverIcon ?? "")] {
                guard safePath(path), (field == "entry" || path.lowercased().hasSuffix(".png")),
                      (try? root.appendingPathComponent(path).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                    throw WebValidationError("missing_file", field, "请填写包内有效的相对文件路径，两个图标均需 PNG。", actual: path)
                }
            }
        }
        if let official {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard try encoder.encode(manifest) == encoder.encode(official.manifest) else {
                throw PluginPackageError("轻应用清单与签名目录不一致。 / Manifest does not match the signed catalog.")
            }
        }
        guard validID(manifest.id), manifest.id.contains("."), !manifest.id.hasPrefix("dev."),
              !manifest.id.hasPrefix("official.") || official?.id == manifest.id,
              !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, manifest.name.count <= 80,
              let version = manifest.version,
              version.range(of: "^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$", options: .regularExpression) != nil, version.count <= 32,
              manifest.hostProtocol == 1,
              let platforms = manifest.platforms, platforms.contains(targetPlatform) || (manifest.runtime == "web" && targetPlatform.hasPrefix("macos-") && platforms.contains("macos")),
              safePath(manifest.entry) else {
            throw PluginPackageError("轻应用清单无效或与本机不兼容。请检查 ID、版本、hostProtocol 和 platforms；official/dev 为保留命名空间。")
        }
        guard PluginCompatibility.validRange(manifest) else { throw PluginPackageError("软件版本兼容范围无效。") }
        let entry = try manifest.resolvedEntry(in: root)
        guard try entry.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw PluginPackageError("轻应用入口必须是文件。") }
        if manifest.schemaVersion >= 2, manifest.icon == nil || manifest.hoverIcon == nil {
            throw PluginPackageError("新版轻应用需要 icon 和 hoverIcon 两个图标。")
        }
        let appearanceIcons = manifest.appearanceIcons ?? [:]
        guard appearanceIcons.count <= 8, appearanceIcons.keys.allSatisfy({ validID($0) }) else {
            throw PluginPackageError("旧版图标配置无效。")
        }
        for icon in [manifest.icon, manifest.hoverIcon].compactMap({ $0 }) + appearanceIcons.values.flatMap({ [$0.icon, $0.hoverIcon] }) {
            guard safePath(icon), icon.lowercased().hasSuffix(".png"),
                  let size = try root.appendingPathComponent(icon).resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= 1024 * 1024 else { throw PluginPackageError("图标必须是包内不超过 1 MiB 的 PNG 文件。") }
        }
        let actions = manifest.declaredActions
        let reserved = Set(["context", "configure", "stop", "prepareClose", "inspect", "action.invoke", "action.result", "ready", "error", "windows.list", "windows.focus", "settings.patch", "settings.error"])
        func validActionField(_ id: String) -> Bool {
            // Signed official IPC already uses camel case (reminders.pauseToday, sourceID).
            // Keep the original lowercase grammar for IDs and third-party actions.
            if official == nil { return validID(id) }
            return id.count <= 100 && id.range(of: "^[a-z][a-zA-Z0-9]*(?:[.-][a-zA-Z0-9]+)*$", options: .regularExpression) != nil
        }
        guard !actions.isEmpty, actions.count <= 64, Set(actions.map(\.id)).count == actions.count,
              actions.contains(where: { $0.id == "open" }),
              actions.allSatisfy({ validActionField($0.id) && !reserved.contains($0.id) && !$0.id.hasPrefix("web.") &&
                  !$0.title.isEmpty && $0.title.count <= 100 && $0.input.count <= 64 &&
                  $0.input.keys.allSatisfy(validActionField) && $0.output.keys.allSatisfy(validActionField) &&
                  (manifest.runtime != "web" || $0.requiresUI) }),
              actions.first(where: { $0.id == "open" })?.input.isEmpty == true else {
            throw WebValidationError("invalid_action", "actions", "需要无参数的 open 动作，动作 ID 唯一且合法，Web 动作必须声明 requiresUI。")
        }
        // resolvedEntry already checked the runtime-specific Web and background contracts.
    }

    public static func prepare(_ request: PluginInstallRequest, stagingRoot: URL) throws -> PreparedPlugin {
        try prepareForValidation(request, stagingRoot: stagingRoot, targetPlatform: platform)
    }

    /// For author tools validating a package for a particular architecture. Installation always
    /// calls prepare(), which selects the host architecture and never accepts a caller override.
    public static func prepareForValidation(_ request: PluginInstallRequest, stagingRoot: URL, targetPlatform: String) throws -> PreparedPlugin {
        guard ["zbox", "zhplugin"].contains(request.file.pathExtension.lowercased()) else {
            throw PluginPackageError("请选择 .zbox 轻应用包。 / Select a .zbox light app package.")
        }
        guard ["macos-arm64", "macos-x86_64", "windows-x86_64"].contains(targetPlatform) else {
            throw WebValidationError("unsupported_platform", "platforms", "请选择 macos、macos-arm64、macos-x86_64 或 windows-x86_64。")
        }
        return try prepare(request, stagingRoot: stagingRoot, official: nil, targetPlatform: targetPlatform)
    }

    public static func prepareOfficial(file: URL, release: OfficialRelease, stagingRoot: URL) throws -> PreparedPlugin {
        try release.checkEligibility()
        let expected = PluginRelease(id: release.id, version: release.version, downloadURL: release.downloadURL, sha256: release.sha256)
        return try prepare(PluginInstallRequest(file: file, release: expected), stagingRoot: stagingRoot, official: release, targetPlatform: platform)
    }

    private static func prepare(_ request: PluginInstallRequest, stagingRoot: URL, official: OfficialRelease?, targetPlatform: String) throws -> PreparedPlugin {
        let fm = FileManager.default
        let info = try request.file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize, size > 0, size <= maxArchiveBytes else {
            throw PluginPackageError("轻应用包为空或超过 128 MiB。")
        }
        if let official, official.bytes != size {
            throw PluginPackageError("轻应用包大小与签名目录不一致。 / Package size does not match the signed catalog.")
        }
        // Work on a private snapshot: hash and extraction must see the same bytes.
        let root = stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var keep = false
        defer { if !keep { try? fm.removeItem(at: root) } }
        let archiveURL = root.appendingPathComponent("package.zbox")
        let handle = try FileHandle(forReadingFrom: request.file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxArchiveBytes + 1) ?? Data()
        guard data.count == size else { throw PluginPackageError("读取轻应用包失败，文件可能正在变化。") }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if let release = request.release, digest != release.sha256.lowercased() {
            throw PluginPackageError("下载轻应用包的 SHA-256 与目录记录不一致。")
        }
        try data.write(to: archiveURL)
        let payload = root.appendingPathComponent("payload", isDirectory: true)
        try fm.createDirectory(at: payload, withIntermediateDirectories: true)
        let archive = try Archive(url: archiveURL, accessMode: .read)
        var paths = Set<String>(), entries: [Entry] = [], expanded: UInt64 = 0
        for entry in archive {
            let path = entry.type == .directory && entry.path.hasSuffix("/") ? String(entry.path.dropLast()) : entry.path
            let key = path.precomposedStringWithCanonicalMapping.lowercased()
            guard safePath(path), entry.type != .symlink, paths.insert(key).inserted,
                  entries.count < maxEntries, entry.uncompressedSize <= UInt64(maxExpandedBytes) else {
                throw PluginPackageError("轻应用包包含非法路径、链接、重复文件或过多文件。")
            }
            expanded += entry.uncompressedSize
            guard expanded <= maxExpandedBytes else { throw PluginPackageError("轻应用包展开后超过 256 MiB。") }
            entries.append(entry)
        }
        // Consumer extraction never creates symlinks or honors archive permissions.
        for entry in entries {
            let destination = payload.appendingPathComponent(entry.path)
            if entry.type == .directory { try fm.createDirectory(at: destination, withIntermediateDirectories: true); continue }
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let executable = (entry.fileAttributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
            guard fm.createFile(atPath: destination.path, contents: nil, attributes: [.posixPermissions: executable & 0o111 == 0 ? 0o644 : 0o755]) else { throw PluginPackageError("无法创建轻应用文件。") }
            let file = try FileHandle(forWritingTo: destination)
            defer { try? file.close() }
            var written: UInt64 = 0
            let checksum = try archive.extract(entry, bufferSize: 65_536) { chunk in
                written += UInt64(chunk.count)
                guard written <= entry.uncompressedSize else { throw PluginPackageError("轻应用文件展开大小异常。") }
                try file.write(contentsOf: chunk)
            }
            guard written == entry.uncompressedSize, checksum == entry.checksum else { throw PluginPackageError("轻应用文件校验失败。") }
        }
        let manifestURL = payload.appendingPathComponent("manifest.json")
        guard (try manifestURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 65_536 else { throw PluginPackageError("manifest.json 超过 64 KiB。") }
        let manifest = try decodeManifest(Data(contentsOf: manifestURL))
        try validate(manifest, in: payload, official: official, targetPlatform: targetPlatform)
        if let release = request.release, release.id != manifest.id || release.version != manifest.version {
            throw PluginPackageError("轻应用 ID 或版本与目录记录不一致。")
        }
        if manifest.runtime == "native" {
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: payload.appendingPathComponent(manifest.entry).path)
            if official != nil { try OfficialPublisher.validate(manifest, in: payload) }
        } else if official == nil {
            let files = entries.filter { $0.type == .file }
            if manifest.schemaVersion == 3 {
                if manifest.platforms?.contains("windows-x86_64") == true {
                    // Windows counts implicit parent directories too. An archive cannot
                    // spell the same directory differently in two file paths.
                    var nodes = [String: String]()
                    for entry in entries {
                        let path = entry.path.hasSuffix("/") ? String(entry.path.dropLast()) : entry.path
                        guard WebResource.windowsPath(path) else {
                            throw WebValidationError("invalid_path", path, "请使用 Windows 和 macOS 都支持的文件名。")
                        }
                        var name = ""
                        for part in path.split(separator: "/") {
                            if !name.isEmpty { name += "/" }
                            name += part
                            let key = name.precomposedStringWithCanonicalMapping.uppercased()
                            if let prior = nodes[key], !prior.utf8.elementsEqual(name.utf8) {
                                throw WebValidationError("invalid_path", path, "请统一文件和目录名的大小写及 Unicode 形式。")
                            }
                            nodes[key] = name
                            guard nodes.count <= maxEntries else {
                                throw WebValidationError("too_large", path, "跨平台包的文件和目录合计不能超过 4096 项。")
                            }
                        }
                    }
                }
                let names = Set(files.map(\.path))
                for name in [manifest.entry, manifest.icon, manifest.hoverIcon, "manifest.json"].compactMap({ $0 }) where !names.contains(name) {
                    throw WebValidationError("missing_file", name, "请检查 ZIP 内文件名称，包括大小写。")
                }
            }
            for file in files {
                let url = payload.appendingPathComponent(file.path)
                try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
                if manifest.schemaVersion == 3 {
                    try WebResource.validate(path: file.path, data: Data(contentsOf: url, options: .mappedIfSafe),
                                             icon: file.path == manifest.icon || file.path == manifest.hoverIcon)
                }
            }
        }
        // PreparedPlugin owns this directory until the runtime commits its payload.
        try fm.removeItem(at: archiveURL)
        keep = true
        return PreparedPlugin(root: root, manifest: manifest, sha256: digest, archiveBytes: Int64(size))
    }
}
