import Foundation
import Carbon

public struct InputSourceRule: Codable, Equatable {
    public var bundleID: String
    public var appName: String
    public var appPath: String
    public var inputSourceID: String
    public var inputSourceName: String
    public init(bundleID: String, appName: String, appPath: String, inputSourceID: String, inputSourceName: String) {
        self.bundleID = bundleID; self.appName = appName; self.appPath = appPath
        self.inputSourceID = inputSourceID; self.inputSourceName = inputSourceName
    }
}

public enum InputSourceStoreError: Error { case invalidRules, unsupportedVersion }
public struct InputSourceStore {
    public let root: URL
    public init(root: URL) { self.root = root }
    private struct Document: Codable { var schemaVersion: Int; var rules: [InputSourceRule] }
    public func load() throws -> [InputSourceRule] {
        let url = root.appendingPathComponent("rules.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: url))
        guard document.schemaVersion == 1 else { throw InputSourceStoreError.unsupportedVersion }
        try validate(document.rules)
        return document.rules
    }
    public func save(_ rules: [InputSourceRule]) throws {
        try validate(rules)
        let data = try JSONEncoder().encode(Document(schemaVersion: 1, rules: rules))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: root.appendingPathComponent("rules.json"), options: .atomic)
    }
    private func validate(_ rules: [InputSourceRule]) throws {
        guard rules.allSatisfy({ !$0.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.inputSourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              Set(rules.map(\.bundleID)).count == rules.count else { throw InputSourceStoreError.invalidRules }
    }
}

public struct InputSourceInfo: Equatable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// Call TIS on the main thread. Catalog queries do not select or enable a source.
public enum InputSourceCatalog {
    private static func property(_ source: TISInputSource, _ key: CFString) -> UnsafeMutableRawPointer? { TISGetInputSourceProperty(source, key) }
    private static func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = property(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
    private static func flag(_ source: TISInputSource, _ key: CFString) -> Bool {
        guard let pointer = property(source, key) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(pointer).takeUnretainedValue())
    }
    private static func sources() -> [TISInputSource] {
        guard let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() else { return [] }
        return (list as NSArray).compactMap { $0 as! TISInputSource? }.filter {
            string($0, kTISPropertyInputSourceCategory) == (kTISCategoryKeyboardInputSource as String)
                && flag($0, kTISPropertyInputSourceIsEnabled) && flag($0, kTISPropertyInputSourceIsSelectCapable)
        }
    }
    public static func available() -> [InputSourceInfo] {
        sources().compactMap { source in
            guard let id = string(source, kTISPropertyInputSourceID), let name = string(source, kTISPropertyLocalizedName) else { return nil }
            return InputSourceInfo(id: id, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    public static func currentID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return string(source, kTISPropertyInputSourceID)
    }
    public static func select(id: String) -> Bool {
        guard let source = sources().first(where: { string($0, kTISPropertyInputSourceID) == id }) else { return false }
        return TISSelectInputSource(source) == noErr && currentID() == id
    }
}

public enum InputSourceDecision: Equatable {
    case keep, select(String), unavailable(String)
    public static func resolve(bundleID: String, rules: [InputSourceRule], defaultID: String, availableIDs: Set<String>) -> Self {
        let target = rules.first(where: { $0.bundleID == bundleID })?.inputSourceID ?? defaultID
        guard !target.isEmpty else { return .keep }
        return availableIDs.contains(target) ? .select(target) : .unavailable(target)
    }
}

/// Invalidates queued work on every activation, suspend, stop or configuration change.
public struct InputSourceActivation {
    private var generation: UInt64 = 0
    public init() {}
    public mutating func invalidate() { generation &+= 1 }
    public mutating func begin() -> UInt64 { invalidate(); return generation }
    public func accepts(_ token: UInt64) -> Bool { token == generation }
}
