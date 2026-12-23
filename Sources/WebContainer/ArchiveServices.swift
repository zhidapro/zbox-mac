import AppKit
import Foundation
import UniformTypeIdentifiers
import ToolboxCore

extension WebApp {
    private func archiveLocation() throws -> DocumentArchiveLocation {
        guard let manifest, let path = ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"] else { throw WebServiceError(code: "storage_unavailable") }
        let archiveName = "ZBox-" + manifest.id
        let defaultParent = manifest.id == "official.wechat-editor" ? OutputDirectory.root(preserving: [archiveName, "zBox-" + manifest.id]) : nil
        return try DocumentArchiveLocation(configurationRoot: URL(fileURLWithPath: path).deletingLastPathComponent(), archiveName: archiveName, defaultParent: defaultParent)
    }
    private func withArchive<T>(_ body: (DocumentArchive) throws -> T) throws -> T {
        let location = try archiveLocation(), parent = try location.selectedParent()
        let access = parent.startAccessingSecurityScopedResource()
        defer { if access { parent.stopAccessingSecurityScopedResource() } }
        let root = location.archiveURL(in: parent.resolvingSymlinksInPath())
        if !FileManager.default.fileExists(atPath: root.path) && (location.hasSelection || location.hasInitializedArchive) {
            throw DocumentArchiveLocation.LocationError.archiveMissing
        }
        let result = try body(DocumentArchive(root: root))
        if FileManager.default.fileExists(atPath: root.path) && !location.hasInitializedArchive { try location.markArchiveInitialized() }
        return result
    }
    private func serializable<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
    }
    func handleArchiveService(id: String, method: String, body: [String: Any]) {
        do {
            guard let manifest, let encoded = try? JSONSerialization.data(withJSONObject: body), encoded.count <= 64 * 1024 else { throw WebServiceError(code: "invalid_arguments") }
            let capabilities = local?.grants ?? Set(manifest.capabilities)
            if local != nil && !["file.save", "transfer.begin", "transfer.append", "transfer.discard"].contains(method) {
                throw WebServiceError(code: "permission_denied")
            }
            if method.hasPrefix("file.") && !capabilities.contains("file.export") { throw WebServiceError(code: "permission_denied") }
            if method.hasPrefix("archive.") && !capabilities.contains("archive.manage") { throw WebServiceError(code: "permission_denied") }
            if method == "network.image" && !capabilities.contains("network.image") { throw WebServiceError(code: "permission_denied") }
            if method == "clipboard.writeRichText" && !capabilities.contains("clipboard.writeRichText") { throw WebServiceError(code: "permission_denied") }
            if method.hasPrefix("transfer.") && capabilities.isDisjoint(with: ["archive.manage", "clipboard.writeRichText", "network.image", "file.export"]) { throw WebServiceError(code: "permission_denied") }
            let value = body["value"] as? [String: Any] ?? [:]
            func required(_ key: String) throws -> String {
                guard let text = value[key] as? String, !text.isEmpty, text.utf8.count <= 1024 else { throw WebServiceError(code: "invalid_arguments") }
                return text
            }
            switch method {
            case "file.save":
                guard let window, window.attachedSheet == nil else { throw WebServiceError(code: "busy") }
                let name = try required("name"), transfer = try required("transfer")
                guard FileExport.validName(name), local == nil || FileExport.validLocalExport(name) else {
                    throw WebServiceError(code: "invalid_filename")
                }
                let data = try transfers.data(id: transfer)
                transfers.discard(id: transfer)
                let panel = NSSavePanel()
                let revision = local?.policy.revision
                if local == nil {
                    panel.directoryURL = try? FileExport.defaultDirectory(for: manifest.id).prepare()
                } else {
                    localSavePanel = panel
                    panel.allowsOtherFileTypes = false
                }
                panel.nameFieldStringValue = name
                panel.canCreateDirectories = true
                if let type = UTType(filenameExtension: (name as NSString).pathExtension) {
                    panel.allowedContentTypes = [type]
                }
                panel.beginSheetModal(for: window) { [weak self] response in
                    guard let self else { return }
                    if let revision {
                        guard localSavePanel === panel, local?.policy.revision == revision, local?.grants.contains("file.export") == true else {
                            serviceReply(id, .failure(WebServiceError(code: "permission_revoked")))
                            return
                        }
                        localSavePanel = nil
                    }
                    guard response == .OK, let url = panel.url else { self.serviceReply(id, .failure(WebServiceError(code: "cancelled"))); return }
                    if revision != nil && !FileExport.validLocalExport(url.lastPathComponent) {
                        serviceReply(id, .failure(WebServiceError(code: "invalid_filename")))
                        return
                    }
                    do {
                        try data.write(to: url, options: .atomic)
                        self.serviceReply(id, .success(url.lastPathComponent))
                    } catch { self.serviceReply(id, .failure(WebServiceError(code: "write_failed"))) }
                }
            case "file.choose":
                guard let window else { throw WebServiceError(code: "unavailable") }
                let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
                panel.canCreateDirectories = true; panel.allowsMultipleSelection = false
                panel.directoryURL = try? FileExport.defaultDirectory(for: manifest.id).prepare()
                panel.beginSheetModal(for: window) { [weak self] response in
                    guard let self else { return }
                    guard response == .OK, let url = panel.url else { self.serviceReply(id, .failure(WebServiceError(code: "cancelled"))); return }
                    if let old = self.exportDirectory { old.stopAccessingSecurityScopedResource() }
                    _ = url.startAccessingSecurityScopedResource(); self.exportDirectory = url
                    self.serviceReply(id, .success(true))
                }
            case "file.write":
                guard let directory = exportDirectory else { throw WebServiceError(code: "directory_not_selected") }
                guard let journal = exportJournal else { throw WebServiceError(code: "storage_unavailable") }
                let transfer = try required("transfer"), name = try required("name")
                let result = try FileExport.write(transfers.data(id: transfer), name: name, directory: directory, journal: journal)
                transfers.discard(id: transfer); serviceReply(id, .success(result))
            case "file.finish":
                if let exportDirectory { exportDirectory.stopAccessingSecurityScopedResource() }; exportDirectory = nil
                serviceReply(id, .success(true))
            case "network.image":
                guard imageRequests.count < 4 else { throw WebServiceError(code: "busy") }
                let url = try required("url"), request = PublicImageRequest()
                imageRequests[id] = request
                request.start(url) { [weak self] result in
                    guard let self, self.imageRequests.removeValue(forKey: id) != nil else { return }
                    do {
                        let (data, mime) = try result.get()
                        let transfer = try self.transfers.insert(data: data)
                        self.serviceReply(id, .success(["id": transfer, "size": data.count, "mime": mime]))
                    } catch { self.serviceReply(id, .failure(WebServiceError(code: "image_download_failed"))) }
                }
            case "archive.choose":
                guard let window, let migrate = value["migrate"] as? Bool else { throw WebServiceError(code: "invalid_arguments") }
                let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true; panel.allowsMultipleSelection = false
                let location = try archiveLocation()
                panel.directoryURL = (try? location.selectedParent()) ?? location.defaultParent
                panel.beginSheetModal(for: window) { [weak self] response in
                    guard let self else { return }
                    guard response == .OK, let parent = panel.url else { self.serviceReply(id, .failure(WebServiceError(code: "cancelled"))); return }
                    do { let root = try location.select(parent: parent, migrate: migrate); self.serviceReply(id, .success(root.path)) }
                    catch { self.serviceReply(id, .failure(self.archiveServiceError(error))) }
                }
            case "archive.location":
                let location = try archiveLocation()
                do { let parent = try location.selectedParent(); serviceReply(id, .success(location.archiveURL(in: parent).path)) }
                catch DocumentArchiveLocation.LocationError.notSelected { serviceReply(id, .success(NSNull())) }
            case "archive.list": serviceReply(id, .success(try serializable(withArchive { try $0.list() })))
            case "archive.versions": serviceReply(id, .success(try serializable(withArchive { try $0.revisions(document: required("id")) })))
            case "archive.rename": try withArchive { try $0.rename(document: required("id"), title: required("title")) }; serviceReply(id, .success(true))
            case "archive.checkpoint": try withArchive { try $0.checkpoint(document: required("id")) }; serviceReply(id, .success(true))
            case "archive.restore": try withArchive { try $0.restore(document: required("id"), revision: required("revision")) }; serviceReply(id, .success(true))
            case "archive.remove": try withArchive { try $0.remove(document: required("id")) }; serviceReply(id, .success(true))
            case "archive.reveal":
                let opened = try withArchive { NSWorkspace.shared.open($0.root) }
                guard opened else { throw WebServiceError(code: "open_failed") }
                serviceReply(id, .success(true))
            case "archive.save", "archive.saveReusing":
                guard let files = value["files"] as? [String: String], !files.isEmpty, files.count <= 256 else { throw WebServiceError(code: "invalid_arguments") }
                var base: String?
                var retained: [String] = []
                if method == "archive.saveReusing" {
                    base = try required("baseRevision")
                    guard let paths = value["retained"] as? [String], paths.count + files.count <= 256 else { throw WebServiceError(code: "invalid_arguments") }
                    retained = paths
                }
                var contents: [String: Data] = [:]
                for (path, transfer) in files { contents[path] = try transfers.data(id: transfer) }
                let result = try withArchive { try $0.commit(document: required("id"), title: required("title"), files: contents, draft: value["draft"] as? Bool == true, baseRevision: base, retaining: retained) }
                Set(files.values).forEach { transfers.discard(id: $0) }
                serviceReply(id, .success(try serializable(result)))
            case "archive.read":
                let document = try required("id"), path = try required("path")
                let (data, revision) = try withArchive { store in
                    let revision = try value["revision"] as? String ?? store.currentRevision(document: document)
                    return (try store.read(document: document, revision: revision, path: path, limit: BoundedTransfers.maximumItem), revision)
                }
                let transfer = try transfers.insert(data: data)
                serviceReply(id, .success(["id": transfer, "size": data.count, "revision": revision]))
            case "transfer.begin":
                guard let size = value["size"] as? Int else { throw WebServiceError(code: "invalid_arguments") }
                serviceReply(id, .success(try transfers.begin(size: size)))
            case "transfer.append":
                guard let offset = value["offset"] as? Int, let data = value["data"] as? String else { throw WebServiceError(code: "invalid_arguments") }
                try transfers.append(id: required("id"), offset: offset, base64: data); serviceReply(id, .success(true))
            case "transfer.chunk":
                guard let offset = value["offset"] as? Int else { throw WebServiceError(code: "invalid_arguments") }
                let result = try transfers.chunk(id: required("id"), offset: offset)
                serviceReply(id, .success(["data": result.data, "next": result.next, "size": result.size]))
            case "transfer.discard": transfers.discard(id: try required("id")); serviceReply(id, .success(true))
            case "clipboard.writeRichText":
                let htmlID = try required("html"), textID = try required("text")
                guard let html = String(data: try transfers.data(id: htmlID), encoding: .utf8),
                      let text = String(data: try transfers.data(id: textID), encoding: .utf8) else { throw WebServiceError(code: "invalid_text") }
                try RichClipboard.write(html: html, text: text, to: .general)
                transfers.discard(id: htmlID); transfers.discard(id: textID); serviceReply(id, .success(true))
            default: throw WebServiceError(code: "unknown_method")
            }
        } catch {
            let mapped = archiveServiceError(error)
            serviceReply(id, .failure(method.hasPrefix("file.") && mapped.code == "archive_failed" ? WebServiceError(code: "file_export_failed") : mapped))
        }
    }
    private func archiveServiceError(_ error: Error) -> WebServiceError {
        if let error = error as? WebServiceError { return error }
        if let error = error as? DocumentArchiveLocation.LocationError {
            switch error {
            case .notSelected: return WebServiceError(code: "directory_not_selected")
            case .staleAuthorization: return WebServiceError(code: "directory_authorization_expired")
            case .notDirectory: return WebServiceError(code: "directory_unavailable")
            case .archiveMissing: return WebServiceError(code: "archive_missing")
            case .destinationExists: return WebServiceError(code: "destination_exists")
            case .nestedDestination: return WebServiceError(code: "nested_destination")
            case .unsafeEntry: return WebServiceError(code: "unsafe_entry")
            case .verificationFailed: return WebServiceError(code: "migration_verification_failed")
            case .invalidName: return WebServiceError(code: "invalid_arguments")
            }
        }
        if let archive = error as? DocumentArchive.ArchiveError {
            if archive == .revisionChanged { return WebServiceError(code: "archive_revision_changed") }
            if archive == .missingRetainedFile { return WebServiceError(code: "archive_resource_missing") }
        }
        if error is FileExport.ExportError { return WebServiceError(code: "invalid_filename") }
        if error is BoundedTransfers.TransferError { return WebServiceError(code: "transfer_failed") }
        return WebServiceError(code: "archive_failed")
    }
}
