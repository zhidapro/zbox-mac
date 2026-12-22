import Foundation
import PluginPackages
import ToolboxCore

/// An explicit migration in the common installer, never a claim supplied by an imported package.
enum BundledRuntimeMigration {
    static func isDeclared(_ old: Manifest, _ next: Manifest) -> Bool {
        guard old.id == "official.calendar", next.id == old.id,
              old.runtime == "native", old.entry == "CalendarPlugin.app/Contents/MacOS/CalendarPlugin",
              next.runtime == "web", next.entry == "index.html",
              let previous = old.version.flatMap(PluginCompatibility.version),
              let target = next.version.flatMap(PluginCompatibility.version) else { return false }
        return !previous.lexicographicallyPrecedes([1, 0, 0]) && ![1, 1, 2].lexicographicallyPrecedes(previous)
            && !target.lexicographicallyPrecedes([1, 2, 0]) && target.lexicographicallyPrecedes([2, 0, 0])
    }
    // A signed catalog entry and verified package replace the old host resource seal.
    static func validate(old: Manifest, next: Manifest, current: URL, release: OfficialRelease, container: URL) throws {
        guard isDeclared(old, next), release.id == next.id, release.version == next.version,
              release.manifest.runtime == next.runtime, release.manifest.entry == next.entry else { throw CodeIdentity.Mismatch() }
        try release.validateWebMigration(current: current, container: container)
    }
}
