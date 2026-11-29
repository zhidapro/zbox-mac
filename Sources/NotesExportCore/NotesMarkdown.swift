import Foundation

public struct MarkdownResult {
    public let text: String
    public let issues: [String]
}

public enum NotesMarkdownError: Error { case invalidRange }

public struct MarkdownAttachment {
    public let relativeComponents: [String]
    public let isImage: Bool
    public init(relativeComponents: [String], isImage: Bool) { self.relativeComponents = relativeComponents; self.isImage = isImage }
}

public enum NotesMarkdown {
    /// Converts the supported subset and reports content that requires additional handling.
    public static func render(_ note: NotesContent, inlineText: [String: String] = [:], attachments: [String: MarkdownAttachment] = [:]) throws -> MarkdownResult {
        guard !note.runs.isEmpty else {
            return MarkdownResult(text: escape(note.text), issues: ["Missing formatting information"])
        }
        var output = "", issues = Set<String>(), offset = 0, atLineStart = true
        for run in note.runs {
            if run.hasUnsupportedFormatting { issues.insert("Unsupported formatting") }
            let range = NSRange(location: offset, length: run.length)
            guard let swiftRange = Range(range, in: note.text) else { throw NotesMarkdownError.invalidRange }
            let raw = String(note.text[swiftRange]); offset += run.length
            let lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
            for (index, piece) in lines.enumerated() {
                if index > 0 {
                    if !output.isEmpty && !output.hasSuffix("\n") { output += "  " }
                    output += "\n"; atLineStart = true
                }
                if piece.isEmpty { continue }
                if atLineStart {
                    switch run.paragraphStyle {
                    case nil, 4: break
                    case 0: output += "# "
                    case 1: output += "## "
                    case 2: output += "### "
                    case 100, 101: output += "- "
                    case 102: output += "1. "
                    case 103: output += run.checked == true ? "- [x] " : "- [ ] "
                    default: issues.insert("Unsupported paragraph style")
                    }
                    atLineStart = false
                }
                var part = escape(String(piece))
                if run.attachmentID != nil || part.contains("\u{fffc}") {
                    if let id = run.attachmentID, let replacement = inlineText[id], part.contains("\u{fffc}") {
                        part = part.replacingOccurrences(of: "\u{fffc}", with: escape(replacement))
                    } else if let id = run.attachmentID, let attachment = attachments[id], let path = safePath(attachment.relativeComponents), part.contains("\u{fffc}") {
                        let marker = attachment.isImage ? "![附件](\(path))" : "[附件](\(path))"
                        part = part.replacingOccurrences(of: "\u{fffc}", with: marker)
                    } else {
                        part = part.replacingOccurrences(of: "\u{fffc}", with: "[附件未解析]")
                        issues.insert("Attachment requires resolution")
                    }
                }
                if run.paragraphStyle == 4 { part = "`" + part.replacingOccurrences(of: "`", with: "\\`") + "`" }
                if run.bold { part = wrap(part, marker: "**") }
                if run.italic { part = wrap(part, marker: "*") }
                if run.strikethrough { part = wrap(part, marker: "~~") }
                if run.underlined { issues.insert("Underline is not represented in Markdown") }
                if let link = run.link {
                    if let url = URL(string: link), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? ""),
                       let safe = link.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.subtracting(CharacterSet(charactersIn: "()<> "))),
                       !safe.contains("\n"), !safe.contains("\r") {
                        part = "[\(part)](\(safe))"
                    } else { issues.insert("Link requires resolution") }
                }
                output += part
            }
        }
        return MarkdownResult(text: output, issues: issues.sorted())
    }
    private static func safePath(_ components: [String]) -> String? {
        guard !components.isEmpty else { return nil }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/%#?"))
        var encoded: [String] = []
        for part in components {
            guard !part.isEmpty, part != ".", part != "..", !part.contains("/"), !part.contains(":"), !part.contains("\\"), !part.contains("\0"), let value = part.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            encoded.append(value)
        }
        return encoded.joined(separator: "/")
    }
    public static func plainText(_ value: String) -> String {
        let lines = escape(value).components(separatedBy: "\n")
        return lines.enumerated().map { index, line in index + 1 < lines.count && !line.isEmpty ? line + "  " : line }.joined(separator: "\n")
    }
    private static func wrap(_ value: String, marker: String) -> String {
        guard let start = value.firstIndex(where: { !$0.isWhitespace }), let last = value.lastIndex(where: { !$0.isWhitespace }) else { return value }
        let end = value.index(after: last)
        return String(value[..<start]) + marker + String(value[start..<end]) + marker + String(value[end...])
    }
    private static func escape(_ value: String) -> String {
        var result = ""
        for char in value {
            if "\\`*_{}[]<>#|".contains(char) { result.append("\\") }
            result.append(char)
        }
        return result
    }
}
