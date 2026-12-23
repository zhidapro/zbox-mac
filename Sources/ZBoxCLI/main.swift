import Foundation
import ToolboxCore
import PluginPackages

private let usage = """
zbox create <folder> --web
zbox validate <folder|package> [--target macos|macos-arm64|macos-x86_64|windows-x86_64] [--host-version x.y.z]
zbox inspect <package>
zbox pack <folder> --output <file.zbox>
zbox dev <folder|package> [--host /Applications/zBox.app]
All commands accept --json. Only the local distribution channel is supported.
"""

private struct Command {
    let action: String
    let input: URL
    var options = [String: String]()
    private static let fm = FileManager.default
    private static let environment = ProcessInfo.processInfo.environment

    init(_ input: [String]) throws {
        var args = input.filter { $0 != "--json" }
        let badArguments = WebValidationError("usage", "arguments", usage)
        guard args.count >= 2 else { throw badArguments }
        action = args.removeFirst()
        self.input = URL(fileURLWithPath: args.removeFirst()).standardizedFileURL
        let commands = ["create", "dev", "validate", "pack", "inspect"]
        guard commands.contains(action) else { throw badArguments }
        while !args.isEmpty {
            let flag = args.removeFirst()
            guard options[flag] == nil else { throw badArguments }
            if action == "create", flag == "--web" { options[flag] = ""; continue }
            let common = ["--target", "--host-version", "--channel"]
            guard !args.isEmpty, (common.contains(flag) && action != "create") ||
                    (flag == "--output" && action == "pack") || (flag == "--host" && action == "dev") else { throw badArguments }
            options[flag] = args.removeFirst()
        }
        guard action != "pack" || options["--output"] != nil else { throw badArguments }
        guard (options["--channel"] ?? "local") == "local" else {
            throw WebValidationError("unsupported_channel", "--channel", "仅支持本地导入 local。")
        }
    }

    private func create() throws -> [String: Any] {
        let fm = Self.fm
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let sdk = Self.environment["ZBOX_SDK_ROOT"].map { URL(fileURLWithPath: $0) } ?? executable.deletingLastPathComponent()
        let template = sdk.appendingPathComponent("Examples/text-cleaner")
        guard !fm.fileExists(atPath: input.path) else { throw CocoaError(.fileWriteFileExists) }
        guard fm.fileExists(atPath: template.appendingPathComponent("manifest.json").path) else {
            throw WebValidationError("missing_template", "Examples/text-cleaner", "请保留 SDK 的 Examples 目录，或设置 ZBOX_SDK_ROOT。")
        }
        try fm.copyItem(at: template, to: input)
        return ["folder": input.path, "next": "请修改 manifest.json 的 id、name 和 publisher.name。 / Use your own ID, name and publisher."]
    }

    private func preview(_ file: URL, root: URL) throws {
        let app = options["--host"] ?? Self.environment["ZBOX_DEV_HOST"] ?? "/Applications/zBox.app"
        let host = URL(fileURLWithPath: app).appendingPathComponent("Contents/MacOS/zbox-host")
        guard Self.fm.isExecutableFile(atPath: host.path) else {
            throw WebValidationError("host_missing", "--host", "请指定支持离线预览的 zBox.app。", actual: app)
        }
        let process = Process()
        process.executableURL = host
        var env = Self.environment.filter { !$0.key.hasPrefix("TOOLBOX_") && !$0.key.hasPrefix("ZBOX_") }
        env["TOOLBOX_DATA_ROOT"] = root.appendingPathComponent("preview").path
        env["ZBOX_DEV_PACKAGE"] = file.path
        process.environment = env
        process.standardOutput = FileHandle.standardError
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw WebValidationError("preview_failed", "--host", "开发宿主异常退出。") }
    }

    func run() throws -> [String: Any] {
        if action == "create" { return try create() }
        let fm = Self.fm
        let source = input.resolvingSymlinksInPath()
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let file: URL
        let directory = try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        if directory {
            guard action != "inspect" else { throw WebValidationError("usage", "inspect", "请选择归档文件。") }
            file = root.appendingPathComponent("snapshot.zbox")
            try AuthorArchive.write(source, to: file)
        } else {
            guard action != "pack" else { throw WebValidationError("usage", "pack", "请选择载荷目录。") }
            file = source
        }
        let target = options["--target"] ?? "macos"
        let platform = target == "macos" ? PluginPackage.platform : target
        let prepared = try PluginPackage.prepareForValidation(PluginInstallRequest(file: file), stagingRoot: root,
                                                               targetPlatform: platform)
        let manifest = prepared.manifest
        let version = options["--host-version"] ?? Manifest.offlineWebHosts[target] ?? Manifest.minimumOfflineWebHost
        if let issue = PluginCompatibility.issue(manifest, hostVersion: version, platform: platform) {
            throw WebValidationError("incompatible_host", "--host-version", issue, actual: version)
        }
        var report: [String: Any] = ["id": manifest.id, "version": manifest.version ?? "",
            "bytes": prepared.archiveBytes, "sha256": prepared.sha256, "runtime": manifest.runtime,
            "target": target, "platforms": manifest.platforms ?? [],
            "minimumHostVersion": manifest.hostRange(for: platform).minimum ?? "", "capabilities": manifest.capabilities,
            "source": "local", "publisherVerified": false]
        if action == "inspect" {
            report["manifest"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest))
        } else if action == "pack" {
            let out = URL(fileURLWithPath: options["--output"]!).standardizedFileURL
            let resolved = out.resolvingSymlinksInPath()
            guard out.pathExtension == "zbox", resolved.path != source.path, !resolved.path.hasPrefix(source.path + "/") else {
                throw WebValidationError("invalid_output", "--output", "请在载荷目录外输出小写 .zbox 文件。")
            }
            try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contentsOf: file, options: .mappedIfSafe).write(to: out, options: .atomic)
            report["file"] = out.path
        } else if action == "dev" {
            guard platform != "windows-x86_64", manifest.runtime == "web", manifest.schemaVersion == 3 else {
                throw WebValidationError("unsupported_preview", "runtime", "本机预览仅支持 macOS v3 离线 Web 包。")
            }
            try preview(file, root: root)
        }
        return report
    }
}

private func output(_ value: [String: Any]) {
    let options: JSONSerialization.WritingOptions = CommandLine.arguments.contains("--json") ? [.sortedKeys] : [.prettyPrinted, .sortedKeys]
    if let data = try? JSONSerialization.data(withJSONObject: value, options: options) { print(String(decoding: data, as: UTF8.self)) }
}

if CommandLine.arguments.count < 2 || CommandLine.arguments.contains("--help") {
    print(usage)
} else {
    do { output(try Command(Array(CommandLine.arguments.dropFirst())).run()) }
    catch {
        let issue = error as? WebValidationError ?? WebValidationError("invalid_package", "package", error.localizedDescription)
        if CommandLine.arguments.contains("--json") {
            var message = ["code": issue.code, "field": issue.field, "suggestion": issue.suggestion]
            message["actual"] = issue.actual
            output(["error": message])
        } else { FileHandle.standardError.write(Data((issue.localizedDescription + "\n").utf8)) }
        exit(1)
    }
}
