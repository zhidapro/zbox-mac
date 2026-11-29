import AppKit
import CryptoKit
import ImageIO
import ToolboxCore
import ToolboxUI

private func clipboardDigest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

private enum ClipboardSnapshot {
    case text(String), files([String]), image(Data, fallbackText: String?), pixels(CGImage)

    init?(_ board: NSPasteboard) {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            self = .files(urls.map(\.path))
        } else if let type = board.availableType(from: [.png, .tiff]), let data = board.data(forType: type), !data.isEmpty {
            self = .image(data, fallbackText: board.string(forType: .string))
        } else if let image = NSImage(pasteboard: board), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            self = .pixels(cg)
        } else if let text = board.string(forType: .string), !text.isEmpty { self = .text(text) }
        else { return nil }
    }

    func prepare(source: String, date: Date) throws -> ClipboardIndex.Edit {
        var record: ClipboardRecord
        switch self {
        case .text(let value): record = ClipboardRecord(kind: "text", text: value, digest: clipboardDigest(Data(value.utf8)), source: source)
        case .files(let paths): record = ClipboardRecord(kind: "files", files: paths, digest: clipboardDigest(try JSONEncoder().encode(paths)), source: source)
        case let .image(buffer, fallbackText):
            if let sourceImage = CGImageSourceCreateWithData(buffer as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(sourceImage, 0, nil) {
                return try Self.prepareImage(cg, source: source, date: date)
            }
            guard let fallbackText, !fallbackText.isEmpty else { throw WireError.invalid }
            return try ClipboardSnapshot.text(fallbackText).prepare(source: source, date: date)
        case let .pixels(cg):
            return try Self.prepareImage(cg, source: source, date: date)
        }
        record.date = date
        return .capture(record, nil)
    }

    private static func prepareImage(_ cg: CGImage, source: String, date: Date) throws -> ClipboardIndex.Edit {
        guard let data = pngData(cg) else { throw WireError.invalid }
        var record = ClipboardRecord(kind: "image", text: "\(cg.width) × \(cg.height)", image: UUID().uuidString + ".png", digest: clipboardDigest(data), source: source)
        record.date = date
        return .capture(record, data)
    }
}

private final class ClipboardCapture {
    let count: Int, source: String
    let operation = BlockOperation()
    var result: Result<(Int, [ClipboardRecord]), Error>?
    var milliseconds = 0.0
    init(count: Int, source: String) { self.count = count; self.source = source }
}

final class ClipboardHistory {
    unowned let app: UtilityApp
    let root: URL
    var images: URL { index.images }
    var records: [ClipboardRecord]
    var settings: [String: String]
    let pasteboard: NSPasteboard
    private let index: ClipboardIndex
    private let queue = DispatchQueue(label: "zBox.clipboard.history", qos: .userInitiated)
    private var pending = [ClipboardCapture]()
    private var revision: Int
    private var stopped = false
    private(set) var lastPersistMS = 0.0
    private var change: Int
    private var timer: Timer?
    private let thumbnails = NSCache<NSString, NSImage>()
    private var activationObserver: NSObjectProtocol?
    private var activeSource = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
    private var excludedSources: Set<String> {
        Set((settings["excluded"] ?? "").split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
    }
    private var lastCleanup = Date()
    init(app: UtilityApp, root: URL, pasteboard: NSPasteboard = .general) throws {
        self.app = app; self.root = root; self.pasteboard = pasteboard; change = pasteboard.changeCount
        settings = Self.readSettings(root) ?? [:]
        index = try ClipboardIndex(root: root, limits: ClipboardLimits(settings))
        records = index.records; revision = index.revision
        thumbnails.totalCostLimit = 24 * 1024 * 1024
        index.didDiscardImage = { [thumbnails] name in thumbnails.removeObject(forKey: name as NSString) }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let source = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier ?? "unknown"
            self?.updateSource(source)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.poll() }
    }
    private static func readSettings(_ root: URL) -> [String: String]? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("settings.json")) else { return nil }
        return try? JSONDecoder().decode([String: String].self, from: data)
    }
    func reloadSettings() throws {
        let previous = ClipboardLimits(settings)
        if let saved = Self.readSettings(root) { settings = saved }
        ignoreCurrentChange()
        let excluded = excludedSources
        for job in pending where excluded.contains(job.source.lowercased()) || (job.source == "unknown" && !excluded.isEmpty) {
            job.operation.cancel()
        }
        let limits = ClipboardLimits(settings)
        if previous != limits || indexLimitsNeedRetry {
            do { try performIndex { try index.configure(limits) }; indexLimitsNeedRetry = false }
            catch { indexLimitsNeedRetry = true; throw error }
        }
    }
    private var indexLimitsNeedRetry = false
    func stopPolling() {
        timer?.invalidate(); timer = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }; activationObserver = nil
    }
    func stop() {
        stopPolling(); stopped = true
        pending.forEach { $0.operation.cancel() }
        queue.sync {} // No file mutations can outlive stop/EOF or a following host data cleanup.
        pending.removeAll()
    }
    deinit { stopPolling() }
    private func updateSource(_ source: String) {
        guard source != activeSource else { return }
        if excludedSources.contains(activeSource.lowercased()) || excludedSources.contains(source.lowercased()) { ignoreCurrentChange() }
        activeSource = source
    }
    func ignoreCurrentChange() { change = pasteboard.changeCount }
    func thumbnail(named name: String) -> NSImage? {
        if let cached = thumbnails.object(forKey: name as NSString) { return cached }
        guard let thumbnail = scaledImage(named: name, maximumPixelSize: 504) else { return nil }
        let image = NSImage(cgImage: thumbnail, size: .zero)
        thumbnails.setObject(image, forKey: name as NSString, cost: thumbnail.bytesPerRow * thumbnail.height)
        return image
    }
    func trimThumbnailsForReopen() {
        for record in records.dropFirst(12) {
            if let name = record.image { thumbnails.removeObject(forKey: name as NSString) }
        }
    }
    func scaledImage(named name: String, maximumPixelSize: Int) -> CGImage? {
        guard ClipboardIndex.safeImageName(name),
              let source = CGImageSourceCreateWithURL(images.appendingPathComponent(name) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ] as CFDictionary)
    }
    func poll() {
        guard !stopped else { return }
        if Date().timeIntervalSince(lastCleanup) > 3600 {
            lastCleanup = Date()
            queue.async { [weak self, index] in
                let result = Result { try index.apply(.prune); return (index.revision, index.records) }
                DispatchQueue.main.async { self?.receive(result) }
            }
        }
        let count = pasteboard.changeCount
        guard count != change, pending.count < 2 else { return }
        let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
        updateSource(source)
        guard count != change else { return }
        guard !excludedSources.contains(source.lowercased()), source != "unknown" || excludedSources.isEmpty else { change = count; return }
        let started = ProcessInfo.processInfo.systemUptime
        guard let snapshot = ClipboardSnapshot(pasteboard), pasteboard.changeCount == count else { return }
        let job = ClipboardCapture(count: count, source: source), date = Date()
        change = count; pending.append(job)
        job.operation.addExecutionBlock { [weak job, index] in
            guard let job else { return }
            job.result = Result {
                let edit = try snapshot.prepare(source: source, date: date)
                if !job.operation.isCancelled { try index.apply(edit) }
                return (index.revision, index.records)
            }
            job.milliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
        }
        queue.async { [weak self] in
            job.operation.start()
            DispatchQueue.main.async { self?.complete(job) }
        }
    }
    private func complete(_ job: ClipboardCapture) {
        guard let offset = pending.firstIndex(where: { $0 === job }) else { return }
        pending.remove(at: offset)
        guard let result = job.result, !stopped else { return }
        if !job.operation.isCancelled, case .failure = result, change == job.count, pasteboard.changeCount == job.count { change = job.count &- 1 }
        if !job.operation.isCancelled { lastPersistMS = job.milliseconds }
        receive(result)
    }
    private func receive(_ result: Result<(Int, [ClipboardRecord]), Error>) {
        guard !stopped else { return }
        switch result {
        case let .success((version, current)):
            if version > revision {
                revision = version; records = current
                app.clipboardPanel?.reload()
            }
        case .failure: app.status.stringValue = app.t("剪贴板历史保存失败，请检查磁盘空间。", "History could not be saved. Check disk space.")
        }
    }
    /// Tests and explicit user operations may wait for older captures. Polling and search never wait.
    func finishPending() { queue.sync {}; for job in pending { complete(job) } }
    var testMetrics: [String: String] {
        queue.sync { ["indexWrites": String(index.writes), "directoryScans": String(index.directoryScans), "persistMS": String(lastPersistMS)] }
    }
    private func performIndex(_ work: () throws -> Void) throws {
        let snapshot = try queue.sync { try work(); return (index.revision, index.records) }
        receive(.success(snapshot))
    }
    func remove(_ id: String) {
        do { try performIndex { try index.apply(.delete(id)) } } catch { showClipboardError(app.t("删除失败", "Could not delete history")) }
    }
    func clear() {
        pending.forEach { $0.operation.cancel() }; ignoreCurrentChange()
        do { try performIndex { try index.apply(.clear) }; thumbnails.removeAllObjects() }
        catch { showClipboardError(app.t("清空失败", "Could not clear history")) }
    }
    func performCopy(_ record: ClipboardRecord, paste: Bool) {
        do { try copy(record, paste: paste) } catch { showClipboardError(error.localizedDescription) }
    }
    func copy(_ record: ClipboardRecord?, paste: Bool) throws {
        guard let record else { throw WireError.invalid }
        if record.kind == "files" {
            let missing = record.files.filter { !FileManager.default.isReadableFile(atPath: $0) }
            guard missing.isEmpty else { repair(record, missing: missing); return }
        }
        let pb = pasteboard
        var success = false
        if record.kind == "text" { pb.clearContents(); success = pb.setString(record.text, forType: .string) }
        else if record.kind == "files" { pb.clearContents(); success = pb.writeObjects(record.files.map { NSURL(fileURLWithPath: $0) }) }
        else if let name = record.image, let image = NSImage(contentsOf: images.appendingPathComponent(name)) { pb.clearContents(); success = pb.writeObjects([image]) }
        guard success else { throw UtilityError.message(app.t("内容已不可用，未执行复制。", "Content is unavailable; nothing was copied.")) }
        ignoreCurrentChange()
        if paste { try performIndex { try index.apply(.promote(record.id)) } }
        app.copied(paste: paste)
    }
    func showClipboardError(_ message: String) {
        _ = presentReminder(title: app.t("暂时无法完成", "Unable to complete"), message: message, primary: app.t("返回", "Back"))
    }
    func repair(_ record: ClipboardRecord, missing: [String]) {
        guard presentReminder(title: app.t("文件引用已失效", "File references unavailable"),
                              message: app.t("请选择原文件的新位置后重试。\n", "Choose the files’ new locations and try again.\n") + missing.joined(separator: "\n"),
                              primary: app.t("取消", "Cancel"), secondary: app.t("重新关联", "Relink")) else { return }
        var replacements = record.files
        for path in missing {
            let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = false
            panel.message = app.t("重新关联：", "Relink: ") + path
            guard panel.runModal() == .OK, let url = panel.url else { return }
            if let index = replacements.firstIndex(of: path) { replacements[index] = url.path }
        }
        do {
            let digest = clipboardDigest(try JSONEncoder().encode(replacements))
            try performIndex { try index.apply(.relink(record.id, replacements, digest)) }
            app.status.stringValue = app.t("已更新引用，请再次点击复制或填入。", "References updated. Click Copy or Paste again.")
        } catch { showClipboardError(app.t("保存引用失败", "Could not save references")) }
    }
}
