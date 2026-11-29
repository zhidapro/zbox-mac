import Foundation
import JavaScriptCore

/// Renders only clearly Markdown-oriented, text-only Notes documents.
enum NotesEmbeddedMarkdown {
    private static let library: String? = {
        guard let url = Bundle.module.url(forResource: "markdown-it.min", withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    static func looksLikeDocument(_ text: String) -> Bool {
        var headings = 0, fences = 0, tables = 0, lists = 0, quotes = 0, emphasis = 0
        var inFence = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { fences += 1; inFence.toggle(); continue }
            if inFence { continue }
            if line.range(of: #"^#{1,6}\s+\S"#, options: .regularExpression) != nil { headings += 1 }
            if line.range(of: #"^\|?\s*:?-{3,}:?\s*\|"#, options: .regularExpression) != nil { tables += 1 }
            if line.range(of: #"^(?:[-+*]\s+|\d+[.)]\s+)\S"#, options: .regularExpression) != nil { lists += 1 }
            if line.hasPrefix("> ") { quotes += 1 }
            emphasis += line.components(separatedBy: "**").count - 1
        }
        guard !inFence else { return false }
        let signals = [fences >= 2, tables > 0, lists >= 3, quotes >= 2, emphasis >= 6].filter { $0 }.count
        return headings >= 2 && signals >= 1
    }

    static func render(_ text: String) -> String? {
        guard text.utf8.count <= 8 * 1024 * 1024, let library, let context = JSContext() else { return nil }
        context.evaluateScript(library)
        guard context.exception == nil, let factory = context.objectForKeyedSubscript("markdownit"), !factory.isUndefined,
              let renderer = factory.call(withArguments: [["html": false, "breaks": true, "linkify": false, "typographer": false]]), context.exception == nil,
              let result = renderer.invokeMethod("render", withArguments: [text]), context.exception == nil, result.isString else { return nil }
        return result.toString()
    }
}
