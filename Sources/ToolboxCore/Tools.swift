import Foundation
import CoreGraphics

public enum OfficialTools {
    public static let preinstalled = ["screenshot", "pin", "recording", "switch", "layout", "clipboard", "colorpicker"].map { "official." + $0 }
    public static let ids = ["screenshot", "pin", "switch", "layout", "clipboard", "reply", "diff", "json", "recording", "colorpicker", "capture-pin"].map { "official." + $0 }
    public static let names = Dictionary(uniqueKeysWithValues: zip(ids, ["屏幕截图", "贴图展示", "应用快切", "桌面排列", "多剪切板", "快捷回复", "文本比对", "JSON助手", "任意录屏", "屏幕取色", "截屏贴图"]))
    public static let web = Set(["official.diff", "official.json", "official.calendar", "official.wechat-editor", "official.image-workbench"])
    public static let utilities = Set(["official.switch", "official.layout", "official.clipboard", "official.reply"])
    public static let layouts = ["center", "maximize", "top", "bottom", "left", "right", "topLeft", "topRight", "bottomLeft", "bottomRight", "restore", "previous", "next"]
    public static let layoutNames = ["居中", "最大化", "上半屏", "下半屏", "左半屏", "右半屏", "左上四分屏", "右上四分屏", "左下四分屏", "右下四分屏", "恢复", "上一显示器", "下一显示器"]
}

public enum WindowLayout {
    // All rectangles use Quartz global points (top-left origin), never backing pixels.
    public static func frame(_ action: String, current: CGRect, work: CGRect) -> CGRect {
        switch action {
        case "center": return CGRect(x: work.midX - current.width / 2, y: work.midY - current.height / 2, width: current.width, height: current.height)
        case "maximize": return work
        case "top": return CGRect(x: work.minX, y: work.minY, width: work.width, height: work.height / 2)
        case "bottom": return CGRect(x: work.minX, y: work.midY, width: work.width, height: work.height / 2)
        case "left": return CGRect(x: work.minX, y: work.minY, width: work.width / 2, height: work.height)
        case "right": return CGRect(x: work.midX, y: work.minY, width: work.width / 2, height: work.height)
        case "topLeft", "topRight", "bottomLeft", "bottomRight":
            return CGRect(x: action.hasSuffix("Right") ? work.midX : work.minX, y: action.hasPrefix("bottom") ? work.midY : work.minY, width: work.width / 2, height: work.height / 2)
        default: return current
        }
    }
    public static func move(_ rect: CGRect, from: CGRect, to: CGRect) -> CGRect {
        let rect = CGRect(origin: rect.origin, size: CGSize(width: min(rect.width, to.width), height: min(rect.height, to.height)))
        let x = from.width > rect.width ? (rect.minX - from.minX) / (from.width - rect.width) : 0
        let y = from.height > rect.height ? (rect.minY - from.minY) / (from.height - rect.height) : 0
        return CGRect(x: to.minX + max(0, min(1, x)) * max(0, to.width - rect.width), y: to.minY + max(0, min(1, y)) * max(0, to.height - rect.height), width: rect.width, height: rect.height)
    }
    public static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }
}

public struct PhraseGroup: Codable, Equatable, Identifiable {
    public var id = UUID().uuidString
    public var name: String
    public init(name: String) { self.name = name }
}
public struct Phrase: Codable, Equatable, Identifiable {
    public var id = UUID().uuidString
    public var group: String
    public var title: String
    public var text: String
    public init(group: String, title: String, text: String) { self.group = group; self.title = title; self.text = text }
}
public struct ClipboardRecord: Codable, Equatable, Identifiable {
    public var id = UUID().uuidString
    public var date = Date()
    public var kind: String
    public var text: String
    public var files: [String]
    public var image: String?
    public var digest: String
    public var source: String
    public init(kind: String, text: String = "", files: [String] = [], image: String? = nil, digest: String, source: String) {
        self.kind = kind; self.text = text; self.files = files; self.image = image; self.digest = digest; self.source = source
    }
}
