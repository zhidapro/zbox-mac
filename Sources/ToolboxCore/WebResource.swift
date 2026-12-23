import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Shared by offline package validation and the local WebKit scheme handler.
/// Static checks give author feedback. Enforcement of origins and requests lives in the container.
public enum WebResource {
    public static let capabilities: Set<String> = [
        "settings.read", "settings.open", "storage.readText", "storage.writeText", "clipboard.writeText", "file.export"
    ]

    private static let contentTypes = [
        "html": "text/html", "htm": "text/html", "css": "text/css",
        "js": "text/javascript", "mjs": "text/javascript", "json": "application/json", "txt": "text/plain",
        "png": "image/png", "jpeg": "image/jpeg", "jpg": "image/jpeg", "gif": "image/gif", "webp": "image/webp",
        "woff": "font/woff", "woff2": "font/woff2"
    ]
    public static func mimeType(for path: String) -> String? {
        contentTypes[(path as NSString).pathExtension.lowercased()]
    }

    /// Mirror the path restrictions of the Windows archive reader at authoring time.
    public static func windowsPath(_ path: String) -> Bool {
        guard WebConfiguration.safeKey(path), !path.contains(where: { "<>\"|?*".contains($0) }) else { return false }
        return path.split(separator: "/").allSatisfy { part in
            guard part.last != ".", part.last != " ", part.utf16.count <= 255 else { return false }
            let name = part.prefix { $0 != "." }.reversed().drop { $0 == " " }.reversed()
            let device = String(name).uppercased()
            if ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$", "CLOCK$"].contains(device) { return false }
            return !(device.count == 4 && (device.hasPrefix("COM") || device.hasPrefix("LPT")) &&
                     "123456789¹²³".contains(device.last!))
        }
    }

    public static func validate(path: String, data: Data, icon: Bool = false) throws {
        func invalid(_ reason: String) -> WebValidationError { WebValidationError("invalid_resource", path, reason) }
        let parts = path.lowercased().split(separator: "/")
        let bundles = ["app", "bundle", "framework", "plugin", "xpc", "appex"]
        guard WebConfiguration.safeKey(path), !path.contains("?"), !path.contains("#"),
              !parts.contains(where: { bundles.contains((String($0) as NSString).pathExtension) }),
              let mime = mimeType(for: path) else {
            throw invalid("请使用允许的静态资源类型和相对路径。")
        }
        if icon && (mime != "image/png" || data.count > 1024 * 1024) {
            throw invalid("图标必须是不超过 1 MiB 的 PNG 文件。")
        }
        if mime.hasPrefix("image/") {
            let limit = icon ? 1024 : 8192
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let type = CGImageSourceGetType(source), UTType(type as String)?.preferredMIMEType == mime,
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  (1...limit).contains(width), (1...limit).contains(height), width * height <= 16_777_216,
                  CGImageSourceGetStatus(source) == .statusComplete else {
                throw invalid("图片格式、内容或尺寸不符合要求。")
            }
            if icon {
                let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                guard CGImageSourceGetCount(source) == 1, CGImageSourceCreateImageAtIndex(source, 0, options) != nil,
                      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
                    throw invalid("请使用完整的静态 PNG 图标。")
                }
            }
            return
        }
        if mime.hasPrefix("font/") {
            guard data.count >= (mime == "font/woff" ? 44 : 48),
                  data.starts(with: (mime == "font/woff" ? "wOFF" : "wOF2").utf8),
                  data[8..<12].reduce(0, { $0 << 8 | Int($1) }) == data.count else {
                throw invalid("字体文件与扩展名不匹配。")
            }
            return
        }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8), !text.hasPrefix("#!") else {
            throw invalid("网页、脚本和数据文件必须使用 UTF-8 纯文本。")
        }
        if mime == "application/json" {
            guard (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil else {
                throw invalid("无效的 JSON 文件。")
            }
        }
        // Reject common deployment mistakes here. A static linter cannot predict dynamic requests.
        if mime == "text/html" {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.range(of: #"(?i)\b(?:src|href|action|poster|srcset)\s*=\s*["']?\s*(?:/|[a-z][a-z0-9+.\-]*:)"#, options: .regularExpression) == nil,
                  text.range(of: #"(?i)<script\b(?![^>]*\ssrc\s*=)[^>]*>\s*[^<\s]"#, options: .regularExpression) == nil else {
                throw invalid("使用相对路径加载包内资源，并将脚本放到独立的 JS 文件。")
            }
        }
        if mime == "text/css" || mime == "text/html" {
            guard text.range(of: #"(?i)(?:url\(\s*|@import\s+)["']?\s*(?:/|(?:https?|file):)"#, options: .regularExpression) == nil else {
                throw invalid("样式中的外部资源请改为包内相对路径。")
            }
        }
    }
}
