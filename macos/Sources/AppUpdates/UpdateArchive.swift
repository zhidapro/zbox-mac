import Foundation
import CryptoKit
import ZIPFoundation
import ToolboxCore

public enum UpdateArchive {
    public static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process(); process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        let output = Pipe(); process.standardOutput = output; process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError("更新校验或安装失败：\(String(data: data, encoding: .utf8) ?? executable)") }
        return String(data: data, encoding: .utf8) ?? ""
    }
    public static func prepare(file: URL, release: AppRelease, directory: URL, currentApp: URL) throws -> URL {
        let fm = FileManager.default
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard data.count == release.bytes, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == release.sha256.lowercased() else {
            throw UpdateError("下载文件校验失败，请重新下载。 / Download checksum mismatch.")
        }
        let zip = try Archive(url: file, accessMode: .read)
        var expanded: UInt64 = 0, count = 0
        var paths = Set<String>()
        for entry in zip {
            count += 1; expanded += entry.uncompressedSize
            let path = entry.path.hasSuffix("/") ? String(entry.path.dropLast()) : entry.path
            guard count <= 20000, expanded <= 1536 * 1024 * 1024,
                  entry.type != .symlink, !path.hasPrefix("/"), !path.contains("\\"), !path.contains(":"),
                  !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }),
                  paths.insert(path.lowercased()).inserted,
                  path == "zBox.app" || path.hasPrefix("zBox.app/") || path == "__MACOSX" || path.hasPrefix("__MACOSX/") else {
                throw UpdateError("更新压缩包包含无效路径或超出限制。 / Invalid update archive.")
            }
        }
        // ditto preserves executable modes and macOS bundle metadata after path validation.
        _ = try run("/usr/bin/ditto", ["-x", "-k", file.path, directory.path])
        let app = directory.appendingPathComponent("zBox.app")
        guard let bundle = Bundle(url: app), let current = Bundle(url: currentApp),
              bundle.bundleIdentifier == current.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == release.version,
              let executable = bundle.executableURL, fm.isExecutableFile(atPath: executable.path) else {
            throw UpdateError("更新应用的身份或版本不匹配。 / Application identity mismatch.")
        }
        _ = try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        func team(_ url: URL) throws -> String? {
            try run("/usr/bin/codesign", ["-d", "--verbose=4", url.path]).split(separator: "\n").first(where: { $0.hasPrefix("TeamIdentifier=") }).map(String.init)
        }
        if let currentTeam = try team(currentApp), currentTeam != "TeamIdentifier=not set" {
            guard try team(app) == currentTeam else { throw UpdateError("更新签名与当前发行者不一致。 / Update publisher mismatch.") }
        }
        try CodeIdentity.validateUpdate(current: currentApp, candidate: app)
        return app
    }
}
