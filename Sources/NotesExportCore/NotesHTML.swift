import Foundation
import libxml2

public struct HTMLResult { public let html: String; public let issues: [String] }
public enum NotesHTMLError: Error { case malformed }

public enum NotesHTML {
    // HTML5 accepts a fixed set of legacy named references without a semicolon.
    // Notes uses these in its AppleScript HTML; libxml's HTML4 parser does not.
    private static let legacyEntities: [String: Int] = {
        let entries = """
        AElig=198 AMP=38 Aacute=193 Acirc=194 Agrave=192 Aring=197 Atilde=195 Auml=196 COPY=169 Ccedil=199 ETH=208 Eacute=201 Ecirc=202 Egrave=200 Euml=203 GT=62 Iacute=205 Icirc=206 Igrave=204 Iuml=207 LT=60 Ntilde=209 Oacute=211 Ocirc=212 Ograve=210 Oslash=216 Otilde=213 Ouml=214 QUOT=34 REG=174 THORN=222 Uacute=218 Ucirc=219 Ugrave=217 Uuml=220 Yacute=221 aacute=225 acirc=226 acute=180 aelig=230 agrave=224 amp=38 aring=229 atilde=227 auml=228 brvbar=166 ccedil=231 cedil=184 cent=162 copy=169 curren=164 deg=176 divide=247 eacute=233 ecirc=234 egrave=232 eth=240 euml=235 frac12=189 frac14=188 frac34=190 gt=62 iacute=237 icirc=238 iexcl=161 igrave=236 iquest=191 iuml=239 laquo=171 lt=60 macr=175 micro=181 middot=183 nbsp=160 not=172 ntilde=241 oacute=243 ocirc=244 ograve=242 ordf=170 ordm=186 oslash=248 otilde=245 ouml=246 para=182 plusmn=177 pound=163 quot=34 raquo=187 reg=174 sect=167 shy=173 sup1=185 sup2=178 sup3=179 szlig=223 thorn=254 times=215 uacute=250 ucirc=251 ugrave=249 uml=168 uuml=252 yacute=253 yen=165 yuml=255
        """.split(separator: " ")
        return Dictionary(uniqueKeysWithValues: entries.map { entry in
            let parts = entry.split(separator: "=")
            return (String(parts[0]), Int(parts[1])!)
        })
    }()
    private static func normalizeEntities(_ input: Data) -> Data {
        let bytes = [UInt8](input)
        var output = Data(); output.reserveCapacity(bytes.count)
        var i = 0, inTag = false, quote: UInt8? = nil
        func alphaNumeric(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) }
        while i < bytes.count {
            let byte = bytes[i]
            if byte == 38 {
                var end = i + 1
                if end < bytes.count, bytes[end] == 35 {
                    end += 1
                    let hex = end < bytes.count && (bytes[end] == 120 || bytes[end] == 88)
                    if hex { end += 1 }
                    let digits = end
                    while end < bytes.count && ((48...57).contains(bytes[end]) || (hex && ((65...70).contains(bytes[end]) || (97...102).contains(bytes[end])))) { end += 1 }
                    if end > digits && (end == bytes.count || bytes[end] != 59) {
                        output.append(contentsOf: bytes[i..<end]); output.append(59); i = end; continue
                    }
                } else {
                    while end < bytes.count && alphaNumeric(bytes[end]) { end += 1 }
                    if end > i + 1 {
                        let fullName = String(decoding: bytes[(i + 1)..<end], as: UTF8.self)
                        if end < bytes.count, bytes[end] == 59,
                           fullName.withCString({ htmlEntityLookup(UnsafeRawPointer($0).assumingMemoryBound(to: xmlChar.self)) != nil }) {
                            output.append(contentsOf: bytes[i...end]); i = end + 1; continue
                        }
                        var length = min(end - i - 1, 6)
                        while length > 0 {
                            let after = i + 1 + length
                            let name = String(decoding: bytes[(i + 1)..<after], as: UTF8.self)
                            if let scalar = legacyEntities[name] {
                                let hasSemicolon = after < bytes.count && bytes[after] == 59
                                if !hasSemicolon && inTag && after < bytes.count && (alphaNumeric(bytes[after]) || bytes[after] == 61) { length = 0; break }
                                output.append(contentsOf: "&#\(scalar);".utf8)
                                i = after + (hasSemicolon ? 1 : 0); break
                            }
                            length -= 1
                        }
                        if length > 0 { continue }
                    }
                }
            }
            if inTag {
                if let current = quote { if byte == current { quote = nil } }
                else if byte == 34 || byte == 39 { quote = byte }
                else if byte == 62 { inTag = false }
            } else if byte == 60 { inTag = true }
            output.append(byte); i += 1
        }
        return output
    }
    private static func parse(_ html: String) throws -> XMLDocument {
        guard let input = html.data(using: .utf8), !input.isEmpty, input.count <= 64 * 1024 * 1024 else { throw NotesHTMLError.malformed }
        let options = Int32(HTML_PARSE_RECOVER.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_NONET.rawValue)
        let normalized = normalizeEntities(input)
        guard let document = normalized.withUnsafeBytes({ bytes in
            htmlReadMemory(bytes.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(normalized.count), nil, "UTF-8", options)
        }) else { throw NotesHTMLError.malformed }
        defer { xmlFreeDoc(document) }
        guard let root = xmlDocGetRootElement(document), let buffer = xmlBufferCreate() else { throw NotesHTMLError.malformed }
        defer { xmlBufferFree(buffer) }
        guard xmlNodeDump(buffer, document, root, 0, 0) >= 0, let bytes = xmlBufferContent(buffer) else { throw NotesHTMLError.malformed }
        let data = Data(bytes: bytes, count: Int(xmlBufferLength(buffer)))
        do { return try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]) }
        catch { throw NotesHTMLError.malformed }
    }
    /// Produce readable plain text from already-sanitized HTML for an explicitly partial fallback.
    public static func plainText(_ sanitizedHTML: String) throws -> String {
        let document = try parse(sanitizedHTML)
        let blocks: Set<String> = ["div", "p", "h1", "h2", "h3", "h4", "h5", "h6", "li", "tr", "blockquote", "pre"]
        func text(_ node: XMLNode, _ depth: Int) -> String {
            guard depth < 128 else { return "" }
            if node.kind == .text { return node.stringValue ?? "" }
            guard let element = node as? XMLElement, let name = element.name?.lowercased() else { return (node.children ?? []).map { text($0, depth + 1) }.joined() }
            if name == "head" || name == "style" || name == "script" { return "" }
            if name == "input", element.attribute(forName: "type")?.stringValue?.lowercased() == "checkbox" { return element.attribute(forName: "checked") == nil ? "☐ " : "☑ " }
            if name == "br" || name == "hr" { return "\n" }
            let value = (node.children ?? []).map { text($0, depth + 1) }.joined()
            return value + (blocks.contains(name) && !value.hasSuffix("\n") ? "\n" : "")
        }
        return (document.rootElement()?.children ?? []).map { text($0, 0) }.joined()
    }
    /// Keep a conservative HTML subset; never retain scripts, embedded resources or event handlers.
    public static func sanitize(_ body: String, localAttachments: [String: [String]] = [:], renderEmbeddedMarkdown: Bool = false) throws -> HTMLResult {
        let document = try parse(body)
        var issues = Set<String>()
        let allowed: Set<String> = ["html", "head", "body", "div", "span", "font", "p", "br", "hr", "h1", "h2", "h3", "h4", "h5", "h6", "b", "strong", "i", "em", "u", "s", "strike", "del", "blockquote", "pre", "code", "ul", "ol", "li", "table", "thead", "tbody", "tfoot", "tr", "th", "td", "a"]
        let discard: Set<String> = ["script", "style", "iframe", "object", "embed", "svg", "math", "link", "meta", "base", "form", "input", "button", "video", "audio", "source"]
        func escapeText(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        func escape(_ text: String) -> String { escapeText(text).replacingOccurrences(of: "\"", with: "&quot;") }
        func matches(_ value: String, _ pattern: String) -> Bool {
            value.range(of: "^(?:" + pattern + ")$", options: [.regularExpression, .caseInsensitive]) != nil
        }
        func safeStyle(_ raw: String) -> String {
            var declarations: [String] = []
            for item in raw.split(separator: ";", omittingEmptySubsequences: true) {
                let parts = item.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2 else { issues.insert("Some HTML formatting omitted"); continue }
                let name = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                let length = #"(?:0|(?:\d{1,3}(?:\.\d{1,2})?|\.\d{1,2})(?:px|pt|em|rem|%))"#
                let color = #"(?:#[0-9a-f]{3,4}|#[0-9a-f]{6}|#[0-9a-f]{8}|[a-z]{1,24}|rgba?\(\s*\d{1,3}%?\s*,\s*\d{1,3}%?\s*,\s*\d{1,3}%?(?:\s*,\s*(?:0|1|0?\.\d{1,3}))?\s*\))"#
                let valid: Bool
                switch name {
                case "color", "background-color": valid = matches(value, color)
                case "font-family": valid = value.utf8.count <= 200 && matches(value, #"[\p{L}\p{N} .,\-'\"]+"#)
                case "font-size", "letter-spacing", "text-indent": valid = matches(value, length)
                case "font-weight": valid = matches(value, #"normal|bold|bolder|lighter|[1-9]00"#)
                case "font-style": valid = matches(value, #"normal|italic|oblique"#)
                case "text-decoration", "text-decoration-line": valid = matches(value, #"none|underline|line-through|underline\s+line-through|line-through\s+underline"#)
                case "text-align": valid = matches(value, #"left|right|center|justify|start|end"#)
                case "vertical-align": valid = matches(value, #"baseline|sub|super|top|middle|bottom|text-top|text-bottom"#)
                case "white-space": valid = matches(value, #"normal|pre|pre-wrap|pre-line|break-spaces"#)
                case "line-height": valid = matches(value, #"normal|(?:\d{1,2}(?:\.\d{1,2})?|\.\d{1,2})(?:px|pt|em|rem|%)?"#)
                case "margin", "padding": valid = matches(value, length + #"(?:\s+"# + length + #"){0,3}"#)
                case "margin-left", "margin-right", "margin-top", "margin-bottom", "padding-left", "padding-right", "padding-top", "padding-bottom": valid = matches(value, length)
                case "list-style-type": valid = matches(value, #"none|disc|circle|square|decimal|lower-alpha|upper-alpha|lower-roman|upper-roman"#)
                default: valid = false
                }
                if valid { declarations.append("\(name): \(value)") } else { issues.insert("Some HTML formatting omitted") }
            }
            return declarations.joined(separator: "; ")
        }
        func localPath(_ identifier: String) -> String? {
            guard let parts = localAttachments[identifier], !parts.isEmpty else { return nil }
            let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/%#?"))
            var result: [String] = []
            for part in parts {
                guard !part.isEmpty, part != ".", part != "..", !part.contains("/"), !part.contains(":"), !part.contains("\\"), !part.contains("\0"), let encoded = part.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
                result.append(encoded)
            }
            return result.joined(separator: "/")
        }
        let headingLevels = ["h1": "1.5em", "h2": "1.25em", "h3": "1.1em", "h4": "1em", "h5": "0.83em", "h6": "0.67em"]
        let inlineElements: Set<String> = ["span", "font", "b", "strong", "i", "em", "u", "s", "strike", "del", "a", "br", "img"]
        func headingInLine(_ node: XMLElement, depth: Int) -> (valid: Bool, heading: String?) {
            guard depth < 128 else { return (false, nil) }
            var heading: String?
            for child in (node.children ?? []).compactMap({ $0 as? XMLElement }) {
                let name = child.name?.lowercased() ?? ""
                guard inlineElements.contains(name) || headingLevels[name] != nil else { return (false, nil) }
                if heading == nil, headingLevels[name] != nil { heading = name }
                let nested = headingInLine(child, depth: depth + 1)
                guard nested.valid else { return (false, nil) }
                if heading == nil { heading = nested.heading }
            }
            return (true, heading)
        }
        func isLineHeading(_ node: XMLElement) -> Bool {
            var parent = node.parent
            while let element = parent as? XMLElement, let name = element.name?.lowercased() {
                if name == "div" { return true }
                guard inlineElements.contains(name) else { return false }
                parent = element.parent
            }
            return false
        }
        func render(_ node: XMLNode, depth: Int) -> String {
            guard depth < 128 else { issues.insert("HTML nesting too deep"); return "" }
            if node.kind == .text { return escapeText(node.stringValue ?? "") }
            guard let element = node as? XMLElement, let name = element.name?.lowercased() else { return (node.children ?? []).map { render($0, depth: depth + 1) }.joined() }
            if name == "head" {
                if (element.children ?? []).contains(where: { ["style", "link"].contains($0.name?.lowercased() ?? "") }) { issues.insert("Some HTML formatting omitted") }
                return ""
            }
            if name == "input", element.attribute(forName: "type")?.stringValue?.lowercased() == "checkbox" {
                if let attributes = element.attributes, attributes.contains(where: { !["type", "checked", "disabled"].contains(($0.name ?? "").lowercased()) }) { issues.insert("Some HTML formatting omitted") }
                let checked = element.attribute(forName: "checked") == nil ? "" : " checked"
                return "<input type=\"checkbox\" disabled\(checked)>"
            }
            if discard.contains(name) { issues.insert("Unsupported embedded content or styling"); return "" }
            if name == "img" {
                if let source = element.attribute(forName: "src")?.stringValue, let path = localPath(source) {
                    var attrs = " src=\"\(escape(path))\" alt=\"\(escape(element.attribute(forName: "alt")?.stringValue ?? ""))\""
                    for key in ["width", "height"] {
                        if let raw = element.attribute(forName: key)?.stringValue, let value = Int(raw), (1...10_000).contains(value) { attrs += " \(key)=\"\(value)\"" }
                    }
                    if let raw = element.attribute(forName: "style")?.stringValue { let style = safeStyle(raw); if !style.isEmpty { attrs += " style=\"\(escape(style))\"" } }
                    return "<img\(attrs)>"
                }
                issues.insert("Image requires resolution"); return "[图片未解析]"
            }
            let children = (element.children ?? []).map { render($0, depth: depth + 1) }.joined()
            guard allowed.contains(name) else { issues.insert("Unsupported HTML element"); return children }
            if name == "html" { return children }
            var attrs = ""
            if name == "div" {
                let line = headingInLine(element, depth: 0)
                if line.valid, let heading = line.heading {
                    attrs += " role=\"heading\" aria-level=\"\(heading.dropFirst())\""
                } else if element.attribute(forName: "role")?.stringValue == "heading", let level = element.attribute(forName: "aria-level")?.stringValue, ["1", "2", "3", "4", "5", "6"].contains(level) {
                    attrs += " role=\"heading\" aria-level=\"\(level)\""
                }
            }
            let recognized = Set(["href", "colspan", "rowspan", "style", "align", "dir"])
                .union(name == "div" ? ["role", "aria-level"] : [])
                .union(name == "code" ? ["class"] : [])
                .union(name == "font" ? ["face", "color", "size"] : [])
                .union(name == "ol" ? ["start", "type", "reversed"] : [])
                .union(name == "li" ? ["value"] : [])
            if let attributes = element.attributes, attributes.contains(where: { !recognized.contains(($0.name ?? "").lowercased()) }) { issues.insert("Some HTML formatting omitted") }
            var styles = element.attribute(forName: "style")?.stringValue.map(safeStyle) ?? ""
            if let align = element.attribute(forName: "align")?.stringValue, matches(align, #"left|right|center|justify"#) { styles += (styles.isEmpty ? "" : "; ") + "text-align: " + align }
            if name == "font" {
                for (attribute, property) in [("face", "font-family"), ("color", "color")] {
                    if let value = element.attribute(forName: attribute)?.stringValue {
                        let style = safeStyle("\(property): \(value)")
                        if !style.isEmpty { styles += (styles.isEmpty ? "" : "; ") + style }
                    }
                }
                if let raw = element.attribute(forName: "size")?.stringValue, let size = Int(raw), (1...7).contains(size) {
                    styles += (styles.isEmpty ? "" : "; ") + "font-size: " + ["x-small", "small", "medium", "large", "x-large", "xx-large", "xxx-large"][size - 1]
                }
            }
            let inlineHeading = headingLevels[name] != nil && isLineHeading(element)
            if inlineHeading, let size = headingLevels[name] {
                styles = "font-size: \(size)" + (styles.isEmpty ? "" : "; " + styles)
            }
            if !styles.isEmpty { attrs += " style=\"\(escape(styles))\"" }
            if name == "code", let value = element.attribute(forName: "class")?.stringValue, matches(value, #"language-[a-z0-9_+.#-]{1,32}"#) { attrs += " class=\"\(escape(value))\"" }
            if let dir = element.attribute(forName: "dir")?.stringValue, matches(dir, #"ltr|rtl|auto"#) { attrs += " dir=\"\(escape(dir))\"" }
            if name == "a", let href = element.attribute(forName: "href")?.stringValue {
                if let path = localPath(href) { attrs += " href=\"\(escape(path))\"" }
                else if let url = URL(string: href), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? ""), !href.contains("\n"), !href.contains("\r") { attrs += " href=\"\(escape(href))\"" }
                else { issues.insert("Link requires resolution") }
            }
            if ["td", "th"].contains(name) {
                for key in ["colspan", "rowspan"] {
                    if let raw = element.attribute(forName: key)?.stringValue, let value = Int(raw), (1...100).contains(value) { attrs += " \(key)=\"\(value)\"" }
                }
            }
            if name == "ol" || name == "li" {
                let key = name == "ol" ? "start" : "value"
                if let raw = element.attribute(forName: key)?.stringValue, let value = Int(raw), (-10_000...10_000).contains(value) { attrs += " \(key)=\"\(value)\"" }
                if name == "ol", let type = element.attribute(forName: "type")?.stringValue, ["1", "a", "A", "i", "I"].contains(type) { attrs += " type=\"\(type)\"" }
                if name == "ol", element.attribute(forName: "reversed") != nil { attrs += " reversed" }
            }
            if name == "br" || name == "hr" { return "<\(name)>" }
            if name == "body", attrs.isEmpty { return children }
            let tag = inlineHeading ? "strong" : name == "font" ? "span" : name == "body" ? "div" : name
            return "<\(tag)\(attrs)>\(children)</\(tag)>"
        }
        let content = (document.rootElement()?.children ?? []).map { render($0, depth: 0) }.joined()
        let stylesheet = """
        body { margin: 32px; font: 15px/1.45 -apple-system, BlinkMacSystemFont, sans-serif; color: #202124; overflow-wrap: anywhere; }
        h1, h2, h3, h4, h5, h6, p, div { margin: 0; }
        h1 { font-size: 1.5em; line-height: 1.25; } h2 { font-size: 1.25em; line-height: 1.3; } h3 { font-size: 1.1em; }
        ul, ol { margin: 0; padding-left: 2em; } li { margin: 0; }
        blockquote { margin: 0 0 0 1em; padding-left: 1em; border-left: 3px solid #ccc; }
        pre { white-space: pre-wrap; } img { max-width: 100%; height: auto; }
        table { border-collapse: collapse; } td, th { border: 1px solid #ccc; padding: 4px 8px; vertical-align: top; }
        """
        let html = "<!doctype html><html><head><meta charset=\"utf-8\"><style>\(stylesheet)</style></head><body>\(content)</body></html>"
        guard renderEmbeddedMarkdown, let text = try? plainText(html), NotesEmbeddedMarkdown.looksLikeDocument(text) else { return HTMLResult(html: html, issues: issues.sorted()) }
        func preserveMarkdownSource() -> HTMLResult {
            issues.insert("Embedded Markdown kept as text to preserve content")
            return HTMLResult(html: html, issues: issues.sorted())
        }
        guard !text.contains("!["), let bodyNode = (try? document.nodes(forXPath: "//body"))?.first as? XMLElement else { return preserveMarkdownSource() }
        let blocks = bodyNode.children ?? []
        let elements = blocks.compactMap { $0 as? XMLElement }
        guard blocks.allSatisfy({ $0 is XMLElement || ($0.kind == .text && ($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }),
              elements.allSatisfy({ $0.name?.lowercased() == "div" }) else { return preserveMarkdownSource() }
        let title = elements.first(where: { !($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        let titleIsHeading = title.map { element in
            let line = headingInLine(element, depth: 0)
            return line.valid && (line.heading != nil || element.attribute(forName: "role")?.stringValue == "heading")
        } ?? false
        var inFence = false
        func safeInline(_ node: XMLNode, inTitle: Bool, inCode: Bool) -> Bool {
            guard let element = node as? XMLElement, let name = element.name?.lowercased() else { return node.kind == .text || node.kind == .comment }
            let empty = (element.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !["div", "br", "b", "strong", "i", "em"].contains(name) && !(headingLevels[name] != nil && (inTitle || empty)) { return false }
            if !inTitle && !(element.attributes ?? []).isEmpty && !(element.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
            if !inTitle && !inCode && ["b", "strong", "i", "em"].contains(name) {
                let value = (element.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    let bold = (value.hasPrefix("**") && value.hasSuffix("**")) || (value.hasPrefix("__") && value.hasSuffix("__"))
                    let italic = (value.hasPrefix("*") && value.hasSuffix("*")) || (value.hasPrefix("_") && value.hasSuffix("_"))
                    if ["b", "strong"].contains(name) ? !bold : !italic { return false }
                }
            }
            return (element.children ?? []).allSatisfy { safeInline($0, inTitle: inTitle, inCode: inCode) }
        }
        for element in elements {
            let value = (element.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let delimiter = value.hasPrefix("```") || value.hasPrefix("~~~")
            guard safeInline(element, inTitle: titleIsHeading && element === title, inCode: inFence || delimiter) else { return preserveMarkdownSource() }
            if delimiter { inFence.toggle() }
        }
        let markdown: String
        let titleHTML: String
        if titleIsHeading, let title, let newline = text.firstIndex(of: "\n") {
            titleHTML = render(title, depth: 0)
            markdown = String(text[text.index(after: newline)...])
        } else { titleHTML = ""; markdown = text }
        guard let formatted = NotesEmbeddedMarkdown.render(markdown), let result = try? sanitize(titleHTML + formatted, localAttachments: localAttachments) else {
            issues.insert("Embedded Markdown could not be rendered")
            return HTMLResult(html: html, issues: issues.sorted())
        }
        if result.issues.contains("Link requires resolution") || result.issues.contains("Image requires resolution") { return preserveMarkdownSource() }
        return HTMLResult(html: result.html, issues: Array(issues.union(result.issues)).sorted())
    }
}
