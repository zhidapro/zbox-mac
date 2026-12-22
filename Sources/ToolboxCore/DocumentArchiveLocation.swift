import Foundation

/// Remembers a user-selected parent directory and moves an archive only by
/// copying and verifying it. The previous location is never deleted.
public struct DocumentArchiveLocation {
    public enum LocationError: Error, Equatable {
        case notSelected, staleAuthorization, notDirectory, archiveMissing, invalidName, destinationExists, nestedDestination, unsafeEntry, verificationFailed
    }
    public let configurationRoot: URL
    public let archiveName: String
    public let defaultParent: URL?
    private let fm = FileManager.default
    private var bookmarkURL: URL { configurationRoot.appendingPathComponent("archive-location.bookmark") }
    private var initializedURL: URL { configurationRoot.appendingPathComponent("archive-initialized") }
    public var hasSelection: Bool { fm.fileExists(atPath: bookmarkURL.path) }
    public var hasInitializedArchive: Bool { fm.fileExists(atPath: initializedURL.path) }

    public func markArchiveInitialized() throws {
        try fm.createDirectory(at: configurationRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data().write(to: initializedURL, options: .atomic)
    }

    public init(configurationRoot: URL, archiveName: String, defaultParent: URL? = nil) throws {
        guard WebConfiguration.safeKey(archiveName), !archiveName.contains("/"), !archiveName.hasPrefix(".") else { throw LocationError.invalidName }
        self.configurationRoot = configurationRoot
        self.archiveName = archiveName
        self.defaultParent = defaultParent
    }

    public func selectedParent() throws -> URL {
        guard fm.fileExists(atPath: bookmarkURL.path) else {
            guard let defaultParent else { throw LocationError.notSelected }
            try fm.createDirectory(at: defaultParent, withIntermediateDirectories: true)
            return defaultParent
        }
        let data = try Data(contentsOf: bookmarkURL)
        var stale = false
        let result = try URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else { throw LocationError.staleAuthorization }
        var directory: ObjCBool = false
        guard fm.fileExists(atPath: result.path, isDirectory: &directory), directory.boolValue else { throw LocationError.notDirectory }
        return result
    }

    /// Use the same directory for display, reads, writes and moves, including older libraries.
    public func archiveURL(in parent: URL) -> URL {
        let current = parent.appendingPathComponent(archiveName, isDirectory: true)
        guard archiveName.hasPrefix("ZBox-"), !fm.fileExists(atPath: current.path) else { return current }
        let legacy = parent.appendingPathComponent("z" + archiveName.dropFirst(), isDirectory: true)
        return fm.fileExists(atPath: legacy.path) ? legacy : current
    }

    /// Call only after the user chooses a directory in the system panel. A failed
    /// copy, validation, or bookmark write leaves the old selection unchanged.
    @discardableResult public func select(parent: URL, migrate: Bool) throws -> URL {
        var directory: ObjCBool = false
        guard parent.isFileURL, fm.fileExists(atPath: parent.path, isDirectory: &directory), directory.boolValue else { throw LocationError.notDirectory }
        let access = parent.startAccessingSecurityScopedResource()
        defer { if access { parent.stopAccessingSecurityScopedResource() } }
        let selected = parent.resolvingSymlinksInPath().standardizedFileURL
        let destination = archiveURL(in: selected)
        if migrate && (fm.fileExists(atPath: bookmarkURL.path) || defaultParent != nil) {
            let oldParent = try selectedParent()
            let oldAccess = oldParent.startAccessingSecurityScopedResource()
            defer { if oldAccess { oldParent.stopAccessingSecurityScopedResource() } }
            let oldRoot = archiveURL(in: oldParent.resolvingSymlinksInPath().standardizedFileURL)
            let oldExists = fm.fileExists(atPath: oldRoot.path)
            if !oldExists && (hasSelection || hasInitializedArchive) {
                // A moved archive can be reattached, but an empty or unrelated folder
                // must never be mistaken for the missing library.
                guard oldRoot != destination, fm.fileExists(atPath: destination.appendingPathComponent(".zbox-document-archive").path) else { throw LocationError.archiveMissing }
                try DocumentArchive(root: destination).prepare()
            }
            if oldRoot != destination && oldExists {
                guard !destination.path.hasPrefix(oldRoot.path + "/"), !oldRoot.path.hasPrefix(destination.path + "/") else { throw LocationError.nestedDestination }
                guard !fm.fileExists(atPath: destination.path) else { throw LocationError.destinationExists }
                try DocumentArchive(root: oldRoot).prepare()
                let staged = selected.appendingPathComponent(".zbox-migration-" + UUID().uuidString.lowercased(), isDirectory: true)
                defer { try? fm.removeItem(at: staged) }
                _ = try tree(at: oldRoot)
                try fm.copyItem(at: oldRoot, to: staged)
                let sourceTree = try tree(at: oldRoot), copiedTree = try tree(at: staged)
                guard sourceTree == copiedTree else { throw LocationError.verificationFailed }
                for path in sourceTree.files {
                    guard fm.contentsEqual(atPath: oldRoot.appendingPathComponent(path).path,
                                           andPath: staged.appendingPathComponent(path).path) else { throw LocationError.verificationFailed }
                }
                try fm.moveItem(at: staged, to: destination)
            }
        }
        // Existing archives may be opened, but never claim an unrelated directory.
        try DocumentArchive(root: destination).prepare()
        let bookmark = try parent.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        try fm.createDirectory(at: configurationRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try bookmark.write(to: bookmarkURL, options: .atomic)
        return destination
    }

    private struct Tree: Equatable { var files: [String] = []; var directories: [String] = [] }
    private func tree(at root: URL) throws -> Tree {
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        var enumerationFailed = false
        guard let enumeration = fm.enumerator(at: base, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey], options: [], errorHandler: { _, _ in enumerationFailed = true; return false }) else { throw LocationError.verificationFailed }
        var result = Tree()
        for case let url as URL in enumeration {
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
            guard values.isSymbolicLink != true else { throw LocationError.unsafeEntry }
            let components = url.standardizedFileURL.pathComponents
            let baseComponents = base.pathComponents
            guard components.starts(with: baseComponents), components.count > baseComponents.count else { throw LocationError.unsafeEntry }
            let path = components.dropFirst(baseComponents.count).joined(separator: "/")
            if values.isDirectory == true { result.directories.append(path) }
            else if values.isRegularFile == true { result.files.append(path) }
            else { throw LocationError.unsafeEntry }
        }
        guard !enumerationFailed else { throw LocationError.verificationFailed }
        result.files.sort(); result.directories.sort()
        return result
    }
}
