import Foundation
import Darwin

/// Versioned files in a user-selected directory. A revision is published only after
/// every file has been written; earlier revisions remain untouched on failure.
public struct DocumentArchive {
    public enum ArchiveError: Error, Equatable {
        case invalidIdentifier, invalidPath, invalidArchive, missingDocument, missingRevision, revisionChanged, missingRetainedFile
    }

    public struct Document: Codable, Equatable {
        public var id: String
        public var title: String
        public var revision: String
        public var updatedAt: Date
        public var kind: String? = nil
    }

    private struct Pointer: Codable {
        var format = 1
        var document: Document
    }

    public let root: URL
    private let fm = FileManager.default
    private let marker = ".zbox-document-archive"

    public init(root: URL) { self.root = root.standardizedFileURL }

    private func validID(_ value: String) -> Bool {
        UUID(uuidString: value) != nil && value.count == 36
    }

    private func checkID(_ value: String) throws {
        guard validID(value) else { throw ArchiveError.invalidIdentifier }
    }

    private func checkRelativePath(_ path: String) throws {
        guard WebConfiguration.safeKey(path), path.utf8.count <= 512,
              !path.split(separator: "/").contains(where: { $0.hasPrefix(".zbox-") }) else { throw ArchiveError.invalidPath }
    }

    /// Prevent paths inside an archive from following symlinks or escaping its root.
    private func checkComponents(_ url: URL, under base: URL) throws {
        let base = base.standardizedFileURL
        let url = url.standardizedFileURL
        guard url.path == base.path || url.path.hasPrefix(base.path + "/") else { throw ArchiveError.invalidPath }
        let relative = String(url.path.dropFirst(base.path.count)).split(separator: "/")
        var cursor = base
        for component in relative {
            cursor.appendPathComponent(String(component))
            if (try? cursor.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                throw ArchiveError.invalidPath
            }
        }
    }

    /// Refuse to adopt an existing nonempty folder that was not created as an archive.
    public func prepare() throws {
        var directory: ObjCBool = false
        if fm.fileExists(atPath: root.path, isDirectory: &directory) {
            guard directory.boolValue,
                  (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { throw ArchiveError.invalidArchive }
            let names = try fm.contentsOfDirectory(atPath: root.path)
            guard names.isEmpty || names.contains(marker) else { throw ArchiveError.invalidArchive }
            if names.contains(marker) {
                let url = root.appendingPathComponent(marker)
                try checkComponents(url, under: root)
                guard try Data(contentsOf: url) == Data("zBox document archive 1\n".utf8) else { throw ArchiveError.invalidArchive }
            }
        } else {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
        }
        let markerURL = root.appendingPathComponent(marker)
        if !fm.fileExists(atPath: markerURL.path) { try Data("zBox document archive 1\n".utf8).write(to: markerURL, options: .atomic) }
        let documents = root.appendingPathComponent("documents", isDirectory: true)
        try checkComponents(documents, under: root)
        try fm.createDirectory(at: documents, withIntermediateDirectories: true)
    }

    private func documentRoot(_ id: String) throws -> URL {
        try checkID(id)
        let url = root.appendingPathComponent("documents", isDirectory: true).appendingPathComponent(id, isDirectory: true)
        try checkComponents(url, under: root)
        return url
    }

    private func readPointer(_ id: String) throws -> Pointer {
        let folder = try documentRoot(id), pointer = folder.appendingPathComponent("current.json")
        try checkComponents(pointer, under: root)
        guard fm.fileExists(atPath: pointer.path) else { throw ArchiveError.missingDocument }
        let value = try JSONDecoder().decode(Pointer.self, from: Data(contentsOf: pointer))
        guard value.format == 1, value.document.id == id, validID(value.document.revision) else { throw ArchiveError.invalidArchive }
        return value
    }

    public func list() throws -> [Document] {
        try prepare()
        let documents = root.appendingPathComponent("documents", isDirectory: true)
        let names = try fm.contentsOfDirectory(atPath: documents.path)
        return try names.filter(validID).map { try readPointer($0).document }.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func currentRevision(document id: String) throws -> String { try readPointer(id).document.revision }

    public func read(document id: String, revision: String? = nil, path: String, limit: Int? = nil) throws -> Data {
        try checkRelativePath(path)
        let revisionID = try revision ?? currentRevision(document: id)
        try checkID(revisionID)
        let folder = try documentRoot(id).appendingPathComponent("revisions", isDirectory: true).appendingPathComponent(revisionID, isDirectory: true)
        let file = folder.appendingPathComponent(path)
        try checkComponents(file, under: root)
        guard fm.fileExists(atPath: folder.path) else { throw ArchiveError.missingRevision }
        if let limit {
            guard limit >= 0, (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= limit else { throw ArchiveError.invalidArchive }
        }
        let data = try Data(contentsOf: file)
        if let limit, data.count > limit { throw ArchiveError.invalidArchive }
        return data
    }

    public func revisions(document id: String) throws -> [Document] {
        _ = try readPointer(id)
        let folder = try documentRoot(id).appendingPathComponent("revisions", isDirectory: true)
        try checkComponents(folder, under: root)
        let names = try fm.contentsOfDirectory(atPath: folder.path).filter(validID)
        return try names.map { revision in
            let metadata = folder.appendingPathComponent(revision).appendingPathComponent(".zbox-revision.json")
            try checkComponents(metadata, under: root)
            let value = try JSONDecoder().decode(Document.self, from: Data(contentsOf: metadata))
            guard value.id == id, value.revision == revision else { throw ArchiveError.invalidArchive }
            return value
        }.filter { $0.kind != "draft" }.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func rename(document id: String, title: String) throws {
        try withWriteAccess(document: id) { folder in
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ArchiveError.invalidArchive }
            var pointer = try readPointer(id)
            pointer.document.title = title
            let file = folder.appendingPathComponent("current.json")
            try checkComponents(file, under: root)
            try JSONEncoder().encode(pointer).write(to: file, options: .atomic)
        }
    }

    /// Preserve the current autosaved draft as a version before opening another one.
    public func checkpoint(document id: String) throws {
        try withWriteAccess(document: id) { folder in
            let current = try readPointer(id).document
            guard current.kind == "draft" else { return }
            let revisions = folder.appendingPathComponent("revisions", isDirectory: true)
            let source = revisions.appendingPathComponent(current.revision, isDirectory: true)
            try checkComponents(source, under: root)
            var enumerationError = false
            guard let items = fm.enumerator(at: source, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey], options: [], errorHandler: { _, _ in enumerationError = true; return false }) else { throw ArchiveError.invalidArchive }
            for case let item as URL in items {
                let values = try item.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
                guard values.isSymbolicLink != true, values.isRegularFile == true || values.isDirectory == true else { throw ArchiveError.invalidPath }
            }
            guard !enumerationError else { throw ArchiveError.invalidArchive }
            let revision = UUID().uuidString.lowercased()
            let stage = revisions.appendingPathComponent(".staging-" + revision, isDirectory: true)
            let destination = revisions.appendingPathComponent(revision, isDirectory: true)
            defer { try? fm.removeItem(at: stage) }
            try fm.copyItem(at: source, to: stage)
            let promoted = Document(id: id, title: current.title, revision: revision, updatedAt: Date(), kind: "version")
            try JSONEncoder().encode(promoted).write(to: stage.appendingPathComponent(".zbox-revision.json"), options: .atomic)
            try fm.moveItem(at: stage, to: destination)
            try JSONEncoder().encode(Pointer(document: promoted)).write(to: folder.appendingPathComponent("current.json"), options: .atomic)
            try? fm.removeItem(at: source)
        }
    }

    public func restore(document id: String, revision: String) throws {
        try withWriteAccess(document: id) { folder in
            let current = try readPointer(id)
            guard let target = try revisions(document: id).first(where: { $0.revision == revision }) else { throw ArchiveError.missingRevision }
            var restored = target
            restored.title = current.document.title
            restored.updatedAt = Date()
            let file = folder.appendingPathComponent("current.json")
            try checkComponents(file, under: root)
            try JSONEncoder().encode(Pointer(document: restored)).write(to: file, options: .atomic)
        }
    }

    /// Removes only the managed document directory, never the source files imported by the user.
    public func remove(document id: String) throws {
        try prepare()
        try withWriteAccess(document: id) { folder in
            _ = try readPointer(id)
            try fm.removeItem(at: folder)
        }
    }

    /// Changed files and retained files together describe a complete, standalone revision.
    @discardableResult public func commit(document id: String, title: String, files: [String: Data], draft: Bool = false,
                                           baseRevision: String? = nil, retaining paths: [String] = []) throws -> Document {
        try checkID(id)
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !files.isEmpty,
              (paths.isEmpty || baseRevision != nil), Set(paths).count == paths.count,
              Set(files.keys).isDisjoint(with: paths) else { throw ArchiveError.invalidArchive }
        if let baseRevision { try checkID(baseRevision) }
        for path in Array(files.keys) + paths { try checkRelativePath(path) }
        try prepare()
        return try withWriteAccess(document: id) { folder in
            try writeRevision(id: id, title: title, files: files, draft: draft, baseRevision: baseRevision, retaining: paths, folder: folder)
        }
    }

    // Serialize every change to the document pointer with revision validation and resource reuse.
    private func withWriteAccess<T>(document id: String, _ operation: (URL) throws -> T) throws -> T {
        let folder = try documentRoot(id)
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<T, Error>?
        coordinator.coordinate(writingItemAt: folder, options: [], error: &coordinationError) { url in
            result = Result { try operation(url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw ArchiveError.invalidArchive }
        return try result.get()
    }

    private func writeRevision(id: String, title: String, files: [String: Data], draft: Bool,
                               baseRevision: String?, retaining paths: [String], folder: URL) throws -> Document {
        let isNew = !fm.fileExists(atPath: folder.path)
        let temporaryFolder = root.appendingPathComponent("documents/.creating-" + UUID().uuidString.lowercased(), isDirectory: true)
        let workFolder = isNew ? temporaryFolder : folder
        let previous = isNew ? nil : try readPointer(id).document
        if let baseRevision, previous?.revision != baseRevision { throw ArchiveError.revisionChanged }
        let revisions = workFolder.appendingPathComponent("revisions", isDirectory: true)
        try checkComponents(revisions, under: root)
        try fm.createDirectory(at: revisions, withIntermediateDirectories: true)
        let revision = UUID().uuidString.lowercased()
        let stage = revisions.appendingPathComponent(".staging-" + revision, isDirectory: true)
        let final = revisions.appendingPathComponent(revision, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        var published = false, movedToFinal = false
        defer {
            if !published {
                try? fm.removeItem(at: movedToFinal ? final : stage)
                if isNew { try? fm.removeItem(at: temporaryFolder) }
            }
        }
        for (path, data) in files {
            let destination = stage.appendingPathComponent(path)
            try checkComponents(destination, under: root)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
        }
        if let baseRevision {
            let sourceRoot = revisions.appendingPathComponent(baseRevision, isDirectory: true)
            for path in paths {
                let source = sourceRoot.appendingPathComponent(path)
                try checkComponents(source, under: root)
                guard fm.fileExists(atPath: source.path) else { throw ArchiveError.missingRetainedFile }
                guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw ArchiveError.invalidPath }
                let destination = stage.appendingPathComponent(path)
                try checkComponents(destination, under: root)
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                // COPYFILE_CLONE requests copy-on-write and falls back to a regular copy on other volumes.
                let flags = copyfile_flags_t(COPYFILE_CLONE | COPYFILE_EXCL | COPYFILE_NOFOLLOW)
                guard copyfile(source.path, destination.path, nil, flags) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            }
        }
        let document = Document(id: id, title: title, revision: revision, updatedAt: Date(), kind: draft ? "draft" : "version")
        try JSONEncoder().encode(document).write(to: stage.appendingPathComponent(".zbox-revision.json"), options: .atomic)
        try fm.moveItem(at: stage, to: final)
        movedToFinal = true
        let pointerURL = workFolder.appendingPathComponent("current.json")
        try checkComponents(pointerURL, under: root)
        try JSONEncoder().encode(Pointer(document: document)).write(to: pointerURL, options: .atomic)
        if isNew { try fm.moveItem(at: workFolder, to: folder) }
        published = true
        if previous?.kind == "draft", let oldRevision = previous?.revision {
            let oldFolder = folder.appendingPathComponent("revisions", isDirectory: true).appendingPathComponent(oldRevision, isDirectory: true)
            if (try? checkComponents(oldFolder, under: root)) != nil { try? fm.removeItem(at: oldFolder) }
        }
        return document
    }
}
