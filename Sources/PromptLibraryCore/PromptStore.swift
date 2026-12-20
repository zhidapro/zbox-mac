import Foundation

/// The light app owns writes. The host reads the same snapshot for settings and export.
public struct PromptStore: Sendable {
    private let file: URL

    public init(root: URL) {
        file = root.appendingPathComponent("library.json")
    }

    public func load() throws -> PromptLibrary {
        guard file.isFileURL else { throw PromptLibraryError.invalidDestination }
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return PromptLibrary() }
        let library = try JSONDecoder().decode(PromptLibrary.self, from: data)
        try library.validate()
        return library
    }

    public func save(_ library: PromptLibrary) throws {
        // A broken or newer on-disk library must never be replaced by a fresh empty model.
        _ = try load()
        try library.validate()
        let data = try JSONEncoder().encode(library)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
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
