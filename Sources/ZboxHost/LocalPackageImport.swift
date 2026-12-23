import AppKit
import PluginPackages
import ToolboxCore
import ToolboxUI
import UniformTypeIdentifiers

/// Own the prepared snapshot for exactly as long as its review page is on screen.
final class LocalInspection {
    let file: URL
    let expectedID: String?
    var preview: LocalPreview?
    var issue: String?
    var committing = false

    init(file: URL, expectedID: String?) {
        self.file = file
        self.expectedID = expectedID
    }
}

extension HostApp {
    func chooseLightAppPackage(updating id: String? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["zbox", "zhplugin"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = id == nil
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let file = panel.urls.first else { return }
        if let id {
            beginInspection(file, expectedID: id)
        } else if window?.page == "local:import" {
            pendingPackageImports.insert(contentsOf: panel.urls.dropFirst(), at: 0)
            beginInspection(file, expectedID: nil)
        } else {
            application(NSApp, open: panel.urls)
        }
    }

    // Finder can deliver files before the asynchronous runtime startup has finished.
    func application(_ application: NSApplication, open urls: [URL]) {
        pendingPackageImports.append(contentsOf: urls.filter {
            $0.isFileURL && ["zbox", "zhplugin"].contains($0.pathExtension.lowercased())
        })
        guard runtime != nil else { return }
        if importingPackage, !pendingPackageImports.isEmpty {
            // A second Finder request can arrive while the first review is minimized.
            showWindow()
            window?.render()
        } else { processNextImport() }
    }

    func processNextImport() {
        guard !importingPackage, !pendingPackageImports.isEmpty, !quitting else { return }
        beginInspection(pendingPackageImports.removeFirst(), expectedID: nil)
    }

    func advanceImportQueue() {
        importingPackage = false
        DispatchQueue.main.async { [weak self] in self?.processNextImport() }
    }

    private func beginInspection(_ file: URL, expectedID: String?) {
        guard !quitting, window?.localInspection?.committing != true else { return }
        importingPackage = true
        showWindow()
        guard let window else { advanceImportQueue(); return }
        let inspection = LocalInspection(file: file, expectedID: expectedID)
        window.localInspection = inspection
        window.navigate("local:import")
        guard window.page == "local:import" else {
            window.localInspection = nil
            advanceImportQueue()
            return
        }
        window.scroll?.contentView.scroll(to: .zero)
        runtime.previewLocal(PluginInstallRequest(file: file)) { [weak window, weak inspection] result in
            guard let window, let inspection, window.localInspection === inspection else { return }
            do {
                let preview = try result.get()
                if let expectedID, expectedID != preview.manifest.id {
                    throw PluginPackageError(window.t("请选择 \(expectedID) 的更新包。所选轻应用的 ID 为 \(preview.manifest.id)。",
                                                       "Select an update for \(expectedID). This package belongs to \(preview.manifest.id)."))
                }
                inspection.preview = preview
            } catch { inspection.issue = error.localizedDescription }
            window.render()
        }
    }

    func handleLocalAdoption(_ id: String) -> Bool {
        guard runtime.needsLocalAdoption(id), runtime.states[id]?.enabled == true else { return false }
        showWindow()
        window?.confirmLocalAdoption(id, openAfter: true)
        return true
    }

    func presentLocalLaunchFailure(_ id: String, message: String) -> Bool {
        guard PluginRuntime.isLocal(id), runtime.states[id]?.installed == true else { return false }
        showWindow()
        guard let window else { return false }
        window.navigate("details:" + id)
        // Only retry in response to a new explicit click. Escape/Return must never relaunch a broken app.
        let previous = runtime.previousVersion(id)
        let suggestion = previous.map { version in
            window.t("可恢复至 \(version)，也可以返回详情重试。", "Restore \(version), or return to details to try again.")
        } ?? window.t("可在详情中重试、重新导入或卸载。", "Retry, reimport or uninstall from the details page.")
        let name = window.marketName(id)
        if presentReminder(title: window.t("「\(name)」未能打开", "Couldn’t open \(name)"),
                           message: String(message.prefix(220)), primary: window.t("返回详情", "Details"),
                           secondary: previous == nil ? window.t("重新导入", "Reimport") : window.t("恢复上一版本", "Restore version"),
                           accessory: window.localHelp(suggestion)) {
            if previous != nil { window.navigate("local:restore:" + id) }
            else { chooseLightAppPackage(updating: id) }
        }
        return true
    }
}

extension HostWindow {
    var localLanguage: String { host.context["language"] ?? "zh-CN" }

    func isLocalApp(_ id: String) -> Bool {
        PluginRuntime.isLocal(id) && host.runtime.states[id]?.installed == true
    }

    func localHelp(_ text: String) -> NSTextField {
        let help = label(text, size: 12, secondary: true)
        help.preferredMaxLayoutWidth = 352
        return help
    }

    func confirmLocalAdoption(_ id: String, openAfter: Bool) {
        guard host.runtime.needsLocalAdoption(id), let app = host.runtime.manifests[id] else { return }
        let name = marketName(id)
        let scope = localCapabilities(app).filter(\.toggleable).map(\.title).joined(separator: " · ")
        let reason = t("「\(name)」来自旧版本的本地安装，开发者身份未经验证。继续后会保留草稿和设置，请重新确认权限。",
                       "\(name) is a local installation from an earlier version. The developer is unverified. Keep your data and review permissions before use.")
        let help = t("仅离线运行，写入剪贴板和导出文件默认关闭。", "Offline only. Clipboard and file export start off.")
        let summary = id + "\n" + (scope.isEmpty ? "" : scope + "\n") + help + "\nbusiness/\(id)/"
        guard presentReminder(title: t("沿用已安装的轻应用？", "Keep this local light app?"), message: reason,
                              primary: t("暂不使用", "Not now"), secondary: t("确认沿用", "Continue"),
                              accessory: localHelp(summary)) else {
            navigate("details:" + id)
            return
        }
        host.runtime.adoptLocal(id) { [weak self] result in
            guard let self else { return }
            do {
                _ = try result.get()
                if openAfter { host.openTool(id) }
                else { render() }
            } catch { showError(error.localizedDescription) }
        }
    }

    func confirmLocalImport(_ review: LocalInspection) {
        guard localInspection === review, let preview = review.preview, !review.committing,
              preview.kind != .current else { return }
        let app = preview.manifest, name = app.localizedName(localLanguage)
        let title: String, action: String, note: String
        switch preview.kind {
        case .current: return
        case .update:
            let previous = host.runtime.states[app.id]?.version ?? "—"
            let version = app.version ?? "—"
            title = t("更新「\(name)」？", "Update \(name)?")
            action = t("更新并沿用", "Update and keep")
            note = t("从 \(previous) 更新到 \(version)，沿用草稿、设置和快捷键。", "Update from \(previous) to \(version) and keep drafts, settings and shortcuts.")
        case .repair:
            title = t("修复「\(name)」？", "Repair \(name)?")
            action = t("修复", "Repair")
            note = t("使用已核对的同版本文件替换安装内容，保留应用数据。", "Replace damaged files with this verified copy of the same version. Keep local data.")
        case .reinstall, .install:
            title = preview.inheritsData ? t("沿用本机数据并重装？", "Reinstall and reuse data?") : t("导入「\(name)」？", "Import \(name)?")
            action = preview.inheritsData ? t("重装并沿用", "Reinstall and keep") : t("导入", "Import")
            note = preview.inheritsData
                ? t("继续后将允许它使用保留的草稿、设置和快捷键。", "This app will be able to use retained drafts, settings and shortcuts.")
                : t("安装后不会自动运行。", "Installation will not start the app.")
        }
        let warning = app.runtime == "native" ? localNativeWarning :
            t("开发者身份未经验证。请仅导入可信来源的文件。", "The developer is unverified. Only import files you trust.")
        let keep = preview.kind == .update ? t("保留当前版本", "Keep current") : t("取消", "Cancel")
        guard presentReminder(title: title, message: warning + "\n" + note, primary: keep, secondary: action, accessory: localHelp(app.id)),
              localInspection === review, !review.committing else { return }
        review.committing = true
        render()
        host.runtime.commitLocal(preview) { [weak self, weak review] result in
            guard let self, let review, localInspection === review else { return }
            review.committing = false
            switch result {
            case .success(let id):
                do { try host.runtime.finishWelcome() }
                catch { showError(error.localizedDescription) }
                let version = app.version ?? ""
                let status = host.runtime.states[id]?.enabled == true ? t("点击「打开」开始使用。", "Click Open to get started.") : t("仍为停用状态。", "The app is still disabled.")
                let done = t("已安装 \(name) \(version)。", "Installed \(name) \(version). ") + status
                if !host.pendingPackageImports.isEmpty { marketView.updateReport = done }
                localReport = (id, done)
                navigate("details:" + id)
            case .failure(let error):
                review.issue = error.localizedDescription
                review.preview = nil
                render()
            }
        }
    }

    func confirmLocalRestore(_ id: String, version: String) {
        guard host.runtime.previousVersion(id) == version else { render(); return }
        let name = marketName(id)
        guard presentReminder(title: t("恢复到 \(version)？", "Restore \(version)?"),
                              message: t("「\(name)」将恢复到上一个可用版本。保留当前草稿、设置和快捷键。", "Restore the last working version of \(name). Keep your current drafts, settings and shortcuts."),
                              primary: t("取消", "Cancel"), secondary: t("恢复上一版本", "Restore version"),
                              accessory: localHelp(t("已关闭的权限不会自动开启，已导出的文件不受影响。", "Disabled permissions stay off. Exported files are unaffected."))),
              host.runtime.previousVersion(id) == version else { return }
        host.runtime.restoreLocal(id) { [weak self] result in
            guard let self else { return }
            do {
                _ = try result.get()
                localReport = (id, t("已恢复至 \(version)。保留了当前草稿和设置。", "Restored \(version) with your drafts and settings."))
                navigate("details:" + id)
            } catch { showError(error.localizedDescription) }
        }
    }
}
