import AppKit
import ToolboxCore

/// A panel can choose a layout or a previously configured app, never an AX element, PID or file path.
/// The target application is captured by the host before opening the panel.
struct DesktopPanel {
    let token = UUID().uuidString
    let target: NSRunningApplication?

    private static let english = [
        "left": "Left", "right": "Right", "top": "Top", "bottom": "Bottom",
        "topLeft": "Top left", "topRight": "Top right", "bottomLeft": "Bottom left", "bottomRight": "Bottom right",
        "maximize": "Maximize", "center": "Center", "restore": "Restore", "previous": "Previous display", "next": "Next display"
    ]

    static func title(_ action: String, translate: (String, String) -> String) -> String {
        guard let index = OfficialTools.layouts.firstIndex(of: action) else { return action }
        return translate(OfficialTools.layoutNames[index], english[action] ?? action)
    }

    func selection(_ message: Message, id: String, appPaths: [String: String]) -> String? {
        guard message.action == "desktop.request", message.values.count == 2,
              message.values["panel"] == token, let key = message.values["action"] else { return nil }
        switch id {
        case "official.layout": return OfficialTools.layouts.contains(key) ? key : nil
        case "official.switch" where key.hasPrefix("official.switch:"): return appPaths[key]
        default: return nil
        }
    }
}

/// Legacy panels perform AX operations in their own process. Offer the same choices
/// here while those releases remain installed, without replacing any app or settings.
final class LegacyDesktopMenu: NSObject {
    private var selection: String?

    func select(_ id: String, paths: [String: String], translate: (String, String) -> String) -> String? {
        selection = nil
        let menu = NSMenu()
        func append(_ value: String, _ title: String) {
            let item = menu.addItem(withTitle: title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
        }
        if id == "official.layout" {
            for action in OfficialTools.layouts {
                append(action, DesktopPanel.title(action, translate: translate))
            }
        } else if id == "official.switch" {
            for (key, path) in paths.sorted(by: { $0.value < $1.value }) where key.hasPrefix("official.switch:") {
                append(path, URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
            }
        }
        guard !menu.items.isEmpty else { return nil }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        return selection
    }

    @objc private func choose(_ item: NSMenuItem) { selection = item.representedObject as? String }
}
