import AppKit
import NotesExportCore
import ToolboxCore
import ToolboxUI

private struct SnapshotCleanupFailure: Error { let path: String }
private func withSnapshot<T>(source: URL, flag: CancellationFlag, operation: (URL) throws -> T) throws -> T {
    let snapshot = try NotesDatabaseSnapshot(sourceURL: source.appendingPathComponent("NoteStore.sqlite"), shouldCancel: { flag.isCancelled() })
    let outcome = Result { try operation(snapshot.databaseURL) }
    do { try snapshot.remove() } catch { throw SnapshotCleanupFailure(path: snapshot.databaseURL.deletingLastPathComponent().path) }
    return try outcome.get()
}

final class CancellationFlag {
    private let lock = NSLock()
    private var value = false
    func cancel() { lock.lock(); value = true; lock.unlock() }
    func isCancelled() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
}

private enum ExportPhase {
    case idle, choosing, loading, preparing, exporting(Int, Int), stopping, finished(Int, Int, Bool)
}
private enum SourceAction { case folders, export }

private struct RememberedScope: Codable {
    let all: Bool
    let folders: [String]
    private static var url: URL {
        let root = ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"]
            .map { URL(fileURLWithPath: $0, isDirectory: true).deletingLastPathComponent() }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/zBox/business/official.notes-export", isDirectory: true)
        return root.appendingPathComponent("export-scope.json")
    }
    static func restore() -> Set<String>? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(Self.self, from: data), !value.all || value.folders.isEmpty else { return [] }
        return value.all ? nil : Set(value.folders)
    }
    static func save(_ selection: Set<String>?) throws {
        let data = try JSONEncoder().encode(Self(all: selection == nil, folders: selection?.sorted() ?? []))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
    }
}

private struct DestinationLocation {
    private var bookmarkURL: URL {
        let root = ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"]
            .map { URL(fileURLWithPath: $0, isDirectory: true).deletingLastPathComponent() }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/zBox/business/official.notes-export", isDirectory: true)
        return root.appendingPathComponent("destination.bookmark")
    }
    func save(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        try FileManager.default.createDirectory(at: bookmarkURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: bookmarkURL, options: .atomic)
    }
    func restore() -> URL? {
        guard let data = try? Data(contentsOf: bookmarkURL) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale), !stale else { return nil }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue ? url : nil
    }
}

@main @MainActor
final class NotesExportApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let channel = Channel()
    var window: NSWindow?, view: NotesExportView?, chrome: LightAppWindowChrome?
    var context: [String: String] = [:]
    var confirmBeforeClosing = false
    var source: URL?, destination: URL?, folders: [StoredFolder] = [], folderLabels: [String: String] = [:]
    var selected: Set<String>? = nil
    var scopeUnavailable = false, scopeSaveFailed = false
    var cancellation: CancellationFlag?, busy = false, closeWhenDone = false, exiting = false, closePrepared = false
    var pendingClose: Message?, pendingStop: Message?
    private var phase: ExportPhase = .idle
    var english: Bool { context["language"] == "en" }
    func t(_ zh: String, _ en: String) -> String { english ? en : zh }
    static func main() {
        let app = NSApplication.shared, delegate = NotesExportApp()
        app.delegate = delegate; app.setActivationPolicy(.accessory); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        destination = DestinationLocation().restore()
        selected = RememberedScope.restore()
        let menu = NSMenu(), item = NSMenuItem(), submenu = NSMenu()
        submenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        item.submenu = submenu; menu.addItem(item); NSApp.mainMenu = menu
        channel.read(onMessage: { [weak self] in self?.receive($0) }, onEnd: { [weak self] in
            guard let self else { return }; self.exiting = true; self.cancellation?.cancel()
            if !self.busy { NSApp.terminate(nil) }
        })
        channel.send(Message("ready", processMetrics()))
    }
    func reply(_ request: Message, _ action: String = "ok", _ values: [String: String] = [:]) { channel.send(Message(action, id: request.id, values)) }
    func receive(_ request: Message) {
        if LightAppWindows.handle(request, reply: reply) { return }
        if LightAppWindowChrome.handleTest(request, channel: channel) { return }
        switch request.action {
        case "settings": confirmBeforeClosing = request.values["confirmBeforeClosing"] == "true"; reply(request)
        case "context": context = request.values; applyContext(context); refresh(); reply(request)
        case "open":
            guard request.values.isEmpty else { reply(request, "error", ["code": "invalid_arguments"]); return }
            open(); reply(request, "opened", ["state": "opened"])
        case "prepareClose":
            guard busy else { closePrepared = true; reply(request, "close.prepared", ["allowed": "true"]); return }
            if !confirmBeforeClosing || confirmStop() { pendingClose = request; cancellation?.cancel(); phase = .stopping; refresh() }
            else { reply(request, "close.prepared", ["allowed": "false"]) }
        case "stop":
            guard !busy || closePrepared || exiting else { reply(request, "error", ["code": "busy"]); return }
            if busy { pendingStop = request; cancellation?.cancel() } else { reply(request); NSApp.terminate(nil) }
        case "notes-export.test" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
            guard let view, let window else { reply(request, "error", ["code": "window_unavailable"]); return }
            if let width = request.values["width"].flatMap(Double.init), let height = request.values["height"].flatMap(Double.init) { window.setContentSize(CGSize(width: max(590, width), height: max(450, height) + LightAppWindowChrome.titlebarHeight)) }
            if let sourcePath = request.values["source"], !busy { let url = URL(fileURLWithPath: sourcePath); source = url; loadFolders(url) }
            if let path = request.values["destination"], !busy { selectDestination(URL(fileURLWithPath: path)); refresh() }
            if let id = request.values["selectFolder"], !busy, folders.contains(where: { $0.identifier == id }) { let item = NSMenuItem(); item.representedObject = id; toggleFolder(item) }
            if request.values["scopeAll"] == "true", !busy { selectAll() }
            if request.values["start"] == "true", !busy { view.startButton.performClick(nil) }
            if request.values["cancel"] == "true" { cancellation?.cancel() }
            window.contentView?.layoutSubtreeIfNeeded()
            if let path = request.values["export"], let root = window.contentView?.superview, let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) { root.cacheDisplay(in: root.bounds, to: bitmap); try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
            reply(request, "ok", ["busy": String(busy), "folders": String(folders.count), "folderReady": String(view.folderButton.isEnabled), "hasSource": String(source != nil), "ready": String(view.startButton.isEnabled), "selected": selected?.sorted().joined(separator: ",") ?? "all", "scopeUnavailable": String(scopeUnavailable), "destination": destination?.path ?? "", "destinationDisplay": view.destination.stringValue, "status": view.status.stringValue, "output": view.lastOutput?.path ?? "", "width": String(Double(window.frame.width)), "height": String(Double(window.frame.height))])
        case "inspect": reply(request, "metrics", processMetrics().merging(["windows": window?.isVisible == true ? "1" : "0", "windowNumber": window.map { String($0.windowNumber) } ?? "", "busy": String(busy)]) { _, new in new })
        default: reply(request, "error", ["code": "unknown_action"])
        }
    }
    func open() {
        if window == nil {
            let content = NotesExportView(frame: CGRect(x: 0, y: 0, width: 760, height: 470))
            let value = LightAppWindow(contentRect: content.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            value.contentView = content; value.contentMinSize = CGSize(width: 590, height: 450); value.isReleasedWhenClosed = false; value.delegate = self
            window = value; view = content
            content.onDestination = { [weak self] in self?.chooseDestination() }
            content.onFolder = { [weak self] in self?.showFolders() }
            content.onStart = { [weak self] in self?.start() }
            content.onCancel = { [weak self] in self?.requestStop() }
            content.onShowOutput = { [weak self] in if let url = self?.view?.lastOutput { NSWorkspace.shared.open(url) } }
            chrome = LightAppWindowChrome.install(in: value, content: content, english: english, settings: { [weak self] in self?.channel.send(Message("settings.open")) })
            WindowPlacement.remember(value)
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        refresh(); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func refresh() {
        window?.title = t("导出备忘录", "Export Notes")
        chrome?.update(english: english)
        view?.update(english: english, destination: destination, folderCount: selected?.count, scopeUnavailable: scopeUnavailable, busy: busy)
        refreshStatus()
    }
    private func refreshStatus() {
        switch phase {
        case .idle: view?.status.stringValue = ""
        case .choosing: view?.status.stringValue = t("请选择导出范围与保存位置。", "Choose the scope and save location.")
        case .loading: view?.status.stringValue = t("正在读取文件夹…", "Reading folders…")
        case .preparing: view?.status.stringValue = t("正在准备导出…", "Preparing export…")
        case .exporting(let current, let total): view?.status.stringValue = t("正在导出 \(current) / \(total)…", "Exporting \(current) / \(total)…")
        case .stopping: view?.status.stringValue = t("正在停止…", "Stopping…")
        case .finished(let partial, let failed, let cancelled):
            let prefix = cancelled ? t("已停止。", "Stopped. ") : ""
            if partial == 0 && failed == 0 && !cancelled {
                view?.status.stringValue = t("所选范围内没有可导出的备忘录。", "No notes were found in the selected scope.")
            } else {
                view?.status.stringValue = prefix + t("已导出 \(partial) 条，失败或跳过 \(failed) 条。详情见导出报告。", "Exported: \(partial), failed or skipped: \(failed). See the export report.")
            }
        }
        if !busy && scopeUnavailable { view?.status.stringValue = t("上次选择的文件夹不可用，请重新选择导出范围。", "Previously selected folders are unavailable. Choose the export scope again.") }
        else if !busy && scopeSaveFailed { view?.status.stringValue = t("无法记住导出范围，下次打开时可能恢复之前的选择。", "The export scope could not be remembered; the previous selection may be restored next time.") }
    }
    private func chooseSource(for action: SourceAction) {
        guard !busy else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.prompt = t("选择", "Choose"); panel.message = t("为读取备忘录，请选择 group.com.apple.notes 文件夹。", "To read Notes, choose the group.com.apple.notes folder.")
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/group.com.apple.notes")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.lastPathComponent == "group.com.apple.notes" else { showError(t("请选择备忘录数据文件夹。", "Choose the Notes data folder.")); return }
        source = url; folders = []; refresh(); loadFolders(url, next: action)
    }
    private func prepareSource(for action: SourceAction) {
        guard !busy else { return }
        if source != nil {
            if action == .folders { showFolders() } else { start() }
            return
        }
        let defaultSource: URL
        if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let path = ProcessInfo.processInfo.environment["TOOLBOX_NOTES_TEST_SOURCE"] {
            defaultSource = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            defaultSource = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/group.com.apple.notes", isDirectory: true)
        }
        loadFolders(defaultSource, next: action, offerPicker: true)
    }
    func chooseDestination() {
        guard !busy else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = t("选择", "Choose"); panel.message = t("选择导出文件的保存位置。", "Choose where to save exported files.")
        panel.directoryURL = destination
        if panel.runModal() == .OK, let url = panel.url { selectDestination(url); refresh() }
    }
    private func selectDestination(_ url: URL) {
        destination = url
        do { try DestinationLocation().save(url) }
        catch { showError(t("无法记住保存位置，本次仍可使用；下次可能恢复之前的位置。", "The save location could not be remembered. You can use it now; the previous location may be restored next time.")) }
    }
    private func loadFolders(_ source: URL, next: SourceAction? = nil, offerPicker: Bool = false) {
        busy = true; let flag = CancellationFlag(); cancellation = flag; phase = .loading; refresh()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let access = source.startAccessingSecurityScopedResource(); defer { if access { source.stopAccessingSecurityScopedResource() } }
            let outcome: Result<NotesHierarchy, Error> = Result {
                try withSnapshot(source: source, flag: flag) { url in try NotesHierarchy(snapshotURL: url) }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }; self.busy = false; self.cancellation = nil
                switch outcome {
                case .success(let value):
                    self.source = source
                    self.folders = value.folders.filter { !$0.smart }
                    if let selected = self.selected { self.scopeUnavailable = !selected.isSubset(of: Set(self.folders.map(\.identifier))) }
                    else { self.scopeUnavailable = false }
                    let byID = Dictionary(uniqueKeysWithValues: value.folders.map { ($0.rowID, $0) })
                    let accounts = Dictionary(uniqueKeysWithValues: value.accounts.map { ($0.rowID, $0.name) })
                    self.folderLabels = [:]
                    for folder in self.folders {
                        var names = [folder.name], current = folder, seen: Set<Int64> = [folder.rowID]
                        while let parent = current.parentID, seen.insert(parent).inserted, let ancestor = byID[parent] { names.insert(ancestor.name, at: 0); current = ancestor }
                        if let owner = current.ownerID, let name = accounts[owner] { names.insert(name, at: 0) }
                        self.folderLabels[folder.identifier] = names.joined(separator: " / ")
                    }
                    self.phase = .choosing
                case .failure(let error):
                    self.source = nil; self.phase = .idle
                    let needsPicker: Bool
                    if offerPicker, case NotesSnapshotError.sourceUnavailable = error { needsPicker = true } else { needsPicker = false }
                    if let cleanup = error as? SnapshotCleanupFailure { self.showCleanupError(cleanup.path) }
                    else if !flag.isCancelled(), !needsPicker { self.showError(self.t("无法读取备忘录数据。请检查文件夹访问权限；必要时在系统设置中允许完全磁盘访问。", "Notes data could not be read. Check folder access; Full Disk Access may be needed in System Settings.")) }
                }
                let canContinue = self.pendingClose == nil && self.pendingStop == nil && !self.closeWhenDone && !self.exiting && !flag.isCancelled()
                self.finishPending(); self.refresh()
                guard canContinue, let next else { return }
                switch outcome {
                case .success:
                    if next == .export && self.scopeUnavailable { return }
                    self.prepareSource(for: next)
                case .failure(let error):
                    if offerPicker, case NotesSnapshotError.sourceUnavailable = error { self.chooseSource(for: next) }
                }
            }
        }
    }
    func showFolders() {
        guard !busy else { return }
        guard source != nil else { prepareSource(for: .folders); return }
        guard !folders.isEmpty, let button = view?.folderButton else { showError(t("没有可选择的文件夹。", "No folders are available.")); return }
        let menu = NSMenu()
        let all = NSMenuItem(title: t("全部文件夹", "All folders"), action: #selector(selectAll), keyEquivalent: "")
        all.target = self; all.state = selected == nil ? .on : .off; menu.addItem(all); menu.addItem(.separator())
        for folder in folders.sorted(by: { (folderLabels[$0.identifier] ?? $0.name).localizedStandardCompare(folderLabels[$1.identifier] ?? $1.name) == .orderedAscending }) {
            let item = NSMenuItem(title: folderLabels[folder.identifier] ?? folder.name, action: #selector(toggleFolder(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = folder.identifier; item.state = selected?.contains(folder.identifier) == true ? .on : .off; menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
    }
    private func saveScope() {
        do { try RememberedScope.save(selected); scopeSaveFailed = false }
        catch { scopeSaveFailed = true }
    }
    @objc func selectAll() { selected = nil; scopeUnavailable = false; saveScope(); refresh() }
    @objc func toggleFolder(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var set = selected ?? []
        if scopeUnavailable { set.formIntersection(Set(folders.map(\.identifier))) }
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        selected = set; scopeUnavailable = false; saveScope(); refresh()
    }
    func start() {
        guard !busy, !scopeUnavailable, let destination, selected?.isEmpty != true else { return }
        let access = destination.startAccessingSecurityScopedResource()
        var isDirectory: ObjCBool = false
        let available = FileManager.default.fileExists(atPath: destination.path, isDirectory: &isDirectory) && isDirectory.boolValue
        if access { destination.stopAccessingSecurityScopedResource() }
        guard available else { self.destination = nil; refresh(); showError(t("保存位置不可用，请重新选择。", "The save location is unavailable. Choose another location.")); return }
        guard let source else { prepareSource(for: .export); return }
        let selectedIDs = selected, format: NotesExportFormat = view?.selectedFormat ?? .markdown, english = self.english
        let flag = CancellationFlag(); cancellation = flag; closePrepared = false; busy = true; view?.lastOutput = nil; phase = .preparing; refresh()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sourceAccess = source.startAccessingSecurityScopedResource(), destinationAccess = destination.startAccessingSecurityScopedResource()
            defer { if sourceAccess { source.stopAccessingSecurityScopedResource() }; if destinationAccess { destination.stopAccessingSecurityScopedResource() } }
            let outcome: Result<NotesBatchResult, Error> = Result {
                try withSnapshot(source: source, flag: flag) { snapshotURL in
                let hierarchy = try NotesHierarchy(snapshotURL: snapshotURL)
                let selectedRows: Set<Int64>?
                if let selectedIDs {
                    let chosen = hierarchy.folders.filter { selectedIDs.contains($0.identifier) && !$0.smart }
                    guard chosen.count == selectedIDs.count else { throw NotesBatchError.invalidSelection }
                    selectedRows = Set(chosen.map(\.rowID))
                } else { selectedRows = nil }
                let automation = try NotesAutomation()
                let testMode = ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1"
                let readHTML: (String) throws -> AutomationNote = { id in
                    if testMode { throw NotesAutomationError.scriptFailed(-1) }
                    return try automation.note(noteScriptID: id)
                }
                var nextProgress = 0.0
                let result = try NotesBatchExport.export(snapshotURL: snapshotURL, containerURL: source, destination: destination, selectedFolders: selectedRows, format: format, english: english, readHTML: readHTML, shouldCancel: { flag.isCancelled() }, progress: { current, total in
                    let now = ProcessInfo.processInfo.systemUptime
                    guard now >= nextProgress else { return }
                    nextProgress = now + 0.1
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.cancellation === flag, !flag.isCancelled() else { return }
                        self.phase = .exporting(current, total)
                        self.refreshStatus()
                    }
                })
                return result
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }; self.busy = false; self.cancellation = nil
                switch outcome {
                case .success(let result):
                    let partial = result.notes.filter { $0.status == .partial }.count, failed = result.notes.filter { $0.status != .partial }.count
                    self.phase = .finished(partial, failed, result.cancelled)
                    self.view?.lastOutput = result.outputURL
                case .failure(let error):
                    self.phase = .idle
                    if let cleanup = error as? SnapshotCleanupFailure { self.showCleanupError(cleanup.path) }
                    else if case NotesBatchError.reportWriteFailed(let url) = error { self.view?.lastOutput = url; self.showError(self.t("导出报告无法写入，已完成的文件保存在：", "The report could not be written. Completed files are at: ") + url.path) }
                    else if case NotesBatchError.destinationInsideSource = error { self.showError(self.t("保存位置不能位于备忘录数据目录中，请选择其他位置。", "Choose a save location outside the Notes data folder.")) }
                    else if case NotesSnapshotError.sourceUnavailable = error { self.source = nil; self.showError(self.t("备忘录数据无法访问，请重新点击“开始导出”或“选择文件夹”。", "Notes data is unavailable. Choose Export or Choose folders to try again.")) }
                    else if case NotesBatchError.invalidSelection = error { self.scopeUnavailable = true }
                    else if !flag.isCancelled() { self.showError(self.t("导出未完成。请检查备忘录访问权限和保存位置。", "Export failed. Check Notes access and the destination.")) }
                }
                self.finishPending(); self.refresh()
            }
        }
    }
    func showCleanupError(_ path: String) { showError(t("临时数据未能清理，请手动删除：", "Temporary data could not be removed. Remove it manually: ") + path) }
    func showError(_ message: String) { _ = presentReminder(title: t("无法完成操作", "Unable to continue"), message: message, primary: t("返回", "Back")) }
    func confirmStop() -> Bool { presentReminder(title: t("停止导出？", "Stop export?"), message: t("已完成的文件会保留在所选位置。", "Completed files remain in the chosen location."), primary: t("继续导出", "Continue"), secondary: t("停止导出", "Stop export")) }
    func requestStop() { if busy && confirmStop() { cancellation?.cancel(); phase = .stopping; refresh() } }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard busy else { return true }
        if !confirmBeforeClosing || confirmStop() { closeWhenDone = true; cancellation?.cancel() }
        return false
    }
    func windowWillClose(_ notification: Notification) { channel.send(Message("usage.closed")) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func finishPending() {
        if let request = pendingClose { pendingClose = nil; closePrepared = true; reply(request, "close.prepared", ["allowed": "true"]) }
        if let request = pendingStop { pendingStop = nil; reply(request); NSApp.terminate(nil); return }
        if exiting { NSApp.terminate(nil); return }
        if closeWhenDone { closeWhenDone = false; window?.close() }
    }
}

private final class NotesExportDocumentView: NSView {
    override var isFlipped: Bool { true }
}

final class NotesExportView: NSView {
    let heading = label("导出备忘录", size: 21, weight: .semibold), subtitle = label("把备忘录整理成可保存的文件", secondary: true)
    let formatLabel = label("导出格式", weight: .semibold), scopeLabel = label("导出范围", weight: .semibold), destinationLabel = label("保存位置", weight: .semibold)
    let scope = label("全部文件夹", secondary: true), destination = label("尚未选择位置", secondary: true)
    let hint = label("部分内容可能无法完整导出；可识别的问题会列在结果中。", size: 12, secondary: true)
    let status = label("", secondary: true), privacy = label("仅在本机处理，不上传内容", size: 12, secondary: true)
    let appIcon = NSImageView()
    var selectedFormat: NotesExportFormat = .markdown
    var onFolder: (() -> Void)?, onDestination: (() -> Void)?, onStart: (() -> Void)?, onCancel: (() -> Void)?, onShowOutput: (() -> Void)?
    lazy var markdownButton = ActionButton("Markdown") { [weak self] in self?.selectedFormat = .markdown; self?.updateFormat() }
    lazy var htmlButton = ActionButton("HTML") { [weak self] in self?.selectedFormat = .html; self?.updateFormat() }
    lazy var folderButton = ActionButton("选择文件夹") { [weak self] in self?.onFolder?() }
    lazy var destinationButton = ActionButton("选择位置") { [weak self] in self?.onDestination?() }
    lazy var startButton = ActionButton("开始导出", primary: true) { [weak self] in self?.onStart?() }
    lazy var cancelButton = ActionButton("停止导出") { [weak self] in self?.onCancel?() }
    lazy var outputButton = ActionButton("查看结果") { [weak self] in self?.onShowOutput?() }
    var lastOutput: URL?
    override init(frame: CGRect) {
        super.init(frame: frame); wantsLayer = true
        destination.lineBreakMode = .byCharWrapping
        destination.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        func row(_ text: NSView, _ button: NSView) -> NSStackView {
            let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            return stack([text, spacer, button], vertical: false, spacing: 12)
        }
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        appIcon.widthAnchor.constraint(equalToConstant: 48).isActive = true; appIcon.heightAnchor.constraint(equalToConstant: 48).isActive = true
        let titleRow = stack([appIcon, stack([heading, subtitle], spacing: 5)], vertical: false, spacing: 14)
        markdownButton.tone = .chip; htmlButton.tone = .chip; updateFormat()
        let formatRow = stack([markdownButton, htmlButton], vertical: false, spacing: 10)
        markdownButton.widthAnchor.constraint(equalTo: htmlButton.widthAnchor).isActive = true
        let rows = [row(scope, folderButton), row(destination, destinationButton)]
        let footer = row(privacy, stack([outputButton, cancelButton, startButton], vertical: false, spacing: 10))
        let content = stack([titleRow, formatLabel, formatRow, scopeLabel, rows[0], destinationLabel, rows[1], hint, status, footer], spacing: 12)
        let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false; addSubview(scroll)
        let document = NotesExportDocumentView(); document.translatesAutoresizingMaskIntoConstraints = false; scroll.documentView = document
        content.alignment = .leading; content.translatesAutoresizingMaskIntoConstraints = false; document.addSubview(content)
        let minimumHeight = document.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor); minimumHeight.priority = .defaultLow
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor), document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor), minimumHeight,
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 24), content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 24), content.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor, constant: -24)
        ])
        for item in rows + [footer, formatRow] { item.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        for item in [hint, status] { item.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
    }
    required init?(coder: NSCoder) { fatalError() }
    func updateFormat() { markdownButton.selected = selectedFormat == .markdown; htmlButton.selected = selectedFormat == .html }
    private func updateBackground() { effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = Style.surface.cgColor } }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateBackground() }
    func update(english: Bool, destination url: URL?, folderCount: Int?, scopeUnavailable: Bool, busy: Bool) {
        heading.stringValue = english ? "Export Notes" : "导出备忘录"; subtitle.stringValue = english ? "Turn your notes into files you can keep" : "把备忘录整理成可保存的文件"
        formatLabel.stringValue = english ? "Export format" : "导出格式"; scopeLabel.stringValue = english ? "Export scope" : "导出范围"
        destinationLabel.stringValue = english ? "Save location" : "保存位置"
        scope.stringValue = folderCount.map { english ? "\($0) folders, including subfolders" : "已选择 \($0) 个文件夹，包含子文件夹" } ?? (english ? "All folders" : "全部文件夹")
        destination.stringValue = url?.path ?? (english ? "No location selected" : "尚未选择位置")
        destination.toolTip = url?.path
        hint.stringValue = english ? "Some content may be incomplete; detectable issues are listed in the report." : "部分内容可能无法完整导出；可识别的问题会列在结果中。"
        privacy.stringValue = english ? "Processed locally, never uploaded" : "仅在本机处理，不上传内容"
        folderButton.title = english ? "Choose folders" : "选择文件夹"
        destinationButton.title = english ? "Choose location" : "选择位置"; startButton.title = english ? "Export" : "开始导出"; cancelButton.title = english ? "Stop export" : "停止导出"
        outputButton.title = english ? "Show results" : "查看结果"; outputButton.isHidden = lastOutput == nil || busy
        for button in [folderButton, destinationButton, startButton, cancelButton, outputButton] { button.setAccessibilityLabel(button.title) }
        folderButton.isEnabled = !busy; destinationButton.isEnabled = !busy; markdownButton.isEnabled = !busy; htmlButton.isEnabled = !busy
        startButton.isEnabled = url != nil && folderCount != 0 && !scopeUnavailable && !busy
        startButton.tone = startButton.isEnabled ? .primary : .standard; cancelButton.isHidden = !busy
        let root = Bundle.main.bundleURL.deletingLastPathComponent()
        if let data = try? Data(contentsOf: root.appendingPathComponent("manifest.json")), let manifest = try? JSONDecoder().decode(Manifest.self, from: data) { appIcon.image = Assets.packageImage(manifest, root: root) }
        updateBackground(); needsDisplay = true
    }
}
