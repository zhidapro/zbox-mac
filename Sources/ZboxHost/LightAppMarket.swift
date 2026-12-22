import Foundation
import PluginPackages
import ToolboxCore

struct MarketInfo {
    let manifest: Manifest
    let bytes: Int
    let notes: String
    let screenshots: [URL]
    let permissions: [String]
    let publishedAt: Date?
    let issue: String?
}

/// A single owner for the catalog and user-requested transfers. Views can disappear
/// without cancelling work. Only PluginRuntime owns installed state and process lifetime.
@MainActor
final class LightAppMarket {
    typealias Outcome = Result<String, Error>

    private let runtime: PluginRuntime
    private let store: CatalogStore?
    private let download: MarketDownload
    private var snapshot: CatalogSnapshot?
    private var lastCheck: Date?
    private var enqueuingBatch = false
    private var transfers = [String: Task<Void, Never>]()
    private let previews = NSCache<NSURL, NSData>()
    private var previewRequests = [URL: [(Data?) -> Void]]()

    var changed: (() -> Void)?
    private(set) var refreshing = false
    private(set) var catalogError: String?
    private(set) var progress = [String: Double]()
    private(set) var failures = [String: String]()

    init(runtime: PluginRuntime, resources: URL? = Bundle.main.resourceURL, download: MarketDownload = MarketDownload()) {
        self.runtime = runtime
        self.download = download
        previews.totalCostLimit = 16 * 1024 * 1024
        store = resources.flatMap {
            try? CatalogStore(resources: $0, dataRoot: runtime.dataRoot, hostVersion: runtime.hostVersion,
                              allowedIDs: Set(HostTools.ids))
        }
        snapshot = try? store?.load()
        if snapshot?.isCurrent != true { catalogError = unavailable }
    }

    var needsWelcome: Bool { runtime.needsWelcome }
    func finishWelcome() throws { try runtime.finishWelcome() }

    var ids: [String] {
        let order = snapshot?.releases.mapValues(\.order) ?? [:]
        return HostTools.ids.sorted { (order[$0] ?? .max) < (order[$1] ?? .max) }
    }

    var recommended: [String] { ids.filter { snapshot?.releases[$0]?.recommended == true } }
    var preselected: [String] { recommended.filter { snapshot?.releases[$0]?.preselected == true } }
    var updateIDs: [String] { ids.filter(hasUpdate) }

    private var unavailable: String {
        "暂无有效的轻应用目录，请重新检查更新。 / No valid catalog. Check for updates again."
    }

    func info(_ id: String) -> MarketInfo? {
        guard let snapshot, let app = snapshot.releases[id] else { return nil }
        return MarketInfo(manifest: app.manifest, bytes: app.bytes, notes: app.notes, screenshots: app.screenshots,
                          permissions: app.permissions, publishedAt: app.publishedAt,
                          issue: snapshot.isCurrent ? app.compatibilityIssue : unavailable)
    }

    func hasUpdate(_ id: String) -> Bool {
        guard let state = runtime.states[id], state.installed, let snapshot, snapshot.isCurrent,
              let app = snapshot.releases[id], app.compatibilityIssue == nil,
              let current = PluginCompatibility.version(state.version ?? runtime.manifests[id]?.version ?? "0.0.0"),
              let next = PluginCompatibility.version(app.version) else { return false }
        return current.lexicographicallyPrecedes(next)
    }

    func refresh(force: Bool = false) {
        guard let store, !refreshing else { return }
        if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < 60 { return }
        lastCheck = Date()
        refreshing = true
        Task {
            defer { refreshing = false; changed?() }
            do {
                let data = try await download.catalog()
                snapshot = try store.accept(data)
                catalogError = nil
            } catch {
                catalogError = snapshot?.isCurrent == true
                    ? "无法刷新目录，正在使用已验证的本地版本。 / Using the last verified catalog."
                    : unavailable
            }
        }
        changed?()
    }

    func loadScreenshot(_ url: URL, completion: @escaping (Data?) -> Void) {
        guard let snapshot, snapshot.isCurrent, snapshot.releases.values.contains(where: { $0.screenshots.contains(url) })
        else { completion(nil); return }
        if let data = previews.object(forKey: url as NSURL) { completion(data as Data); return }
        if previewRequests[url] != nil { previewRequests[url]?.append(completion); return }
        previewRequests[url] = [completion]
        Task {
            let data = try? await download.screenshot(url)
            if let data { previews.setObject(data as NSData, forKey: url as NSURL, cost: data.count) }
            previewRequests.removeValue(forKey: url)?.forEach { $0(data) }
        }
    }

    func install(_ id: String, completion: @escaping (Outcome) -> Void = { _ in }) {
        guard transfers[id] == nil, !runtime.changingPackages.contains(id) else {
            completion(.failure(PluginPackageError("正在处理此轻应用。 / Already in progress.")))
            return
        }
        guard let snapshot, snapshot.isCurrent, let release = snapshot.releases[id] else {
            finish(id, .failure(PluginPackageError(unavailable)), completion)
            return
        }
        if let issue = release.compatibilityIssue {
            finish(id, .failure(PluginPackageError(issue)), completion)
            return
        }
        let installed = runtime.states[id]?.installed == true
        guard !installed || hasUpdate(id) else {
            completion(.failure(PluginPackageError("没有可用更新。 / No update available.")))
            return
        }
        let destination = runtime.sessionRoot.appendingPathComponent(UUID().uuidString + ".zbox")
        failures[id] = nil
        progress[id] = 0
        transfers[id] = Task { [self] in
            defer { try? FileManager.default.removeItem(at: destination) }
            let outcome: Outcome
            do {
                try Task.checkCancellation()
                try await download.package(release, to: destination) { [weak self] fraction in
                    Task { @MainActor in self?.report(id, fraction: fraction * 0.9) }
                }
                try Task.checkCancellation()
                report(id, fraction: 0.95)
                outcome = await withCheckedContinuation { continuation in
                    runtime.installOfficial(release, file: destination, validate: { [self] in
                        // Repeat after verification and after any unsaved-document prompt.
                        guard transfers[id]?.isCancelled == false else { throw CancellationError() }
                        guard let current = self.snapshot, current.isCurrent,
                              let active = current.releases[id], active.sha256 == release.sha256,
                              active.version == release.version, active.compatibilityIssue == nil,
                              (runtime.states[id]?.installed == true) == installed, !installed || hasUpdate(id) else {
                            throw PluginPackageError("版本或安装状态已变化，请重试。 / Release or installation changed. Try again.")
                        }
                    }, completion: { continuation.resume(returning: $0) })
                }
            } catch { outcome = .failure(Task.isCancelled ? CancellationError() : error) }
            finish(id, outcome, completion)
        }
        if !enqueuingBatch { changed?() }
    }

    private func report(_ id: String, fraction: Double) {
        guard let previous = progress[id], fraction - previous >= 0.01 else { return }
        progress[id] = fraction
        changed?()
    }

    private func finish(_ id: String, _ result: Outcome, _ completion: (Outcome) -> Void) {
        transfers[id] = nil
        progress[id] = nil
        if case .failure(let error) = result, !(error is CancellationError) { failures[id] = error.localizedDescription }
        changed?()
        completion(result)
    }

    func clearFailure(_ id: String) {
        if failures.removeValue(forKey: id) != nil { changed?() }
    }

    func cancel(_ id: String) {
        guard let task = transfers[id] else { return }
        task.cancel()
        runtime.cancelMarketPreparation(id)
    }

    func cancelAll() { Array(transfers.keys).forEach(cancel) }

    func installAll(_ ids: [String], completion: @escaping ([String: Outcome]) -> Void = { _ in }) {
        var remaining = Set(ids)
        guard !remaining.isEmpty else { completion([:]); return }
        var results = [String: Outcome]()
        // Starting a full library update should trigger a single initial layout.
        enqueuingBatch = true
        defer { enqueuingBatch = false; changed?() }
        for id in remaining.sorted() {
            install(id) { result in
                results[id] = result
                remaining.remove(id)
                if remaining.isEmpty { completion(results) }
            }
        }
    }
}
