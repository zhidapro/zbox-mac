import Foundation
import os

/// The light app owns writes. The host reads the same snapshot for settings and export.
public struct PromptStore: Sendable {
    private let file: URL
    // Keep at most one small, validated snapshot. Always re-read the file before
    // saving, even if its size and modification date have not changed.
    private let validated = OSAllocatedUnfairLock<Data?>(initialState: nil)

    public init(root: URL) {
        file = root.appendingPathComponent("library.json")
    }

    private func read() throws -> Data? {
        guard file.isFileURL else { throw PromptLibraryError.invalidDestination }
        do { return try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private func decode(_ data: Data) throws -> PromptLibrary {
        let library = try JSONDecoder().decode(PromptLibrary.self, from: data)
        try library.validate()
        return library
    }

    private func remember(_ data: Data) {
        validated.withLock { $0 = data.count <= 8 * 1024 * 1024 ? data : nil }
    }

    public func load() throws -> PromptLibrary {
        guard let data = try read() else { return PromptLibrary() }
        let library = try decode(data)
        remember(data)
        return library
    }

    public func save(_ library: PromptLibrary) throws {
        // A broken or newer on-disk library must never be replaced by a fresh empty model.
        if let current = try read(), validated.withLock({ $0 }) != current {
            _ = try decode(current)
        }
        try library.validate()
        let data = try JSONEncoder().encode(library)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
        remember(data)
    }

    public func export(to url: URL) throws {
        guard url.isFileURL else { throw PromptLibraryError.invalidDestination }
        let root = file.deletingLastPathComponent().resolvingSymlinksInPath().path.lowercased()
        let destination = url.resolvingSymlinksInPath()
        let path = destination.path.lowercased()
        if path.hasPrefix(root + "/") {
            guard !["library.json", "settings.json"].contains(destination.lastPathComponent.lowercased()),
                  !FileManager.default.fileExists(atPath: destination.path) else {
                throw PromptLibraryError.invalidDestination
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(load()).write(to: url, options: .atomic)
    }
}
