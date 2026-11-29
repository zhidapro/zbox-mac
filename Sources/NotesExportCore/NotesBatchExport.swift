import Foundation

public struct NoteExportResult {
    public enum Status: Equatable { case partial, failed, skipped }
    public let noteID: String
    public let title: String
    public let status: Status
    public let relativePath: [String]?
    public let issues: [String]
}

public struct NotesBatchResult {
    public let outputURL: URL
    public let notes: [NoteExportResult]
    public let cancelled: Bool
    public let reportName: String
}

public enum NotesBatchError: Error { case invalidSelection, invalidHierarchy, automationRequired, destinationInsideSource, reportWriteFailed(URL) }
public enum NotesExportFormat { case markdown, html }

/// The database-only stage. Results are deliberately partial until reconciled with Notes automation.
public enum NotesBatchExport {
    public static func export(snapshotURL: URL, containerURL: URL, destination: URL,
                              selectedFolders: Set<Int64>? = nil, format: NotesExportFormat = .markdown,
                              english: Bool = false, readHTML: ((String) throws -> AutomationNote)? = nil,
                              shouldCancel: () -> Bool = { false },
                              progress: (Int, Int) -> Void = { _, _ in }) throws -> NotesBatchResult {
        let sourcePath = containerURL.resolvingSymlinksInPath().standardizedFileURL.path
        let destinationPath = destination.resolvingSymlinksInPath().standardizedFileURL.path
        guard destinationPath != sourcePath, !destinationPath.hasPrefix(sourcePath + "/") else { throw NotesBatchError.destinationInsideSource }
        let hierarchy = try NotesHierarchy(snapshotURL: snapshotURL)
        let store = try NotesStore(snapshotURL: snapshotURL)
        let storeUUID: UUID?
        if format == .html {
            guard readHTML != nil else { throw NotesBatchError.automationRequired }
            storeUUID = try NotesScriptIdentity.storeUUID(snapshotURL: snapshotURL)
        } else { storeUUID = readHTML == nil ? nil : try? NotesScriptIdentity.storeUUID(snapshotURL: snapshotURL) }
        let accounts = Dictionary(uniqueKeysWithValues: hierarchy.accounts.map { ($0.rowID, $0) })
        let folders = Dictionary(uniqueKeysWithValues: hierarchy.folders.map { ($0.rowID, $0) })
        if let selectedFolders, selectedFolders.isEmpty || !selectedFolders.allSatisfy({ folders[$0]?.smart == false }) { throw NotesBatchError.invalidSelection }
        let output = try ExportDirectory(parent: destination)
        var paths: [String: [String]] = [:], visiting = Set<Int64>()
        func makeFolder(_ id: Int64) throws -> [String] {
            let key = "folder:\(id)"
            if let path = paths[key] { return path }
            guard let folder = folders[id], !folder.smart, visiting.insert(id).inserted else { throw NotesBatchError.invalidHierarchy }
            defer { visiting.remove(id) }
            let parentKey: String
            if let parent = folder.parentID {
                _ = try makeFolder(parent); parentKey = "folder:\(parent)"
            } else {
                guard let owner = folder.ownerID, let account = accounts[owner] else { throw NotesBatchError.invalidHierarchy }
                parentKey = "account:\(owner)"
                if paths[parentKey] == nil { paths[parentKey] = try output.folder(id: parentKey, name: account.name) }
            }
            let path = try output.folder(id: key, name: folder.name, parentID: parentKey)
            paths[key] = path; return path
        }
        func included(_ id: Int64) -> Bool {
            guard let selectedFolders else { return true }
            var current: Int64? = id; var seen = Set<Int64>()
            while let id = current, seen.insert(id).inserted {
                if selectedFolders.contains(id) { return true }
                current = folders[id]?.parentID
            }
            return false
        }
        var results: [NoteExportResult] = [], cancelled = false
        let dates = ISO8601DateFormatter()
        let scopedNotes = store.notes.filter { note in
            guard selectedFolders != nil else { return true }
            guard let folderID = note.folderID else { return false }
            return included(folderID)
        }
        for (index, note) in scopedNotes.enumerated() {
            func dateHeader() -> String {
                var header = "---\n"
                if let created = note.created { header += "created: \(dates.string(from: created))\n" }
                if let modified = note.modified { header += "modified: \(dates.string(from: modified))\n" }
                return header + "---\n\n"
            }
            if shouldCancel() { cancelled = true; break }
            defer { progress(index + 1, scopedNotes.count) }
            guard let folderID = note.folderID else {
                results.append(.init(noteID: note.identifier, title: note.title ?? "未命名", status: .skipped, relativePath: nil, issues: ["Note folder is unavailable"])); continue
            }
            guard included(folderID) else { continue }
            guard let folder = folders[folderID], !folder.smart else {
                results.append(.init(noteID: note.identifier, title: note.title ?? "未命名", status: .skipped, relativePath: nil, issues: ["Folder is unavailable or smart"])); continue
            }
            if format == .html {
                do {
                    guard let storeUUID, let readHTML else { throw NotesBatchError.automationRequired }
                    let noteData = try readHTML(NotesScriptIdentity.noteID(storeUUID: storeUUID, rowID: note.rowID))
                    if shouldCancel() { cancelled = true; break }
                    let path = try makeFolder(folderID), folderKey = "folder:\(folderID)"
                    var links: [String: [String]] = [:], conflicts = Set<String>(), issues = ["Some Notes content may not be available"]
                    var assetsKey: String?, assetsName: String?
                    if noteData.attachmentListIncomplete { issues.append("Some attachment details could not be read") }
                    for attachment in noteData.attachments {
                        if shouldCancel() { cancelled = true; break }
                        if links[attachment.contentID] != nil { links.removeValue(forKey: attachment.contentID); conflicts.insert(attachment.contentID); issues.append("Duplicate attachment reference"); continue }
                        if conflicts.contains(attachment.contentID) { continue }
                        do {
                            let row = try NotesScriptIdentity.attachmentRowID(scriptID: attachment.scriptID, storeUUID: storeUUID)
                            let id = try NotesAttachments.identifier(snapshotURL: snapshotURL, attachmentRowID: row, noteRowID: note.rowID)
                            let metadata = try NotesAttachments.metadata(snapshotURL: snapshotURL, attachmentID: id, noteRowID: note.rowID)
                            let data = try NotesMedia.open(container: containerURL, metadata: metadata).read(shouldCancel: shouldCancel)
                            if shouldCancel() { cancelled = true; break }
                            if assetsKey == nil {
                                let key = "assets:\(note.rowID)"
                                let components = try output.folder(id: key, name: (note.title ?? "未命名") + " 附件", parentID: folderKey)
                                assetsKey = key; assetsName = components.last
                            }
                            let url = URL(fileURLWithPath: metadata.fileName), ext = url.pathExtension
                            let safeExtension = !ext.isEmpty && ext.count <= 12 && ext.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.alphanumerics.contains($0) } ? ext : "bin"
                            let title = ext.isEmpty ? metadata.fileName : url.deletingPathExtension().lastPathComponent
                            let name = try output.write(data, title: title, fileExtension: safeExtension, folderID: assetsKey)
                            if let assetsName { links[attachment.contentID] = [assetsName, name] }
                            if safeExtension != ext { issues.append("Attachment extension changed") }
                        } catch { if shouldCancel() { cancelled = true; break }; issues.append("Attachment could not be saved") }
                    }
                    if cancelled { break }
                    let rendered = try NotesHTML.sanitize(noteData.html, localAttachments: links, renderEmbeddedMarkdown: noteData.attachments.isEmpty && !noteData.attachmentListIncomplete)
                    issues.append(contentsOf: rendered.issues)
                    var metadata = ""
                    if let created = note.created { metadata += "<meta name=\"created\" content=\"\(dates.string(from: created))\">" }
                    if let modified = note.modified { metadata += "<meta name=\"modified\" content=\"\(dates.string(from: modified))\">" }
                    let html = rendered.html.replacingOccurrences(of: "</head>", with: metadata + "</head>")
                    let name = try output.write(Data(html.utf8), title: note.title ?? "未命名", fileExtension: "html", folderID: folderKey)
                    results.append(.init(noteID: note.identifier, title: note.title ?? "未命名", status: .partial, relativePath: path + [name], issues: Array(Set(issues)).sorted()))
                } catch {
                    results.append(.init(noteID: note.identifier, title: note.title ?? "未命名", status: note.locked ? .skipped : .failed, relativePath: nil, issues: [note.locked ? "Locked note could not be read" : "Notes content could not be read or written"]))
                }
                continue
            }
            func fallback() -> NoteExportResult? {
                guard let readHTML, let storeUUID else { return nil }
                do {
                    let scriptID = try NotesScriptIdentity.noteID(storeUUID: storeUUID, rowID: note.rowID)
                    let noteData = try readHTML(scriptID)
                    if shouldCancel() { cancelled = true; return nil }
                    let sanitized = try NotesHTML.sanitize(noteData.html)
                    let text = try NotesHTML.plainText(sanitized.html)
                    if shouldCancel() { cancelled = true; return nil }
                    let path = try makeFolder(folderID)
                    let name = try output.write(Data((dateHeader() + NotesMarkdown.plainText(text)).utf8), title: note.title ?? "未命名", fileExtension: "md", folderID: "folder:\(folderID)")
                    var issues = ["Plain text fallback; formatting and attachments may be missing"] + sanitized.issues
                    if !noteData.attachments.isEmpty || noteData.attachmentListIncomplete { issues.append("Attachment requires resolution") }
                    issues = Array(Set(issues)).sorted()
                    return .init(noteID: note.identifier, title: note.title ?? "未命名", status: .partial, relativePath: path + [name], issues: issues)
                } catch { return nil }
            }
            guard !note.locked else {
                if let result = fallback() { results.append(result) }
                else if !cancelled { results.append(.init(noteID: note.identifier, title: note.title ?? "未命名", status: .skipped, relativePath: nil, issues: ["Locked note requires Notes access"])) }
                if cancelled { break }; continue
            }
            guard let blob = note.compressedContent else {
                if let result = fallback() { results.append(result) }
                else if !cancelled { results.append(.init(noteID: note.identifier, title: note.title ?? "未命名", status: .failed, relativePath: nil, issues: ["Note content unavailable"])) }
                if cancelled { break }; continue
            }
            do {
                let content: NotesContent
                do { content = try NotesContent(compressed: blob) }
                catch {
                    if let result = fallback() { results.append(result); continue }
                    if cancelled { break }
                    throw error
                }
                let path = try makeFolder(folderID), folderKey = "folder:\(folderID)"
                var inline: [String: String] = [:], attachments: [String: MarkdownAttachment] = [:], issues = ["Database-only export; some content may be unavailable"]
                var assetsName: String?, assetsKey: String?
                for run in content.runs {
                    if shouldCancel() { cancelled = true; break }
                    guard let id = run.attachmentID, inline[id] == nil, attachments[id] == nil else { continue }
                    if let value = try? NotesAttachments.inlineText(snapshotURL: snapshotURL, attachmentID: id, noteRowID: note.rowID) { inline[id] = value; continue }
                    do {
                        let metadata = try NotesAttachments.metadata(snapshotURL: snapshotURL, attachmentID: id, noteRowID: note.rowID)
                        let file = try NotesMedia.open(container: containerURL, metadata: metadata)
                        let data = try file.read(shouldCancel: shouldCancel)
                        if shouldCancel() { cancelled = true; break }
                        if assetsKey == nil {
                            let key = "assets:\(note.rowID)"
                            let path = try output.folder(id: key, name: (note.title ?? "未命名") + " 附件", parentID: folderKey)
                            assetsKey = key; assetsName = path.last
                        }
                        let url = URL(fileURLWithPath: metadata.fileName)
                        let ext = url.pathExtension
                        let safeExtension = !ext.isEmpty && ext.count <= 12 && ext.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.alphanumerics.contains($0) } ? ext : "bin"
                        let title = ext.isEmpty ? metadata.fileName : url.deletingPathExtension().lastPathComponent
                        let actual = try output.write(data, title: title, fileExtension: safeExtension, folderID: assetsKey)
                        if safeExtension != ext { issues.append("Attachment extension changed") }
                        if let assetsName { attachments[id] = MarkdownAttachment(relativeComponents: [assetsName, actual], isImage: (run.attachmentType ?? "").hasPrefix("public.image") || ["public.png", "public.jpeg", "public.heic"].contains(run.attachmentType ?? "")) }
                    } catch {
                        if shouldCancel() { cancelled = true; break }
                        issues.append("Attachment could not be saved")
                    }
                }
                if cancelled { break }
                let rendered = try NotesMarkdown.render(content, inlineText: inline, attachments: attachments)
                issues.append(contentsOf: rendered.issues)
                let name = try output.write(Data((dateHeader() + rendered.text).utf8), title: note.title ?? "未命名", fileExtension: "md", folderID: folderKey)
                results.append(.init(noteID: note.identifier, title: note.title ?? "未命名", status: .partial, relativePath: path + [name], issues: Array(Set(issues)).sorted()))
            } catch {
                results.append(.init(noteID: note.identifier, title: note.title ?? "未命名", status: .failed, relativePath: nil, issues: ["Could not decode or write note"]))
            }
        }
        func cleanLine(_ text: String) -> String { text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ") }
        let translations = [
            "Database-only export; some content may be unavailable": "仅使用数据库导出，部分内容可能缺失",
            "Note folder is unavailable": "找不到备忘录所属文件夹",
            "Folder is unavailable or smart": "文件夹不可用或为智能文件夹",
            "Locked note requires Notes access": "加锁备忘录需要通过备忘录应用访问",
            "Locked note could not be read": "无法读取加锁备忘录",
            "Note content unavailable": "无法读取备忘录内容",
            "Attachment could not be saved": "附件无法保存",
            "Attachment extension changed": "附件扩展名已更改",
            "Attachment requires resolution": "附件或嵌入对象无法还原",
            "Could not decode or write note": "无法解析或写入备忘录",
            "Notes content could not be read or written": "无法读取或写入备忘录内容",
            "Some Notes content may not be available": "部分备忘录内容可能无法读取",
            "Plain text fallback; formatting and attachments may be missing": "已使用纯文本回退，格式和附件可能缺失",
            "Some attachment details could not be read": "部分附件信息无法读取",
            "Duplicate attachment reference": "附件引用重复，无法可靠匹配",
            "Unsupported paragraph style": "部分段落样式不受支持",
            "Unsupported formatting": "部分格式不受支持",
            "Underline is not represented in Markdown": "Markdown 未保留下划线",
            "Link requires resolution": "链接无法还原",
            "Missing formatting information": "缺少格式信息",
            "Image requires resolution": "图片无法还原",
            "Unsupported embedded content or styling": "部分嵌入内容或样式不受支持",
            "Unsupported HTML element": "部分 HTML 元素不受支持",
            "Some HTML formatting omitted": "部分 HTML 格式已省略",
            "Embedded Markdown could not be rendered": "正文中的 Markdown 未能渲染，已保留原文",
            "Embedded Markdown kept as text to preserve content": "为保留原有格式、图片或链接，正文中的 Markdown 已按原文导出",
            "HTML nesting too deep": "HTML 层级过深"
        ]
        var report = english ? "Notes export report\n" : "备忘录导出报告\n"
        report += cancelled ? (english ? "Stopped by user\n\n" : "用户已停止导出\n\n") : (english ? "Export finished\n\n" : "导出已结束\n\n")
        for item in results {
            let status: String
            switch item.status {
            case .partial: status = english ? "Exported" : "已导出"
            case .failed: status = english ? "Failed" : "失败"
            case .skipped: status = english ? "Skipped" : "已跳过"
            }
            report += "[\(status)] \(cleanLine(item.title))\n"
            if let path = item.relativePath { report += "  \(path.joined(separator: "/"))\n" }
            for issue in item.issues { report += "  - \(english ? issue : translations[issue] ?? issue)\n" }
            report += "\n"
        }
        let reportName: String
        do { reportName = try output.write(Data(report.utf8), title: english ? "Export report" : "导出报告", fileExtension: "txt") }
        catch { throw NotesBatchError.reportWriteFailed(output.url) }
        return NotesBatchResult(outputURL: output.url, notes: results, cancelled: cancelled, reportName: reportName)
    }
}
