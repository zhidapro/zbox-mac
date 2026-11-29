import AppKit
import XCTest
import ToolboxCore
@testable import WebContainer

final class ApplicationIconTests: XCTestCase {
    @MainActor func testRunningDockIconFollowsSkinAndDarkFallback() throws {
        _ = NSApplication.shared
        let previousIcon = NSApp.applicationIconImage, previousAppearance = NSApp.appearance
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let app = WebApp()
        defer {
            app.destroy()
            app.receive(Message("context", ["theme": "system", "skin": "classic"]))
            NSApp.appearance = previousAppearance; NSApp.applicationIconImage = previousIcon
            try? FileManager.default.removeItem(at: root)
        }
        for (name, color) in [("original.png", NSColor.blue), ("sky.png", NSColor.green), ("rose.png", NSColor.red), ("lavender.png", NSColor.purple)] {
            let image = NSImage(size: NSSize(width: 120, height: 120))
            image.lockFocus(); color.setFill(); NSRect(x: 0, y: 0, width: 120, height: 120).fill(); image.unlockFocus()
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: image.tiffRepresentation!))
            try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(name))
        }
        var manifest = Manifest(id: "example.skin", name: "Skin test", runtime: "web", entry: "index.html", capabilities: [])
        manifest.icon = "original.png"
        manifest.appearanceIcons = ["clear-sky": AppearanceIcons(icon: "sky.png", hoverIcon: "sky.png"), "rose-white": AppearanceIcons(icon: "rose.png", hoverIcon: "rose.png"), "lavender": AppearanceIcons(icon: "lavender.png", hoverIcon: "lavender.png")]
        try JSONEncoder().encode(manifest).write(to: root.appendingPathComponent("manifest.json"))
        try Data("<html>Skin test</html>".utf8).write(to: root.appendingPathComponent("index.html"))
        try app.open(Message("open", ["root": root.path]))
        for (skin, theme, file) in [("lavender", "light", "lavender.png"), ("lavender", "dark", "original.png"), ("rose-white", "light", "rose.png"), ("rose-white", "dark", "original.png"), ("clear-sky", "light", "sky.png"), ("clear-sky", "dark", "original.png"), ("classic", "light", "original.png"), ("clear-sky", "light", "sky.png")] {
            NSApp.applicationIconImage = NSImage(contentsOf: root.appendingPathComponent(file))
            let expected = try pixels(NSApp.applicationIconImage)
            app.receive(Message("context", ["skin": skin, "theme": theme]))
            XCTAssertEqual(try pixels(NSApp.applicationIconImage), expected, "\(skin) / \(theme)")
            XCTAssertEqual(app.effectiveContext()["icon"], file)
        }
    }
    func pixels(_ image: NSImage?) throws -> Data {
        let cg = try XCTUnwrap(image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let context = try XCTUnwrap(CGContext(data: nil, width: 120, height: 120, bitsPerComponent: 8,
            bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 120, height: 120))
        return Data(bytes: try XCTUnwrap(context.data), count: 480 * 120)
    }
    @MainActor func testWebAppsUseTheirOwnManifestIconAndRejectEscapingPaths() throws {
        _ = NSApplication.shared
        let previousIcon = NSApp.applicationIconImage
        defer { NSApp.applicationIconImage = previousIcon }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("assets/visual-identity/tools/png")
        for name in ["json", "diff", "translator"] {
            let folder = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("<html><body>Icon test</body></html>".utf8).write(to: folder.appendingPathComponent("index.html"))
            let icon = folder.appendingPathComponent("icon.png")
            try FileManager.default.copyItem(at: assets.appendingPathComponent(name + "-120.png"), to: icon)
            var manifest = Manifest(id: "official." + name, name: name, runtime: "web", entry: "index.html", capabilities: [])
            manifest.icon = "icon.png"
            for escaped in [false, true] {
                manifest.icon = escaped ? "../outside.png" : "icon.png"
                if escaped { try? FileManager.default.copyItem(at: icon, to: root.appendingPathComponent("outside.png")) }
                try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent("manifest.json"))
                let expected = escaped ? previousIcon : try XCTUnwrap(NSImage(contentsOf: icon))
                // AppKit rasterizes application icons for the current display profile and scale.
                NSApp.applicationIconImage = expected
                let expectedPixels = try pixels(NSApp.applicationIconImage)
                NSApp.applicationIconImage = previousIcon
                let app = WebApp()
                defer { app.destroy() }
                try app.open(Message("open", ["root": folder.path]))
                XCTAssertEqual(try pixels(NSApp.applicationIconImage), expectedPixels, "\(name), escaping path: \(escaped)")
            }
        }
    }
}
