import Foundation

/// Internal application data. User-selected export locations are independent of this root.
public enum ApplicationData {
    public static func root(in support: URL) -> URL {
        support.appendingPathComponent("ZBox", isDirectory: true)
    }

    public static func businessDirectory(for id: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let path = environment["TOOLBOX_WINDOW_STATE_DIRECTORY"] {
            return URL(fileURLWithPath: path, isDirectory: true).deletingLastPathComponent()
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root(in: support).appendingPathComponent("business/\(id)", isDirectory: true)
    }
}
