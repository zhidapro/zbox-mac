import AppKit
import ToolboxUI
import AppUpdates
import PluginPackages
import ToolboxCore

final class AppUpdater: NSObject, URLSessionDownloadDelegate {
    weak var host: HostApp?
    var release: AppRelease?
    var changed: (() -> Void)?
    var status = ""
    private var checking = false
    private var busy = false
    private var task: URLSessionDownloadTask?
    private var session: URLSession?
    private var stage: URL?
    private var panel: NSPanel?
    private var progress: NSProgressIndicator?
    private var detail: NSTextField?
    private var cancel: ActionButton?
    private var cancelled = false
    private var installing = false
    private var automaticTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private let now: () -> Date
    private let checkRelease: (String, String) async throws -> AppRelease?
    init(host: HostApp, now: @escaping () -> Date = Date.init,
         checkRelease: @escaping (String, String) async throws -> AppRelease? = { try await ReleaseClient.check(current: $0, system: $1) }) {
        self.host = host; self.now = now; self.checkRelease = checkRelease
    }
    deinit { stopAutomaticChecks() }
    var english: Bool { host?.context["language"] == "en" }
    func t(_ zh: String, _ en: String) -> String { english ? en : zh }
    func synchronizeAutomaticChecks() {
        stopAutomaticChecks()
        guard !CatalogStore.isBetaMarket, let host, !host.quitting, host.preferences.automaticUpdateChecks != false else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.check() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common); automaticTimer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.check() }
        check()
    }
    func stopAutomaticChecks() {
        automaticTimer?.invalidate(); automaticTimer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver); self.wakeObserver = nil }
    }
    func check(manual: Bool = false) {
        guard !CatalogStore.isBetaMarket else {
            status = t("测试版不检查正式版宿主更新。", "Beta builds skip production host updates.")
            if manual { changed?() }
            return
        }
        guard let host, !host.quitting, !checking, !busy else { return }
        if !manual {
            guard host.preferences.automaticUpdateChecks != false else { return }
            let date = now()
            if let last = host.preferences.lastAutomaticUpdateCheck, Calendar.current.isDate(last, inSameDayAs: date) { return }
            // Record the attempt before the request so failures and restarts do not retry today.
            host.preferences.lastAutomaticUpdateCheck = date; host.savePreferences()
        }
        checking = true
        status = t("正在检查更新…", "Checking for updates…"); changed?()
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let checkRelease = checkRelease
        Task { [weak self] in
            let result: Result<AppRelease?, Error>
            do { result = .success(try await checkRelease(current, "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")) }
            catch { result = .failure(error) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }; defer { checking = false }
                switch result {
                case .success(let value):
                    release = value
                    status = value.map { self.t("发现新版本 \($0.version)", "Version \($0.version) available") } ?? t("恭喜你，已经是最新版啦", "You’re up to date!")
                    if let value {
                        if presentReminder(title: t("发现新版本", "Update available"),
                                           message: t("发现新版本（\(value.version)），是否立刻升级？", "Version \(value.version) is available. Update now?"),
                                           primary: t("稍后再说", "Later"), secondary: t("立刻升级", "Update now")) {
                            start()
                        }
                    } else if manual {
                        _ = presentReminder(title: t("检查更新", "Check for updates"), message: status, primary: t("好的", "OK"))
                    }
                case .failure(let error):
                    status = t("检查更新失败，可稍后重试", "Update check failed. Try again later.")
                    if manual { showFailure(error.localizedDescription) }
                }
                changed?()
            }
        }
    }
    func start() {
        if busy { panel?.makeKeyAndOrderFront(nil); return }
        guard let release, let host, !host.quitting else { return }
        let app = Bundle.main.bundleURL, parent = app.deletingLastPathComponent()
        guard !app.path.contains("/AppTranslocation/"), !app.path.hasPrefix("/Volumes/"), FileManager.default.isWritableFile(atPath: parent.path) else {
            showFailure(t("请将 ZBox 移到可写入的“应用程序”文件夹，再进行升级。", "Move ZBox to a writable Applications folder before updating.")); return
        }
        do {
            let directory = parent.appendingPathComponent(".zbox-update-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            stage = directory; busy = true; cancelled = false; installing = false
            showProgress(version: release.version)
            let config = URLSessionConfiguration.ephemeral; config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 1800
            let session = URLSession(configuration: config, delegate: self, delegateQueue: .main); self.session = session
            task = session.downloadTask(with: release.url); task?.resume()
            host.lastStatus = "Downloading ZBox \(release.version)"
        } catch { fail(error) }
    }
    private func showProgress(version: String) {
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 190), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = t("升级 ZBox", "Update ZBox"); panel.isReleasedWhenClosed = false
        let root = Surface(Style.surface); panel.contentView = root
        let detail = label(t("正在下载 \(version)…", "Downloading \(version)…"), size: 13, secondary: true); self.detail = detail
        let progress = NSProgressIndicator(); progress.style = .bar; progress.isIndeterminate = false; progress.maxValue = 1; self.progress = progress
        let cancel = ActionButton(t("取消", "Cancel"), primary: true) { [weak self] in self?.cancelDownload() }; self.cancel = cancel
        cancel.keyEquivalent = "\u{1b}"; cancel.widthAnchor.constraint(equalToConstant: 112).isActive = true; cancel.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let content = stack([label(t("升级到 ZBox \(version)", "Update to ZBox \(version)"), size: 17, weight: .semibold), detail, progress, stack([NSView(), cancel], vertical: false)], spacing: 8)
        content.setCustomSpacing(20, after: progress); fill(content, in: root, inset: 24)
        progress.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.arrangedSubviews.last?.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        panel.setContentSize(NSSize(width: 400, height: content.fittingSize.height + 48)); centerDialog(panel, relativeTo: host?.window)
        panel.defaultButtonCell = cancel.cell as? NSButtonCell
        self.panel = panel; panel.makeKeyAndOrderFront(nil)
    }
    private func cancelDownload() {
        guard !installing else { return }; cancelled = true; task?.cancel()
        // Verification may still own staging files; it will clean up when it returns.
        if task != nil { finish() }
        else { panel?.orderOut(nil) }
    }
    private func showFailure(_ message: String) {
        _ = presentReminder(title: t("暂时无法升级", "Unable to update"), message: message, primary: t("返回", "Back"))
    }
    private func finish() {
        session?.invalidateAndCancel(); session = nil; task = nil
        if let stage { try? FileManager.default.removeItem(at: stage) }; stage = nil
        busy = false; panel?.orderOut(nil); panel = nil; changed?()
    }
    private func fail(_ error: Error) { let show = !cancelled; finish(); if show { showFailure(error.localizedDescription) } }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard self.session === session, let release, !cancelled else { return }
        if totalBytesWritten > release.bytes { downloadTask.cancel(); fail(UpdateError("下载大小与清单不符。 / Download size mismatch.")); return }
        let fraction = Double(totalBytesWritten) / Double(release.bytes)
        progress?.doubleValue = fraction
        detail?.stringValue = String(format: "%.0f%% · %.1f / %.1f MB", fraction * 100, Double(totalBytesWritten) / 1_048_576, Double(release.bytes) / 1_048_576)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard self.session === session, let error else { return }; fail(error)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard self.session === session, !cancelled, let release, let stage else { return }
        do {
            guard let response = downloadTask.response as? HTTPURLResponse else {
                throw UpdateError(t("下载服务返回了无效响应，请稍后重试。", "Invalid download response. Try again later."))
            }
            guard response.statusCode == 200 else {
                if response.statusCode == 404 {
                    throw UpdateError(t("安装包下载地址不存在（HTTP 404），请等待发布者修正后重新检查更新。", "The update download was not found (HTTP 404). Check for updates again after the publisher fixes it."))
                }
                throw UpdateError(t("下载失败（HTTP \(response.statusCode)），请稍后重试。", "Download failed (HTTP \(response.statusCode)). Try again later."))
            }
            let file = stage.appendingPathComponent("update.zip"); try FileManager.default.moveItem(at: location, to: file)
            task = nil; detail?.stringValue = t("正在校验安装包…", "Verifying update…")
            let app = Bundle.main.bundleURL
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = Result { try UpdateArchive.prepare(file: file, release: release, directory: stage.appendingPathComponent("unpacked"), currentApp: app) }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if cancelled { finish(); return }
                    switch result {
                    case .success(let candidate): install(candidate, stage: stage)
                    case .failure(let error): fail(error)
                    }
                }
            }
        } catch { fail(error) }
    }
    private func install(_ candidate: URL, stage: URL) {
        guard let host, !host.quitting else { finish(); return }
        let candidateBundle = Bundle(url: candidate)
        let version = candidateBundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let protocolVersion = candidateBundle?.object(forInfoDictionaryKey: "ZBoxPluginProtocolVersion") as? Int ?? 1
        let issues = host.runtime.compatibilityIssues(hostVersion: version, protocolVersion: protocolVersion)
        if protocolVersion != 1 || !issues.isEmpty {
            guard presentReminder(title: t("确认兼容性风险", "Confirm compatibility risk"), message: issues.joined(separator: "\n") + t("\n受影响轻应用可能无法运行；数据会保留。", "\nAffected apps may not run. Data will be kept."), primary: t("取消升级", "Cancel update"), secondary: t("继续升级", "Continue update")) else { finish(); return }
        }
        installing = true; cancel?.isEnabled = false
        detail?.stringValue = t("正在保存会话，安装后将自动重启…", "Closing sessions; ZBox will restart after installation…")
        host.quit(forUpdate: true, beforeExit: {
            let helper = stage.appendingPathComponent("ZBoxUpdater")
            try FileManager.default.copyItem(at: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ZBoxUpdater"), to: helper)
            let process = Process(); process.executableURL = helper
            process.arguments = [String(getpid()), Bundle.main.bundleURL.path, candidate.path, stage.path, host.runtime.dataRoot.appendingPathComponent("update-error.txt").path]
            process.standardInput = FileHandle.nullDevice; process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            try process.run()
        }, cancelled: { [weak self] in self?.finish() }, failed: { [weak self] in self?.fail($0) })
    }
}
