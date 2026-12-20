import AppKit
import ToolboxCore
import PluginPackages
import Darwin

struct PluginState: Codable {
    var installed: Bool
    var enabled: Bool
    var packagePath: String?
    var version: String?
    var sha256: String?
    var clipboardCollectionApproved: Bool?
    var transaction: UUID?
}

final class PluginRun {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    let directory: URL
    var channel: Channel!
    var ready = false
    var queued: [Message] = []
    var replies: [String: (Message) -> Void] = [:]
    var timers: [String: DispatchWorkItem] = [:]
    var stopping = false
    var usageOpenRequests: Set<String> = []
    var windowPresented = false
    private var outputEnded = false
    private var exitStatus: Int32?
    private var finalized = false
    private var stopID: String?
    private var stopCompletions: [() -> Void] = []
    private let idleTimeout: TimeInterval?
    private var idleTimer: Timer?
    var onEvent: ((Message) -> Void)?
    var onExit: ((Int32) -> Void)?
    init(entry: URL, directory: URL, windowStateDirectory: URL, idleTimeout: TimeInterval? = nil) throws {
        self.directory = directory; self.idleTimeout = idleTimeout
        process.executableURL = entry; process.standardInput = input; process.standardOutput = output
        process.standardError = FileHandle.standardError
        process.environment = ProcessInfo.processInfo.environment.merging(["TOOLBOX_WINDOW_STATE_DIRECTORY": windowStateDirectory.path]) { _, new in new }
        channel = Channel(input: output.fileHandleForReading, output: input.fileHandleForWriting)
        try process.run()
        // Parent holds only its own pipe ends. EOF remains meaningful when either side dies.
        try? input.fileHandleForReading.close(); try? output.fileHandleForWriting.close()
        process.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self else { return }
                self.exitStatus = process.terminationStatus
                self.finishExit()

            }
        }
        channel.read(onMessage: { [weak self] message in self?.received(message) }, onEnd: { [weak self] in
            self?.outputEnded = true
            if self?.process.isRunning == true { self?.process.terminate() }
            self?.finishExit()
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, !ready, process.isRunning else { return }; process.terminate()
        }
    }
    private func finishExit() {
        // EOF is queued after every decoded reply; process termination alone does not drain stdout.
        guard outputEnded, let exitStatus, !finalized else { return }; finalized = true
        idleTimer?.invalidate(); idleTimer = nil
        timers.values.forEach { $0.cancel() }; timers.removeAll()
        let callbacks = replies; replies.removeAll()
        callbacks.forEach { id, callback in callback(Message("error", id: id, ["code": "plugin_exited"])) }
        onExit?(exitStatus)
        let completions = stopCompletions; stopCompletions.removeAll(); completions.forEach { $0() }
    }
    func received(_ message: Message) {
        guard !stopping || message.id == stopID else { return }
        defer { scheduleIdleStop() }
        if message.action == "ready" {
            ready = true; queued.forEach { channel.send($0) }; queued.removeAll()
        }
        onEvent?(message)
        if let callback = replies[message.id] {
            if !["overlay.ready", "pin.request"].contains(message.action) {
                replies.removeValue(forKey: message.id); timers.removeValue(forKey: message.id)?.cancel()
            }
            callback(message)
        }
    }
    func send(_ message: Message, timeout: Double? = 15, reply: ((Message) -> Void)? = nil) {
        guard queued.count < 32, replies.count < 64 else {
            reply?(Message("error", id: message.id, ["code": "busy"])); return
        }
        if let reply {
            idleTimer?.invalidate(); idleTimer = nil
            replies[message.id] = reply
            if let timeout {
            let timer = DispatchWorkItem { [weak self] in
                guard let self, let callback = replies.removeValue(forKey: message.id) else { return }
                timers.removeValue(forKey: message.id)
                callback(Message("error", id: message.id, ["code": "timeout"]))
                scheduleIdleStop()
            }
            timers[message.id] = timer; DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timer)
            }
        }
        if ready { channel.send(message) } else { queued.append(message) }
    }
    private func scheduleIdleStop() {
        guard let idleTimeout, idleTimer == nil, ready, replies.isEmpty, !windowPresented, !stopping, !finalized else { return }
        let timer = Timer(timeInterval: idleTimeout, repeats: false) { [weak self] _ in
            guard let self else { return }
            idleTimer = nil
            guard replies.isEmpty, !windowPresented, !stopping, process.isRunning else { return }
            // A new request can start the replacement while this run drains its stop reply.
            stop { [self] in withExtendedLifetime(self) {} }
        }
        idleTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func stop(forUpdate: Bool = false, completion: @escaping () -> Void) {
        guard !finalized else { completion(); return }
        stopCompletions.append(completion)
        guard process.isRunning else { finishExit(); return }
        guard !stopping else { return }; stopping = true
        idleTimer?.invalidate(); idleTimer = nil
        let pending = replies; replies.removeAll()
        timers.values.forEach { $0.cancel() }; timers.removeAll(); queued.removeAll()
        pending.forEach { id, callback in callback(Message("cancelled", id: id, ["code": forUpdate ? "updating" : "stopped"])) }
        if forUpdate {
            // Legacy light apps can present their own confirmation even for a stop message.
            process.terminate()
        } else {
            let request = Message("stop"); stopID = request.id
            send(request, timeout: 2) { [weak self] _ in
                guard let self else { return }
                if process.isRunning { process.terminate() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, process.isRunning else { return }; kill(process.processIdentifier, SIGKILL)
        }
    }
    deinit { try? input.fileHandleForWriting.close() }
}

final class PluginRuntime {
    let dataRoot: URL
    let hostVersion: String
    let usage: UsageStore
    var usageError: String?
    var usageChanged: (() -> Void)?
    private var usageTimer: Timer?
    let sessionRoot: URL
    let defaults: URL
    let development: URL?
    var states: [String: PluginState] = [:]
    var runs: [String: PluginRun] = [:]
    var launchFailures: [String: String] = [:]
    private var uninstallFailures: [String: String] = [:]
    var failures: [String: String] { launchFailures.merging(uninstallFailures) { _, removal in removal } }
    // Installation must not execute background actions, even when their preference defaults on.
    var deferredBackgroundStarts: Set<String> = []
    var automaticUpdateFailures: [String: String] = [:]
    var context = ["theme": "system", "language": "zh-CN"]
    var changed: (() -> Void)?
    var processChanged: ((String) -> Void)?
    var event: ((String, Message) -> Void)?
    var manifests: [String: Manifest] = [:]
    private(set) var bundledUpdateProgress: (completed: Int, total: Int)?
    private let installationQueue = DispatchQueue(label: "zbox.plugin.install", qos: .userInitiated)
    private(set) var changingPackages: Set<String> = []
    private var webContainerVerified = false
    var names: [String: String] {
        var names = HostTools.names.merging(["dev.native": "原生测试轻应用", "dev.web": "Web 测试轻应用"]) { old, _ in old }
            .merging(manifests.mapValues(\.name)) { _, installed in installed }
        // Installed packages update independently; normalize the legacy display name without rewriting them.
        if names["official.pin"] == "屏幕贴图" { names["official.pin"] = HostTools.names["official.pin"] }
        if names["official.calendar"] == "日历" { names["official.calendar"] = HostTools.names["official.calendar"] }
        names["official.recorder"] = context["language"] == "en" ? "Voice Recorder" : "录音机"
        names["official.input-source"] = context["language"] == "en" ? "Input Switch" : "输入法切换"
        names["official.translator"] = context["language"] == "en" ? "Translator" : "外语翻译"
        names["official.image-workbench"] = context["language"] == "en" ? "Image Studio" : "图像处理"
        for id in ["official.sql", "official.timestamp", "official.network-assistant", "official.hot-news", "official.prompt-library"] {
            if let app = HostTools.byID[id] { names[id] = context["language"] == "en" ? app.english : app.name }
        }
        names["official.wechat-editor"] = context["language"] == "en" ? "WeChat Formatter" : "公众号排版"
        names["official.notes-export"] = context["language"] == "en" ? "Export Notes" : "导出备忘录"
        return names
    }

    init(dataRootOverride: URL? = nil, bundledRoot: URL? = nil, hostVersionOverride: String? = nil, startUsageTimer: Bool = true) throws {
        hostVersion = hostVersionOverride ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.0"
        let env = ProcessInfo.processInfo.environment
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let legacy = support.appendingPathComponent("ZhidaToolsPrototype")
        let current = support.appendingPathComponent("zBox")
        if dataRootOverride == nil, env["TOOLBOX_DATA_ROOT"] == nil, !FileManager.default.fileExists(atPath: current.path), FileManager.default.fileExists(atPath: legacy.path) {
            try FileManager.default.moveItem(at: legacy, to: current)
        }
        dataRoot = dataRootOverride ?? env["TOOLBOX_DATA_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? current
        sessionRoot = dataRoot.appendingPathComponent("sessions", isDirectory: true)
        defaults = bundledRoot ?? Bundle.main.resourceURL!.appendingPathComponent("Bundled", isDirectory: true)
        development = env["TOOLBOX_FIXTURES"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true)
        usage = try UsageStore(url: dataRoot.appendingPathComponent("usage-statistics.sqlite"))
        // Session artifacts are transient and never restored as history after a restart.
        try? FileManager.default.removeItem(at: sessionRoot)
        try FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let registry = dataRoot.appendingPathComponent("registry.json")
        if FileManager.default.fileExists(atPath: registry.path) {
            states = try JSONDecoder().decode([String: PluginState].self, from: Data(contentsOf: registry))
        }
        let transactions = dataRoot.appendingPathComponent(".package-transactions")
        if FileManager.default.fileExists(atPath: transactions.path) {
            for folder in try FileManager.default.contentsOfDirectory(at: transactions, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
                let id = folder.lastPathComponent
                guard PluginPackage.validID(id) else { throw WireError.invalid }
                try PackageTransaction(root: dataRoot, id: id).recover(lastCommit: states[id]?.transaction)
            }
        }
        if FileManager.default.fileExists(atPath: registry.path) {
            try migratePackages()
        } else {
            for id in OfficialTools.preinstalled { try install(id) }
        }
        for (id, state) in states where state.installed {
            do {
                if let path = state.packagePath {
                    guard PluginPackage.safePath(path), path.hasPrefix("plugins/\(id)/"), PluginPackage.validID(id) else { throw WireError.invalid }
                }
                let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: package(id).appendingPathComponent("manifest.json")))
                guard manifest.id == id else { throw WireError.invalid }
                _ = try manifest.resolvedEntry(in: package(id))
                if !id.hasPrefix("official."), !id.hasPrefix("dev.") { try PluginPackage.validate(manifest, in: package(id)) }
                if let issue = PluginCompatibility.issue(manifest, hostVersion: hostVersion) { launchFailures[id] = "此轻应用可能不可用：" + issue }
                manifests[id] = manifest
            } catch { launchFailures[id] = "轻应用文件无效或缺失，请重新导入：\(error.localizedDescription)" }
        }
        // Update before registering shortcuts or starting any enabled background plugins.
        for id in bundledUpdateIDs {
            do { try install(id, enabled: states[id]?.enabled == true) }
            catch { automaticUpdateFailures[id] = error.localizedDescription }
        }
        // Register newly bundled apps without reviving legacy uninstall records or opting into their features.
        for id in HostTools.ids where states[id] == nil && FileManager.default.fileExists(atPath: defaults.appendingPathComponent(id + "/manifest.json").path) {
            do { try install(id) }
            catch { NSLog("Could not register bundled light app %@: %@", id, error.localizedDescription) }
        }
        if startUsageTimer { scheduleUsageCheckpoints() }
    }
    func scheduleUsageCheckpoints() {
        usageTimer?.invalidate()
        usageTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.recordUsage(clockTick: true) { try $0.checkpoint() }
        }
    }
    deinit { usageTimer?.invalidate() }
    func recordUsage(clockTick: Bool = false, _ change: (UsageStore) throws -> Void) {
        let previous = usage.revision, previousError = usageError
        do { try change(usage); usageError = nil }
        catch { usageError = error.localizedDescription }
        if clockTick || usage.revision != previous || usageError != previousError { usageChanged?() }
    }
    func package(_ id: String) -> URL {
        if let path = states[id]?.packagePath { return dataRoot.appendingPathComponent(path, isDirectory: true) }
        return dataRoot.appendingPathComponent("plugins/\(id)/current", isDirectory: true)
    }
    func compatibilityIssues(hostVersion: String, protocolVersion: Int = 1) -> [String] {
        manifests.values.filter { states[$0.id]?.installed == true }.compactMap { manifest in
            PluginCompatibility.issue(manifest, hostVersion: hostVersion, hostProtocol: protocolVersion).map { "\(manifest.name)：\($0)" }
        }.sorted()
    }
    private func migratePackages() throws {
        for (id, state) in states where state.installed {
            guard PluginPackage.validID(id) else { throw WireError.invalid }
            let relative = "plugins/\(id)/current"
            if state.packagePath == relative { continue }
            let source: URL?
            if let path = state.packagePath {
                guard PluginPackage.safePath(path), path.hasPrefix("plugins/\(id)/"), PluginPackage.validID(id) else { throw WireError.invalid }
                source = dataRoot.appendingPathComponent(path)
            } else {
                let directory = dataRoot.appendingPathComponent("plugins/\(id)")
                source = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))?
                    .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
                    .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }.first
            }
            guard let source else { launchFailures[id] = "轻应用文件缺失，请重新安装。"; continue }
            let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
            guard manifest.id == id else { throw WireError.invalid }
            _ = try manifest.resolvedEntry(in: source)
            try commitPackage(source, manifest: manifest, enabled: state.enabled, sha256: state.sha256)
            if source.standardizedFileURL.path != package(id).standardizedFileURL.path { try? FileManager.default.removeItem(at: source) }
        }
    }
    private func commitPackage(_ source: URL, manifest: Manifest, enabled: Bool, sha256: String? = nil, bundled: Bool = false) throws {
        let fm = FileManager.default, id = manifest.id
        guard PluginPackage.validID(id), runs[id] == nil else { throw WireError.invalid }
        let relative = "plugins/\(id)/current", destination = dataRoot.appendingPathComponent(relative)
        let previous = states[id].map { _ in package(id) }
        let tx = PackageTransaction(root: dataRoot, id: id)
        try tx.begin(lastCommit: states[id]?.transaction)
        defer { tx.discardUnjournaled() }
        let staging = tx.staged
        try fm.copyItem(at: source, to: staging)
        if states[id]?.installed == true, let previous,
           fm.fileExists(atPath: previous.path) {
            let old = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: previous.appendingPathComponent("manifest.json")))
            if old.runtime == "native" {
                if manifest.runtime == "web", bundled {
                    try BundledRuntimeMigration.validate(old: old, next: manifest, current: old.resolvedEntry(in: previous),
                        source: source, bundledRoot: defaults, container: webContainer)
                } else {
                    let legacyBundle = (old.entry as NSString).deletingLastPathComponent
                    let renamed = bundled && legacyBundle.hasSuffix(".app/Contents/MacOS")
                        && manifest.entry == legacyBundle + "/zbox-" + (id == "official.daily-reminder" ? "habit" : String(id.dropFirst("official.".count)))
                    guard manifest.runtime == "native", manifest.entry == old.entry || renamed else { throw CodeIdentity.Mismatch() }
                    try CodeIdentity.validateUpdate(current: old.resolvedEntry(in: previous), candidate: manifest.resolvedEntry(in: staging))
                }
            }
        }
        var settings: PluginSettingsFile?
        var changes = [String: String]()
        if states[id]?.installed != true, manifest.background != nil || id == "official.layout" {
            let file = try PluginSettingsFile(root: businessRoot(id))
            if id == "official.layout" { changes["hoverEnabled"] = "false" }
            else if let key = manifest.background?.enabledSetting {
                if id == "official.input-source" {
                    if states[id] == nil, file.values[key] == nil { changes[key] = "false" }
                } else if file.original != nil { changes[key] = "false" }
            }
            settings = file
        }
        var next = states
        next[id] = PluginState(installed: true, enabled: enabled, packagePath: relative, version: manifest.version, sha256: sha256)
        if id == "official.clipboard" {
            next[id]?.clipboardCollectionApproved = states[id]?.installed == true ? states[id]?.clipboardCollectionApproved : false
        }
        try tx.apply(.install, path: relative, settings: settings, changes: changes) { token in
            next[id]?.transaction = token
            try writeRegistry(next)
        }
        if states[id]?.installed != true, manifest.background != nil { deferredBackgroundStarts.insert(id) }
        states = next; manifests[id] = manifest; launchFailures[id] = nil; uninstallFailures[id] = nil
        automaticUpdateFailures[id] = nil
        if let previous, previous.standardizedFileURL.path != destination.standardizedFileURL.path, previous.standardizedFileURL.path != destination.deletingLastPathComponent().standardizedFileURL.path { try? fm.removeItem(at: previous) }
    }

    private func writeRegistry(_ values: [String: PluginState]) throws {
        try JSONEncoder().encode(values).write(to: dataRoot.appendingPathComponent("registry.json"), options: .atomic)
    }
    func persist() throws {
        try writeRegistry(states); changed?()
    }
    func install(_ id: String, enabled: Bool = true) throws {
        guard !changingPackages.contains(id), runs[id] == nil, HostTools.ids.contains(id) || ["dev.native", "dev.web"].contains(id) else { throw WireError.invalid }
        let source = (id.hasPrefix("dev.") ? development : defaults)?.appendingPathComponent(id, isDirectory: true)
        guard let source else { throw WireError.invalid }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        guard manifest.id == id else { throw WireError.invalid }
        _ = try manifest.resolvedEntry(in: source)
        if let issue = PluginCompatibility.issue(manifest, hostVersion: hostVersion) { throw PluginPackageError("安装存在不兼容风险，\(manifest.name)可能无法使用：\(issue)。请使用兼容的软件或轻应用版本。") }
        if manifest.runtime == "web" { try ensureWebContainer() }
        try commitPackage(source, manifest: manifest, enabled: enabled, bundled: !id.hasPrefix("dev.")); changed?()
    }

    func bundledUpdate(_ id: String) -> Manifest? {
        guard HostTools.ids.contains(id), states[id]?.installed == true,
              let data = try? Data(contentsOf: defaults.appendingPathComponent(id + "/manifest.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              let next = manifest.version.flatMap(PluginCompatibility.version),
              let current = PluginCompatibility.version(manifests[id]?.version ?? "0.0.0"), current.lexicographicallyPrecedes(next) else { return nil }
        return manifest
    }
    func updateBundled(_ id: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard bundledUpdateProgress == nil else { completion(.failure(PluginPackageError("正在升级轻应用，请稍后重试。 / App updates are in progress. Please try again later."))); return }
        performBundledUpdate(id, completion: completion)
    }
    var bundledUpdateIDs: [String] { HostTools.ids.filter { bundledUpdate($0) != nil } }
    @discardableResult
    func updateAllBundled(completion: @escaping ([String: Result<String, Error>]) -> Void) -> Bool {
        guard bundledUpdateProgress == nil else { return false }
        let ids = bundledUpdateIDs
        var results: [String: Result<String, Error>] = [:]
        bundledUpdateProgress = (0, ids.count); changed?()
        func next(_ index: Int) {
            guard index < ids.count else {
                bundledUpdateProgress = nil; changed?(); completion(results); return
            }
            performBundledUpdate(ids[index]) { [self] result in
                results[ids[index]] = result
                bundledUpdateProgress = (index + 1, ids.count); changed?()
                DispatchQueue.main.async { next(index + 1) }
            }
        }
        DispatchQueue.main.async { next(0) }
        return true
    }
    private func performBundledUpdate(_ id: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard let manifest = bundledUpdate(id) else { completion(.failure(PluginPackageError("没有可用的轻应用更新。"))); return }
        if let issue = PluginCompatibility.issue(manifest, hostVersion: hostVersion) { completion(.failure(PluginPackageError("更新存在不兼容风险：" + issue))); return }
        replacePackage(defaults.appendingPathComponent(id), manifest: manifest, bundled: true, completion: completion)
    }
    private func replacePackage(_ source: URL, manifest: Manifest, sha256: String? = nil, bundled: Bool = false, completion: @escaping (Result<String, Error>) -> Void) {
        let id = manifest.id, enabled = states[manifest.id]?.installed == true ? states[manifest.id]!.enabled : true
        guard changingPackages.insert(id).inserted else { completion(.failure(WireError.invalid)); return }
        let resume = bundled ? updateSessions()[id] : nil
        let commit = { [self] in
            let result = Result {
                _ = try manifest.resolvedEntry(in: source)
                if manifest.runtime == "web" { try ensureWebContainer() }
                try commitPackage(source, manifest: manifest, enabled: enabled, sha256: sha256, bundled: bundled)
                return id
            }
            changingPackages.remove(id)
            if let resume { resumeUpdateSessions([id: resume]) }
            changed?(); completion(result)
        }
        if bundled, let run = runs[id] {
            run.stop(forUpdate: true, completion: commit)
        } else if runs[id] != nil {
            prepare(id) { [self] allowed in
                guard allowed else { changingPackages.remove(id); completion(.failure(PluginPackageError("更新已取消，原版本及数据已保留。"))); return }
                stop(id, completion: commit)
            }
        } else { commit() }
    }

    // Resume processes that actually ran. Only reopen visible window-type apps, never replay capture actions.
    func updateSessions() -> [String: Bool] {
        return runs.reduce(into: [:]) { result, entry in
            guard HostTools.byID[entry.key] != nil, !entry.value.stopping else { return }
            result[entry.key] = HostTools.entry(entry.key) == .window && entry.value.windowPresented
        }
    }
    func resumeUpdateSessions(_ sessions: [String: Bool]) {
        restoreBackgroundApps()
        for (id, show) in sessions where HostTools.byID[id] != nil && states[id]?.installed == true && states[id]?.enabled == true {
            do {
                let run = try start(id)
                if show, HostTools.entry(id) == .window {
                    let values = manifests[id]?.runtime == "web" ? ["root": package(id).path] : [:]
                    run.send(Message("open", values))
                }
            } catch { launchFailures[id] = error.localizedDescription }
        }
    }
    func ensureWebContainer() throws {
        let container = webContainer
        let fm = FileManager.default
        guard !webContainerVerified || !fm.fileExists(atPath: container.path) else { return }
        let bundled = defaults.deletingLastPathComponent().appendingPathComponent("Components/WebContainer.app")
        let source = fm.fileExists(atPath: bundled.path) ? bundled : development?.appendingPathComponent("WebContainer.app")
        guard let source else { throw WireError.invalid }
        let marker = container.deletingLastPathComponent().appendingPathComponent("host-version")
        // Debug rebuilds can retain the host version while changing the container or its resources.
        // Compare the whole payload once per runtime, before launching any Web light app.
        if (try? String(contentsOf: marker, encoding: .utf8)) != hostVersion || !fm.contentsEqual(atPath: container.path, andPath: source.path) {
            try FileManager.default.createDirectory(at: container.deletingLastPathComponent(), withIntermediateDirectories: true)
            let staging = container.deletingLastPathComponent().appendingPathComponent(".container-" + UUID().uuidString)
            try FileManager.default.copyItem(at: source, to: staging)
            defer { try? FileManager.default.removeItem(at: staging) }
            if FileManager.default.fileExists(atPath: container.path) {
                try CodeIdentity.validateUpdate(current: container, candidate: staging)
                guard renameatx_np(AT_FDCWD, staging.path, AT_FDCWD, container.path, UInt32(RENAME_SWAP)) == 0 else { throw POSIXError(.EIO) }
            } else { try FileManager.default.moveItem(at: staging, to: container) }
            try hostVersion.write(to: marker, atomically: true, encoding: .utf8)
        }
        webContainerVerified = true
    }
    /// Local import and a future marketplace download share this entry point.
    /// Expensive validation/extraction stays off the UI queue; commits are serialized here.
    func importPackage(_ request: PluginInstallRequest, completion: @escaping (Result<String, Error>) -> Void) {
        let staging = dataRoot.appendingPathComponent(".install", isDirectory: true)
        installationQueue.async {
            let result = Result { try PluginPackage.prepare(request, stagingRoot: staging) }
            DispatchQueue.main.async { [self] in
                do {
                    let prepared = try result.get(), manifest = prepared.manifest
                    if manifest.runtime == "web" { try ensureWebContainer() }
                    if let issue = PluginCompatibility.issue(manifest, hostVersion: hostVersion) {
                        throw PluginPackageError("更新存在不兼容风险，\(manifest.name)可能无法使用：\(issue)。原版本及数据已保留。")
                    }
                    replacePackage(prepared.root.appendingPathComponent("payload"), manifest: manifest, sha256: prepared.sha256) { [prepared] result in
                        withExtendedLifetime(prepared) { completion(result) }
                    }
                } catch { completion(.failure(error)) }
            }
        }
    }
    var webContainer: URL { dataRoot.appendingPathComponent("components/WebContainer.app") }
    // Existing enabled installs already opted in before app availability and collection were separated.
    var clipboardCollectionApproved: Bool { states["official.clipboard"]?.clipboardCollectionApproved != false }
    func businessRoot(_ id: String) -> URL { dataRoot.appendingPathComponent("business/\(id)", isDirectory: true) }
    func start(_ id: String) throws -> PluginRun {
        guard !changingPackages.contains(id), states[id]?.installed == true, states[id]?.enabled == true, let installed = manifests[id] else { throw WireError.invalid }
        guard id != "official.clipboard" || clipboardCollectionApproved else { throw WireError.invalid }
        if let issue = PluginCompatibility.issue(installed, hostVersion: hostVersion) { throw PluginPackageError(issue) }
        if let run = runs[id], run.process.isRunning, !run.stopping { return run }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: package(id).appendingPathComponent("manifest.json")))
        guard manifest.id == id else { throw WireError.invalid }
        let resolved = try manifest.resolvedEntry(in: package(id))
        if manifest.runtime == "web" { try ensureWebContainer() }
        let entry: URL
        if manifest.runtime == "web" {
            guard let executable = Bundle(url: webContainer)?.executableURL else { throw WireError.invalid }
            entry = executable
        } else { entry = resolved }
        let directory = sessionRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let run = try PluginRun(entry: entry, directory: directory, windowStateDirectory: businessRoot(id).appendingPathComponent("window-state", isDirectory: true),
                                idleTimeout: id == "official.switch" ? 30 : nil)
        runs[id] = run; launchFailures[id] = nil; deferredBackgroundStarts.remove(id)
        run.onEvent = { [weak self, weak run] message in
            guard let self, let run, runs[id] === run else { return }
            switch message.action {
            case "opened", "pin.shown", "pin.empty", "usage.opened": run.windowPresented = true
            case "usage.closed": run.windowPresented = false
            case "ok" where id == "official.pin":
                if let hidden = message.values["hidden"] { run.windowPresented = hidden != "true" }
            default: break
            }
            if ["opened", "overlay.ready", "pin.shown", "pin.empty", "usage.opened"].contains(message.action),
               run.usageOpenRequests.insert(message.id).inserted {
                recordUsage { try $0.opened(id, name: self.names[id] ?? id) }
            } else if ["activated", "arranged", "usage.performed"].contains(message.action), run.usageOpenRequests.insert(message.id).inserted {
                recordUsage { try $0.performed(id, name: self.names[id] ?? id) }
            } else if message.action == "usage.closed" {
                recordUsage { try $0.closed(id) }
            }
            event?(id, message)
        }
        run.onExit = { [weak self, weak run] status in
            guard let self, let run else { return }
            try? FileManager.default.removeItem(at: run.directory)
            guard runs[id] === run else { return }
            recordUsage { try $0.closed(id) }
            if status != 0 && !run.stopping { launchFailures[id] = "轻应用异常退出，可重新打开（\(status)）" }
            runs[id] = nil; processChanged?(id)
        }
        run.send(Message("context", context))
        if manifest.runtime == "web" || manifest.background != nil || ["official.screenshot", "official.recording", "official.colorpicker", "official.recorder", "official.notes-export", "official.network-assistant", "official.hot-news", "official.prompt-library"].contains(id) {
            run.send(Message("settings", settingsValues(id)))
        }
        if OfficialTools.utilities.contains(id) {
            run.send(Message("configure", ["tool": id, "data": businessRoot(id).path]))
        }
        processChanged?(id); return run
    }
    func prepare(_ id: String, decision: String? = nil, completion: @escaping (Bool) -> Void) {
        guard manifests[id]?.runtime == "web" || manifests[id]?.preparesClose == true || id == "official.reply", let run = runs[id] else { completion(true); return }
        run.send(Message("prepareClose", decision.map { ["decision": $0] } ?? [:]), timeout: nil) { message in
            completion(message.action == "close.prepared" && message.values["allowed"] == "true")
        }
    }
    func stop(_ id: String, completion: @escaping () -> Void) {
        guard let run = runs[id] else { completion(); return }
        run.stop(completion: completion)
    }
    func setEnabled(_ id: String, _ enabled: Bool, decision: String? = nil, completion: @escaping (Bool) -> Void) {
        guard !changingPackages.contains(id), states[id]?.installed == true else { completion(false); return }
        func saveState() -> Bool {
            guard var updated = states[id], updated.installed else { return false }
            updated.enabled = enabled
            if enabled, id == "official.clipboard" { updated.clipboardCollectionApproved = true }
            var next = states
            do {
                if enabled, id == "official.layout" {
                    let tx = PackageTransaction(root: dataRoot, id: id)
                    try tx.begin(lastCommit: updated.transaction)
                    defer { tx.discardUnjournaled() }
                    let settings = try PluginSettingsFile(root: businessRoot(id))
                    try tx.apply(.settings, path: updated.packagePath ?? "plugins/\(id)/current", settings: settings, changes: ["hoverEnabled": "true"]) { token in
                        updated.transaction = token; next[id] = updated
                        try writeRegistry(next)
                    }
                } else {
                    next[id] = updated
                    try writeRegistry(next)
                }
                states = next
                if enabled { deferredBackgroundStarts.remove(id); launchFailures[id] = nil; uninstallFailures[id] = nil }
                changed?(); return true
            } catch {
                launchFailures[id] = error.localizedDescription
                return false
            }
        }
        if enabled {
            guard saveState() else { completion(false); return }
            if id == "official.layout" { runs[id]?.send(Message("settings")) }
            completion(true); return
        }
        prepare(id, decision: decision) { [weak self] allowed in
            guard let self, allowed else { completion(false); return }
            // Reject new actions and release hotkeys as soon as close is approved.
            guard saveState() else { completion(false); return }
            stop(id) { completion(true) }
        }
    }
    func uninstall(_ id: String, decision: String? = nil, completion: @escaping (Bool) -> Void) {
        guard states[id]?.installed == true, PluginPackage.validID(id), changingPackages.insert(id).inserted else { completion(false); return }
        prepare(id, decision: decision) { [self] allowed in
            guard allowed else { changingPackages.remove(id); completion(false); return }
            stop(id) { [self] in
                do {
                    let tx = PackageTransaction(root: dataRoot, id: id)
                    try tx.begin(lastCommit: states[id]?.transaction)
                    defer { tx.discardUnjournaled() }
                    var next = states
                    next[id]?.enabled = false
                    next[id]?.installed = false
                    try tx.apply(.uninstall, path: states[id]?.packagePath ?? "plugins/\(id)/current", settings: nil, changes: [:]) { token in
                        next[id]?.transaction = token
                        try writeRegistry(next)
                    }
                    states = next; manifests[id] = nil; launchFailures[id] = nil; uninstallFailures[id] = nil; automaticUpdateFailures[id] = nil
                    changingPackages.remove(id); changed?(); completion(true)
                } catch {
                    uninstallFailures[id] = (context["language"] == "en" ? "Could not uninstall the light app: " : "轻应用卸载失败：") + error.localizedDescription
                    changingPackages.remove(id); changed?(); completion(false)
                }
            }
        }
    }
    func broadcast(_ values: [String: String]) {
        context = values; runs.values.forEach { $0.send(Message("context", values)) }
    }
    func settingsValues(_ id: String) -> [String: String] {
        let store = UserModelStore(plugin: id, root: businessRoot(id))
        var settings = (try? store.settings()) ?? [:]
        if id == "official.input-source", settings["automaticSwitching"] == nil { settings["automaticSwitching"] = "true" }
        if manifests[id]?.web?.userConfiguredModels == true {
            do {
                try store.migrateTranslator(); settings = try store.settings()
                let models = try UserModelStore.configuration(settings).models
                let publicModels = models.map { $0.pageValue(keyAvailable: $0.credential.map { PluginCredentials.contains(id, $0) } ?? false) }
                settings[UserModelStore.settingsKey] = String(data: try JSONSerialization.data(withJSONObject: publicModels), encoding: .utf8)
            } catch { settings[UserModelStore.settingsKey] = "[]"; settings["channels"] = ""; settings["modelConfigurationError"] = "true" }
        } else { settings.removeValue(forKey: UserModelStore.settingsKey) }
        settings.removeValue(forKey: "retiredModelCredentials")
        for name in Set(manifests[id]?.web?.requestEndpoints?.compactMap(\.credential) ?? []) {
            settings["credential." + name] = String(PluginCredentials.contains(id, name))
        }
        return settings
    }
    /// Transport-independent action dispatch for UI extensions and future CLI/Agent adapters.
    /// This does not expose a socket, execute a shell, or bypass installed/enabled checks.
    func invokeAction(_ request: PluginInvocation, forAgent: Bool, userInitiated: Bool = false, completion: @escaping (PluginActionResult) -> Void) {
        func fail(_ code: String, _ message: String) { completion(PluginActionResult(request: request, code: code, message: message)) }
        guard let manifest = manifests[request.pluginID] else { fail("not_installed", "轻应用未安装。"); return }
        do { try request.validate(manifest: manifest, forAgent: forAgent) }
        catch { fail("invalid_action", "动作未开放、参数不匹配或协议版本不兼容。"); return }
        guard states[request.pluginID]?.installed == true, states[request.pluginID]?.enabled == true else {
            fail("unavailable", "轻应用未安装或已停用。"); return
        }
        do {
            let run = try start(request.pluginID)
            let reply: (Message) -> Void = { response in
                let failed = ["error", "cancelled"].contains(response.action)
                completion(PluginActionResult(request: request, values: failed ? [:] : response.values,
                                              code: failed ? response.values["code"] ?? "action_failed" : nil,
                                              message: failed ? response.values["message"] ?? "轻应用动作未完成。" : nil))
            }
            if manifest.runtime == "web" {
                var values = ["root": package(request.pluginID).path]
                if manifest.capabilities.contains("clipboard.readText") { values["userInitiated"] = String(userInitiated && !forAgent && request.action == "open") }
                let open = Message("open", id: request.action == "open" ? request.requestID : UUID().uuidString, values)
                run.send(open) { response in
                    guard response.action == "opened", request.action != "open" else { reply(response); return }
                    let arguments = String(data: try! JSONEncoder().encode(request.arguments), encoding: .utf8)!
                    run.send(Message("action.invoke", id: request.requestID, ["action": request.action, "arguments": arguments]), reply: reply)
                }
            } else {
                run.send(Message(request.action, id: request.requestID, request.arguments), reply: reply)
            }
        } catch { fail("start_failed", error.localizedDescription) }
    }
}
