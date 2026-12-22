import AppKit
import PluginPackages
import ToolboxUI
import UniformTypeIdentifiers

extension HostApp {
    func chooseLightAppPackage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["zbox", "zhplugin"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        application(NSApp, open: panel.urls)
    }

    // Finder can deliver files before the asynchronous runtime startup has finished.
    func application(_ application: NSApplication, open urls: [URL]) {
        pendingPackageImports.append(contentsOf: urls.filter {
            $0.isFileURL && ["zbox", "zhplugin"].contains($0.pathExtension.lowercased())
        })
        if runtime != nil { processNextImport() }
    }

    func processNextImport() {
        guard !importingPackage, !pendingPackageImports.isEmpty, !quitting else { return }
        importingPackage = true
        showWindow()
        let file = pendingPackageImports.removeFirst()
        let en = context["language"] == "en"
        let message = en
            ? "“\(file.lastPathComponent)” may contain executable code. Only import files from a source you trust."
            : "「\(file.lastPathComponent)」可能包含可执行程序。请仅导入来源可信的文件。"
        func next() {
            importingPackage = false
            DispatchQueue.main.async { [weak self] in self?.processNextImport() }
        }
        guard presentReminder(title: en ? "Import light app?" : "导入轻应用？", message: message,
                              primary: en ? "Cancel" : "取消", secondary: en ? "Import" : "导入") else { next(); return }
        runtime.importPackage(PluginInstallRequest(file: file)) { [weak self] result in
            defer { next() }
            guard let self else { return }
            do {
                let id = try result.get()
                try runtime.finishWelcome()
                window?.navigate("details:" + id)
            } catch { showError(error.localizedDescription) }
        }
    }
}
