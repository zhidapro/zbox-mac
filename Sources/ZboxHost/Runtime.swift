import AppKit
import ToolboxCore
import PluginPackages
import Darwin

struct PluginState: Codable, Equatable {
    var installed: Bool
    var enabled: Bool
    var packagePath: String?
    var version: String?
    var sha256: String?
    var clipboardCollectionApproved: Bool?
    var transaction: UUID?
    var localOwner: LocalOwner?
}

final class PluginRun {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    let directory: URL
    var channel: Channel!
    fileprivate var verifiedPublisherID: String?
    var localPolicy: LocalWebPolicy?
    var policyRequest: String?
    var policyRenewal: Timer?
    var closePromptVisible = false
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
        policyRenewal?.invalidate(); policyRenewal = nil
        timers.values.forEach { $0.cancel() }; timers.removeAll()
        let callbacks = replies; replies.removeAll()
        callbacks.forEach { id, callback in callback(Message("error", id: id, ["code": "plugin_exited"])) }
        onExit?(exitStatus)
        let completions = stopCompletions; stopCompletions.removeAll(); completions.forEach { $0() }
    }
    func received(_ message: Message) {
        guard !stopping || message.id == stopID else { return }
        defer { scheduleIdleStop() }
        if localPolicy != nil {
            if message.action == "web.closePrompt" { closePromptVisible = message.values["visible"] == "true" }
            if handlePolicyMessage(message) { return }
        } else if message.action == "ready" {
            releaseQueue()
        }
        onEvent?(message)
        if let callback = replies[message.id] {
            if !["overlay.ready", "pin.request", "capture.scroll"].contains(message.action) {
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
    /// Ignore a late reply to a cancelled request without stopping the editor.
    func cancelRequest(_ id: String) {
        queued.removeAll { $0.id == id }
        timers.removeValue(forKey: id)?.cancel()
        replies.removeValue(forKey: id)?(Message("cancelled", id: id))
        scheduleIdleStop()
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
        invalidateAuthorization()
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
    var stoppingForExit = false
    private var updateCloseRequests = [String: String]()
    var launchFailures: [String: String] = [:]
    private var uninstallFailures: [String: String] = [:]
    var failures: [String: String] { launchFailures.merging(uninstallFailures) { _, removal in removal } }
    // Installation must not execute background actions, even when their preference defaults on.
    var deferredBackgroundStarts: Set<String> = []
    private(set) var needsWelcome = false
    private let hasFixtureSource: Bool
    var context = ["theme": "system", "language": "zh-CN"]
    var changed: (() -> Void)?
    var processChanged: ((String) -> Void)?
    var event: ((String, Message) -> Void)?
    var manifests: [String: Manifest] = [:]
    var localRecords: [String: LocalInstallRecord] = [:]
    var forceLocalClose: ((String) -> Bool)?
    let installationQueue = DispatchQueue(label: "zbox.plugin.install", qos: .userInitiated)
    var changingPackages: Set<String> = []
    private var webContainerVerified = false
    var names: [String: String] {
        var names = HostTools.names.merging(["dev.native": "原生测试轻应用", "dev.web": "Web 测试轻应用"]) { old, _ in old }
            .merging(manifests.mapValues { $0.schemaVersion == 3 ? $0.localizedName(context["language"] ?? "zh-CN") : $0.name }) { _, installed in installed }
        // Installed packages update independently; normalize the legacy display name without rewriting them.
        if names["official.pin"] == "屏幕贴图" { names["official.pin"] = HostTools.names["official.pin"] }
        if names["official.calendar"] == "日历" { names["official.calendar"] = HostTools.names["official.calendar"] }
        names["official.recorder"] = context["language"] == "en" ? "Voice Recorder" : "录音机"
        names["official.input-source"] = context["language"] == "en" ? "Input Switch" : "输入法切换"
        names["official.translator"] = context["language"] == "en" ? "Translator" : "外语翻译"
        names["official.image-workbench"] = context["language"] == "en" ? "Image Studio" : "图像处理"
        for id in ["official.sql", "official.timestamp", "official.network-assistant", "official.computer-info", "official.hot-news", "official.prompt-library"] {
            if let app = HostTools.byID[id] { names[id] = context["language"] == "en" ? app.english : app.name }
        }
        names["official.wechat-editor"] = context["language"] == "en" ? "WeChat Formatter" : "公众号排版"
        names["official.notes-export"] = context["language"] == "en" ? "Export Notes" : "导出备忘录"
        return names
    }

    static func resolveDataRoot(in support: URL, override: URL?, environment: [String: String], beta: Bool) throws -> URL {
        if let override { return override }
        if let path = environment["TOOLBOX_DATA_ROOT"] { return URL(fileURLWithPath: path) }
        if beta { return support.appendingPathComponent("zBox-Beta", isDirectory: true) }

        let current = ApplicationData.root(in: support)
        let fm = FileManager.default
        // On case-insensitive volumes both spellings exist. Check the stored name before
        // deciding whether to rename. On case-sensitive volumes never merge two profiles.
        if fm.fileExists(atPath: current.path),
           try current.resourceValues(forKeys: [.nameKey]).name == current.lastPathComponent {
            return current
        }
        for name in ["zBox", "ZhidaToolsPrototype"] {
            let old = support.appendingPathComponent(name, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: old.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            // Rename the entire profile atomically, before opening SQLite or reading the registry.
            guard renamex_np(old.path, current.path, UInt32(RENAME_EXCL)) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: old.path])
            }
            break
        }
        return current
    }

    init(dataRootOverride: URL? = nil, bundledRoot: URL? = nil, hostVersionOverride: String? = nil, startUsageTimer: Bool = true) throws {
        hostVersion = hostVersionOverride ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.0"
        let env = ProcessInfo.processInfo.environment
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        dataRoot = try Self.resolveDataRoot(in: support, override: dataRootOverride, environment: env, beta: CatalogStore.isBetaMarket)
        if dataRootOverride == nil, env["TOOLBOX_DATA_ROOT"] == nil, !CatalogStore.isBetaMarket {
            OutputDirectory.normalizeRootName(in: FileManager.default.homeDirectoryForCurrentUser)
        }
        sessionRoot = dataRoot.appendingPathComponent("sessions", isDirectory: true)
        hasFixtureSource = bundledRoot != nil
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
        // A legacy registry (including an empty one) always represents an existing profile.
        needsWelcome = !FileManager.default.fileExists(atPath: registry.path)
        if !needsWelcome { try migratePackages() }
        loadLocalRecords()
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
        if startUsageTimer { scheduleUsageCheckpoints() }
    }
    /// Skipping commits an empty registry. Uninstalling the last app keeps that decision.
    func finishWelcome() throws {
        guard needsWelcome else { return }
        try writeRegistry(states)
        needsWelcome = false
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
            let manifest: Manifest
            do {
                manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
                guard manifest.id == id else { throw WireError.invalid }
                _ = try manifest.resolvedEntry(in: source)
            } catch {
                launchFailures[id] = "轻应用文件无效或缺失，请重新安装。 / Invalid or missing light app files."
                continue
            }
            try commitPackage(source, manifest: manifest, enabled: state.enabled, sha256: state.sha256)
            if source.standardizedFileURL.path != package(id).standardizedFileURL.path { try? FileManager.default.removeItem(at: source) }
        }
    }
    enum Origin {
        case imported, market(OfficialRelease)

        var official: Bool {
            if case .imported = self { return false }
            return true
        }
    }

    private func commitPackage(_ source: URL, manifest: Manifest, enabled: Bool, sha256: String? = nil, origin: Origin = .imported, local: LocalCommit? = nil) throws {
        let fm = FileManager.default, id = manifest.id
        guard PluginPackage.validID(id), runs[id] == nil else { throw WireError.invalid }
        let relative = "plugins/\(id)/current", destination = dataRoot.appendingPathComponent(relative)
        let previous = states[id].map { _ in package(id) }
        let tx = PackageTransaction(root: dataRoot, id: id)
        try tx.begin(lastCommit: states[id]?.transaction)
        defer { tx.discardUnjournaled() }
        let staging = tx.staged
        try fm.copyItem(at: source, to: staging)
        if let local {
            guard try LocalWebIndex(root: staging) == local.index else { throw LocalInstallStore.damaged }
        }
        let recovery = try local?.stageCheckpoint(self, tx: tx)
        if !((local?.repairing == true || local?.restoring == true) && manifest.runtime == "web"),
           states[id]?.installed == true, let previous,
           fm.fileExists(atPath: previous.path) {
            let old = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: previous.appendingPathComponent("manifest.json")))
            if old.runtime == "native" {
                if manifest.runtime == "web", case .market(let release) = origin {
                    try BundledRuntimeMigration.validate(old: old, next: manifest, current: old.resolvedEntry(in: previous),
                        release: release, container: webContainer)
                } else {
                    let legacyBundle = (old.entry as NSString).deletingLastPathComponent
                    let renamed = origin.official && legacyBundle.hasSuffix(".app/Contents/MacOS")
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
            if let local {
                let record = LocalInstallRecord(id: id, generation: token, package: local.package, old: local.old?.owner ?? local.repairOwner,
                                                previous: recovery?.0, granted: local.granted, opened: local.restoring)
                next[id]?.localOwner = record.owner
                try localStore(id).publish(record, index: local.index, checkpoint: recovery?.1) { try writeRegistry(next) }
                localRecords[id] = record
            } else { try writeRegistry(next) }
        }
        if states[id]?.installed != true, manifest.background != nil { deferredBackgroundStarts.insert(id) }
        states = next; manifests[id] = manifest; launchFailures[id] = nil; uninstallFailures[id] = nil
        if let previous, previous.standardizedFileURL.path != destination.standardizedFileURL.path, previous.standardizedFileURL.path != destination.deletingLastPathComponent().standardizedFileURL.path { try? fm.removeItem(at: previous) }
    }

    func writeRegistry(_ values: [String: PluginState]) throws {
        try JSONEncoder().encode(values).write(to: dataRoot.appendingPathComponent("registry.json"), options: .atomic)
    }
    func persist() throws {
        try writeRegistry(states); changed?()
    }
    func install(_ id: String, enabled: Bool = true) throws {
        guard !changingPackages.contains(id), runs[id] == nil, (hasFixtureSource && HostTools.ids.contains(id)) || ["dev.native", "dev.web"].contains(id) else { throw WireError.invalid }
        let source = (id.hasPrefix("dev.") ? development : defaults)?.appendingPathComponent(id, isDirectory: true)
        guard let source else { throw WireError.invalid }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        guard manifest.id == id else { throw WireError.invalid }
        _ = try manifest.resolvedEntry(in: source)
        if let issue = PluginCompatibility.issue(manifest, hostVersion: hostVersion) { throw PluginPackageError("安装存在不兼容风险，\(manifest.name)可能无法使用：\(issue)。请使用兼容的软件或轻应用版本。") }
        if manifest.runtime == "web" { try ensureWebContainer() }
        try commitPackage(source, manifest: manifest, enabled: enabled, origin: .imported); changed?()
    }

    func replacePackage(_ source: URL, manifest: Manifest, sha256: String? = nil,
                                origin: Origin = .imported, local: LocalCommit? = nil, validate: @escaping () throws -> Void = {}, completion: @escaping (Result<String, Error>) -> Void) {
        let id = manifest.id, enabled = states[manifest.id]?.installed == true ? states[manifest.id]!.enabled : true
        guard changingPackages.insert(id).inserted else { completion(.failure(WireError.invalid)); return }
        let resume = origin.official ? updateSessions()[id] : nil
        let commit = { [self] in
            let result = Result {
                try validate()
                _ = try manifest.resolvedEntry(in: source)
                if manifest.runtime == "web" { try ensureWebContainer() }
                try commitPackage(source, manifest: manifest, enabled: enabled, sha256: sha256, origin: origin, local: local)
                return id
            }
            changingPackages.remove(id)
            if let resume { resumeUpdateSessions([id: resume]) }
            changed?(); completion(result)
        }
        if runs[id] != nil {
            prepare(id, updating: origin.official) { [self] allowed in
                do {
                    try validate()
                    guard allowed else { throw PluginPackageError("更新已取消，原版本及数据已保留。 / Update cancelled. Your version and data were kept.") }
                    stop(id, completion: commit)
                } catch {
                    changingPackages.remove(id)
                    completion(.failure(error))
                }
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
        guard !stoppingForExit else { return }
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
    func ensureWebContainer(recheck: Bool = false) throws {
        let container = webContainer
        let fm = FileManager.default
        guard recheck || !webContainerVerified || !fm.fileExists(atPath: container.path) else { return }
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
    func importPackage(_ request: PluginInstallRequest, completion: @escaping (Result<String, Error>) -> Void) {
        // Test driver. Production import always holds this preview for explicit confirmation.
        previewLocal(request) { [self] result in
            switch result {
            case .success(let preview): commitLocal(preview, completion: completion)
            case .failure(let error): completion(.failure(error))
            }
        }
    }

    func installOfficial(_ release: OfficialRelease, file: URL, validate: @escaping () throws -> Void,
                         completion: @escaping (Result<String, Error>) -> Void) {
        preparePackage({ try PluginPackage.prepareOfficial(file: file, release: release, stagingRoot: $0) },
                       origin: .market(release), validate: validate, completion: completion)
    }

    // The private snapshot, extraction and publisher checks stay off the UI queue. Keep the
    // verified payload alive while a running app asks the user about unsaved documents.
    private func preparePackage(_ prepare: @escaping (URL) throws -> PreparedPlugin, origin: Origin,
                                validate: @escaping () throws -> Void = {},
                                completion: @escaping (Result<String, Error>) -> Void) {
        let staging = sessionRoot.appendingPathComponent("install", isDirectory: true)
        installationQueue.async {
            let result = Result { try prepare(staging) }
            DispatchQueue.main.async { [self] in
                do {
                    try validate()
                    let prepared = try result.get(), manifest = prepared.manifest
                    if let issue = PluginCompatibility.issue(manifest, hostVersion: hostVersion) {
                        throw PluginPackageError(issue)
                    }
                    replacePackage(prepared.root.appendingPathComponent("payload"), manifest: manifest, sha256: prepared.sha256,
                                   origin: origin, validate: validate) { [prepared] result in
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
    /// A request arrives on a private pipe belonging to this exact process. Bind its
    /// publisher check to the process lifetime, never to an ID supplied in a message.
    func permits(_ run: PluginRun, id: String, capability: String) -> Bool {
        // A pending close prompt can be vetoed. The current session stays active
        // until approval, when stop() revokes access before terminating the process.
        guard !stoppingForExit, runs[id] === run, run.process.isRunning, !run.stopping,
              states[id]?.installed == true, states[id]?.enabled == true,
              HostTools.byID[id] != nil, let manifest = manifests[id], manifest.id == id,
              manifest.runtime == "native", manifest.capabilities.contains(capability) else { return false }
        if run.verifiedPublisherID != id {
            do {
                let root = package(id)
                guard try manifest.resolvedEntry(in: root) == run.process.executableURL else { return false }
                try OfficialPublisher.validate(manifest, in: root)
                run.verifiedPublisherID = id
            } catch { return false }
        }
        return true
    }

    func start(_ id: String) throws -> PluginRun {
        guard !stoppingForExit, !changingPackages.contains(id), states[id]?.installed == true, states[id]?.enabled == true, let installed = manifests[id] else { throw WireError.invalid }
        guard id != "official.clipboard" || clipboardCollectionApproved else { throw WireError.invalid }
        if let issue = PluginCompatibility.issue(installed, hostVersion: hostVersion) { throw PluginPackageError(issue) }
        if let run = runs[id], run.process.isRunning, !run.stopping { return run }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: package(id).appendingPathComponent("manifest.json")))
        guard manifest.id == id, manifest.runtime == installed.runtime else { throw WireError.invalid }
        let policy = try verifiedPolicy(for: manifest)
        let resolved = try manifest.resolvedEntry(in: package(id))
        if manifest.runtime == "web" { try ensureWebContainer(recheck: policy != nil) }
        let entry: URL
        if manifest.runtime == "web" {
            guard let executable = Bundle(url: webContainer)?.executableURL else { throw WireError.invalid }
            entry = executable
        } else { entry = resolved }
        let directory = sessionRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var activePolicy = policy
        if var policy {
            let authorizationFile = directory.appendingPathComponent("authorization")
            policy.authorizationFile = authorizationFile
            try policy.authorizationStamp.write(to: authorizationFile, options: .atomic)
            activePolicy = policy
        }
        let run = try PluginRun(entry: entry, directory: directory, windowStateDirectory: businessRoot(id).appendingPathComponent("window-state", isDirectory: true),
                                idleTimeout: id == "official.switch" ? 30 : nil)
        run.localPolicy = activePolicy
        runs[id] = run; launchFailures[id] = nil; deferredBackgroundStarts.remove(id)
        run.onEvent = { [weak self, weak run] message in
            guard let self, let run, runs[id] === run else { return }
            if message.action == "web.policy.failed", run.localPolicy != nil { launchFailures[id] = message.values["message"] }
            if message.action == "error", message.values["code"] == "web_content_terminated", run.localPolicy != nil {
                launchFailures[id] = "网页意外退出。 / Web content terminated."
            }
            if message.action == "opened", run.localPolicy != nil, run.ready { markLocalOpened(id, run: run) }
            switch message.action {
            case "opened", "overlay.ready", "pin.shown", "pin.empty", "usage.opened": run.windowPresented = true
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
            if run.localPolicy != nil, run.windowPresented, !run.stopping, let failure = launchFailures[id],
               !changingPackages.contains(id), !stoppingForExit {
                event?(id, Message("web.session.failed", ["message": failure]))
            }
        }
        run.send(Message("context", contextForRun(run)))
        if manifest.runtime == "web" || manifest.background != nil || ["official.screenshot", "official.recording", "official.colorpicker", "official.recorder", "official.notes-export", "official.network-assistant", "official.computer-info", "official.hot-news", "official.prompt-library"].contains(id) {
            run.send(Message("settings", settingsValues(id)))
        }
        if OfficialTools.utilities.contains(id) {
            let root = DesktopActions.configurationRoot(manifest, business: businessRoot(id), session: directory)
            run.send(Message("configure", ["tool": id, "data": root.path]))
        }
        processChanged?(id); return run
    }
    func cancelMarketPreparation(_ id: String) {
        guard let token = updateCloseRequests[id] else { return }
        runs[id]?.cancelRequest(token)
    }

    func prepare(_ id: String, decision: String? = nil, updating: Bool = false, completion: @escaping (Bool) -> Void) {
        guard manifests[id]?.runtime == "web" || manifests[id]?.preparesClose == true || id == "official.reply",
              let run = runs[id], !run.stopping else { completion(true); return }
        let request = Message("prepareClose", decision.map { ["decision": $0] } ?? [:])
        if updating { updateCloseRequests[id] = request.id }
        if run.localPolicy != nil { monitorLocalClose(id, run: run, request: request) }
        run.send(request, timeout: nil) { [weak self] message in
            if updating { self?.updateCloseRequests[id] = nil }
            completion(message.action == "close.prepared" && message.values["allowed"] == "true")
        }
    }
    func stop(_ id: String, completion: @escaping () -> Void) {
        guard let run = runs[id] else { completion(); return }
        run.stop(completion: completion)
    }
    /// A separate user decision, never implied by installing or enabling the app.
    func approveClipboardCollection() throws {
        let id = "official.clipboard"
        guard !changingPackages.contains(id), states[id]?.installed == true,
              states[id]?.enabled == true else { throw WireError.invalid }
        var next = states
        next[id]?.clipboardCollectionApproved = true
        try writeRegistry(next)
        states = next
        changed?()
    }
    func setEnabled(_ id: String, _ enabled: Bool, decision: String? = nil, completion: @escaping (Bool) -> Void) {
        guard !changingPackages.contains(id), states[id]?.installed == true else { completion(false); return }
        func saveState() -> Bool {
            guard var updated = states[id], updated.installed else { return false }
            updated.enabled = enabled
            var next = states
            do {
                next[id] = updated
                try writeRegistry(next)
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
                    let owner = try localOwnerForRemoval(id)
                    var next = states
                    next[id]?.enabled = false
                    next[id]?.installed = false
                    try tx.apply(.uninstall, path: states[id]?.packagePath ?? "plugins/\(id)/current", settings: nil, changes: [:]) { token in
                        next[id]?.transaction = token
                        if let owner {
                            let retained = LocalInstallRecord(id: id, generation: token, package: owner.package, old: owner,
                                                              previous: nil, granted: [], opened: false)
                            next[id]?.localOwner = retained.owner
                            next[id]?.version = owner.package.version
                            next[id]?.sha256 = owner.package.sha256
                            try localStore(id).publish(retained, index: nil, checkpoint: nil) { try writeRegistry(next) }
                            localRecords[id] = retained
                        } else { try writeRegistry(next) }
                    }
                    states = next; manifests[id] = nil; launchFailures[id] = nil; uninstallFailures[id] = nil
                    changingPackages.remove(id); changed?(); completion(true)
                } catch {
                    uninstallFailures[id] = (context["language"] == "en" ? "Could not uninstall the light app: " : "轻应用卸载失败：") + error.localizedDescription
                    changingPackages.remove(id); changed?(); completion(false)
                }
            }
        }
    }
    func broadcast(_ values: [String: String]) {
        context = values; runs.values.forEach { $0.send(Message("context", contextForRun($0))) }
    }
    func settingsValues(_ id: String) -> [String: String] {
        if Self.isLocal(id), let manifest = manifests[id], manifest.runtime == "web" { return localSettings(manifest) }
        let store = UserModelStore(plugin: id, root: businessRoot(id))
        var settings = (try? store.settings()) ?? [:]
        // Send the current default to older installed packages without persisting it as a user choice.
        switch id {
        case "official.recording": settings["saveDirectory"] = RecordingSettings(settings).saveDirectory.path
        case "official.recorder": settings["saveDirectory"] = OutputDirectory.audio.resolve(settings["saveDirectory"]).path
        case "official.screenshot", "official.capture-pin": settings["saveDirectory"] = OutputDirectory.image.resolve(settings["saveDirectory"]).path
        default: break
        }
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
            let reply: (Message) -> Void = { [weak self] response in
                if let self, run.localPolicy != nil, self.runs[request.pluginID] === run, !run.stopping,
                   response.action == "error", request.action == "open" {
                    self.launchFailures[request.pluginID] = response.values["message"] ?? response.values["code"] ?? "打开失败"
                    if !run.windowPresented { run.stop {} }
                }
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
