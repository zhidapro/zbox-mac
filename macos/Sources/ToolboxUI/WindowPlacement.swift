import AppKit
import ObjectiveC
import ToolboxCore

/// Shared by native plugins and the Web container. The host supplies a directory per plugin ID.
public final class WindowPlacement: NSObject {
    private struct Frame: Codable {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var sizePreference: String?
        var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
        init(_ rect: CGRect, sizePreference: String?) {
            self.sizePreference = sizePreference
            x = rect.minX; y = rect.minY; width = rect.width; height = rect.height
        }
    }
    private static var association: UInt8 = 0
    private weak var window: NSWindow?
    private let url: URL
    private var observers: [NSObjectProtocol] = []
    private var fullScreen = false
    private var lastFrame: CGRect?
    private var sizePreference: String?

    /// Call after default positioning and layout, before showing. Repeated calls leave a live window alone.
    @discardableResult
    public static func remember(_ window: NSWindow, key: String = "main", directory: URL? = nil, centerOnFirstUse: Bool = true, sizePreference: String? = nil) -> Bool {
        if let existing = objc_getAssociatedObject(window, &association) as? WindowPlacement {
            if existing.sizePreference != sizePreference {
                existing.sizePreference = sizePreference; existing.lastFrame = nil; existing.save()
            }
            return true
        }
        // The first presentation uses the geometric center of the usable display.
        if centerOnFirstUse, let screen = window.screen ?? NSScreen.main {
            let work = screen.visibleFrame
            let frame = window.frame
            let centered = CGRect(x: work.midX - frame.width / 2, y: work.midY - frame.height / 2,
                                  width: frame.width, height: frame.height)
            if let fitted = visibleFrame(centered, minimum: window.minSize, screens: [work]) {
                window.setFrame(fitted, display: false)
            }
        }
        guard let directory = directory ?? ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"].map({ URL(fileURLWithPath: $0, isDirectory: true) }),
              !key.isEmpty, key.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }) else { return false }
        let placement = WindowPlacement(window: window, url: directory.appendingPathComponent(key + ".json"))
        placement.sizePreference = sizePreference
        let restored = placement.restore()
        objc_setAssociatedObject(window, &association, placement, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        placement.observe(); placement.save()
        return restored
    }

    private init(window: NSWindow, url: URL) { self.window = window; self.url = url }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private func restore() -> Bool {
        guard let window, let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Frame.self, from: data),
              saved.width > 0, saved.height > 0 else { return false }
        var desired = saved.rect
        if let previous = saved.sizePreference, previous != sizePreference {
            let size = window.frame.size
            desired = CGRect(x: desired.midX - size.width / 2, y: desired.midY - size.height / 2, width: size.width, height: size.height)
        }
        guard let rect = Self.visibleFrame(desired, minimum: window.minSize, screens: NSScreen.screens.map(\.visibleFrame)) else { return false }
        window.setFrame(rect, display: false)
        return true
    }

    // Preserve an unchanged display layout exactly; fit disconnected/off-screen windows onto the nearest display.
    static func visibleFrame(_ frame: CGRect, minimum: CGSize, screens: [CGRect]) -> CGRect? {
        guard [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite),
              frame.width > 0, frame.height > 0, !screens.isEmpty else { return nil }
        let screen = screens.max { a, b in
            func area(_ screen: CGRect) -> CGFloat {
                let intersection = frame.intersection(screen)
                return intersection.isNull ? 0 : intersection.width * intersection.height
            }
            let aa = area(a), bb = area(b)
            if aa != bb { return aa < bb }
            func distance(_ screen: CGRect) -> CGFloat {
                pow(frame.midX - screen.midX, 2) + pow(frame.midY - screen.midY, 2)
            }
            return distance(a) > distance(b)
        }!
        let size = CGSize(width: min(screen.width, max(minimum.width, frame.width)),
                          height: min(screen.height, max(minimum.height, frame.height)))
        return CGRect(x: min(max(frame.minX, screen.minX), screen.maxX - size.width),
                      y: min(max(frame.minY, screen.minY), screen.maxY - size.height), width: size.width, height: size.height)
    }

    private func observe() {
        guard let window else { return }
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in self?.save() })
        }
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.save() })
        observers.append(center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            self?.save(); self?.fullScreen = true
        })
        observers.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            self?.fullScreen = false; self?.save()
        })
    }

    private func save() {
        guard let window, !fullScreen, !window.styleMask.contains(.fullScreen), !window.isMiniaturized,
              window.frame != lastFrame else { return }
        do {
            let data = try JSONEncoder().encode(Frame(window.frame, sizePreference: sizePreference))
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            lastFrame = window.frame
        } catch { NSLog("Could not save plugin window placement: %@", error.localizedDescription) }
    }

    // Available only through the inherited development test channel.
    static func test(_ request: Message, connection: PluginConnection) {
        let key = request.values["key"] ?? "main"
        guard let window = NSApp.windows.first(where: {
            (objc_getAssociatedObject($0, &association) as? WindowPlacement)?.url.deletingPathExtension().lastPathComponent == key
        }) else { connection.reply(request, "error", ["code": "window_not_found"]); return }
        if request.values["operation"] == "set" {
            let values = ["x", "y", "width", "height"].compactMap { request.values[$0].flatMap(Double.init) }
            guard values.count == 4, values.allSatisfy(\.isFinite), values[2] > 0, values[3] > 0 else {
                connection.reply(request, "error", ["code": "invalid_frame"]); return
            }
            window.setFrame(CGRect(x: values[0], y: values[1], width: values[2], height: values[3]), display: true)
        }
        let frame = window.frame
        connection.reply(request, "window.frame", ["x": String(Double(frame.minX)), "y": String(Double(frame.minY)),
            "width": String(Double(frame.width)), "height": String(Double(frame.height))])
    }
}
