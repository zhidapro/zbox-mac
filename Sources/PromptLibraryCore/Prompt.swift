import Foundation

public struct Prompt: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var text: String
    public var groupID: UUID?
    public var tags: [String]
    public var source: String
    public var starred: Bool
    public var edited: Date
    public var copyCount: Int
    public var lastCopied: Date?

    public init(id: UUID = UUID(), title: String = "", text: String = "", groupID: UUID? = nil,
                tags: [String] = [], source: String = "", starred: Bool = false, edited: Date = Date(),
                copyCount: Int = 0, lastCopied: Date? = nil) {
        self.id = id
        self.title = title
        self.text = text
        self.groupID = groupID
        self.tags = tags
        self.source = source
        self.starred = starred
        self.edited = edited
        self.copyCount = copyCount
        self.lastCopied = lastCopied
    }

    public static func parseTags(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw.components(separatedBy: .newlines.union(CharacterSet(charactersIn: ",，、"))).compactMap { part in
            let tag = part.drop(while: { $0 == "#" || $0.isWhitespace }).trimmingCharacters(in: .whitespaces)
            return !tag.isEmpty && seen.insert(tag).inserted ? tag : nil
        }
    }

    public static func isValidSource(_ raw: String) -> Bool {
        if raw.isEmpty { return true }
        guard !raw.contains("\\"), raw.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let parts = URLComponents(string: raw), let url = parts.url, let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.user == nil, url.password == nil,
              let host = url.host, !host.isEmpty, !host.hasPrefix("."), !host.contains(".."),
              host.allSatisfy({ $0.isLetter || $0.isNumber || ".-_:".contains($0) }) else { return false }
        return parts.rangeOfPort == nil || (1...65535).contains(parts.port ?? 0)
    }

    private static let variablePattern = try! NSRegularExpression(pattern: #"\{\{([^{}\r\n]+)\}\}"#)

    public var placeholders: [(name: String, range: Range<String.Index>)] {
        let matches = Self.variablePattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.compactMap { match in
            guard let range = Range(match.range, in: text), let inner = Range(match.range(at: 1), in: text) else { return nil }
            let name = text[inner].trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...40).contains(name.utf16.count), name.rangeOfCharacter(from: .newlines) == nil else { return nil }
            return (name, range)
        }
    }

    public var variables: [String] {
        var seen = Set<String>()
        return placeholders.compactMap { seen.insert($0.name).inserted ? $0.name : nil }
    }

    // Walk the original ranges just once. A value may itself contain another placeholder or "$1".
    public func rendered(_ values: [String: String]) -> String {
        var output = "", start = text.startIndex
        for (name, range) in placeholders {
            guard let value = values[name], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            output += text[start..<range.lowerBound]
            output += value
            start = range.upperBound
        }
        output += text[start...]
        return output
    }
}
