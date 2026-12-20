import Foundation

enum XPosts {
    typealias Get = @Sendable (String) async throws -> Data
    private typealias Object = [String: Any]

    static func load(now: Date = Date(), get: Get) async throws -> NewsFeed {
        try Task.checkCancellation()
        async let general = page("https://sopilot.net/zh/rank/tweets?range=24h", now: now, get: get)
        async let english = page("https://sopilot.net/rank/tweets?range=24h&category=English", now: now, get: get)
        let posts = try await general + english
        try Task.checkCancellation()

        // The two public lists overlap. Rank the combined sample by replies, then recency.
        let ranked = posts.sorted {
            if $0.post.replyCount != $1.post.replyCount { return $0.post.replyCount > $1.post.replyCount }
            if $0.post.createdAt != $1.post.createdAt { return $0.post.createdAt > $1.post.createdAt }
            return $0.id > $1.id
        }
        var seen = Set<String>()
        let items = ranked.compactMap { row -> NewsItem? in
            guard seen.insert(row.id).inserted else { return nil }
            return NewsItem(title: row.text, url: row.url, kind: .post, post: row.post)
        }
        guard !items.isEmpty else { throw NewsError.unavailable }
        return NewsFeed(items: items, source: "SoPilot")
    }

    private struct Entry {
        let id: String
        let text: String
        let url: URL
        let post: XPost
    }

    private static func page(_ address: String, now: Date, get: Get) async throws -> [Entry] {
        do {
            let data = try await get(address)
            try Task.checkCancellation()
            let (rows, references) = try records(data)
            return rows.compactMap { entry($0, references: references, now: now) }
        } catch is CancellationError {
            throw CancellationError()
        } catch URLError.cancelled {
            throw CancellationError()
        } catch {
            // A timeout or an unrecognized page must not hide posts from the other list.
            try Task.checkCancellation()
            return []
        }
    }

    private static func entry(_ row: Object, references: [String: String], now: Date) -> Entry? {
        guard let language = row["lang"] as? String, language == "zh" || language == "en",
              let count = row["repliesCount"] as? Int, count > 0,
              let stamp = row["tweetCreatedAt"] as? String,
              let date = try? Date(stamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: stamp.contains("."))),
              (0..<86400).contains(now.timeIntervalSince(date)),
              let id = row["id"] as? String, id.wholeMatch(of: #/[1-9][0-9]{0,19}/#) != nil,
              let handle = row["screenName"] as? String, handle.wholeMatch(of: #/[A-Za-z0-9_]{1,15}/#) != nil,
              let source = row["sourceUrl"] as? String, source == "https://x.com/\(handle)/status/\(id)",
              let url = NewsLinks.safe(source),
              let author = string(row["authorName"], references: references), !author.isEmpty,
              let body = string(row["text"], references: references) else { return nil }
        let text = body.replacingOccurrences(of: #"(?i)https?://\s*\S+"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard text.contains(where: \.isLetter) else { return nil }
        let post = XPost(author: author, handle: handle, createdAt: date, replyCount: count, language: language)
        return Entry(id: id, text: String(text.prefix(1000)), url: url, post: post)
    }

    private static func string(_ value: Any?, references: [String: String]) -> String? {
        guard var text = value as? String else { return nil }
        if text.hasPrefix("$$") {
            text.removeFirst()
        } else if text.hasPrefix("$") {
            guard let resolved = references[text] else { return nil }
            text = resolved
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Decode only the public page's React Server Components data, never the scripts.
    // Chunks may split a record. T records have a hexadecimal UTF-8 byte length and can
    // contain literal newlines, so splitting the entire stream into lines loses long posts.
    private static func records(_ data: Data) throws -> ([Object], [String: String]) {
        guard let html = String(data: data, encoding: .utf8) else { throw NewsError.invalidData }
        var stream = Data()
        let chunk = #/<script\b[^>]*>\s*self\.__next_f\.push\((\[1,[^<]*\])\);?\s*<\/script>/#
        for match in html.matches(of: chunk) {
            try Task.checkCancellation()
            guard let pair = try JSONSerialization.jsonObject(with: Data(match.1.utf8)) as? [Any],
                  pair.count == 2, let payload = pair[1] as? String else { throw NewsError.invalidData }
            stream.append(contentsOf: payload.utf8)
        }
        var rows: [Object] = [], references: [String: String] = [:]
        var bytes = stream[...]
        while !bytes.isEmpty {
            try Task.checkCancellation()
            guard let colon = bytes.prefix(12).firstIndex(of: UInt8(ascii: ":")) else { throw NewsError.invalidData }
            let key = String(decoding: bytes[..<colon], as: UTF8.self)
            bytes = bytes[(colon + 1)...]
            if bytes.first == UInt8(ascii: "T") {
                guard let comma = bytes.prefix(12).firstIndex(of: UInt8(ascii: ",")),
                      let size = Int(String(decoding: bytes[..<comma].dropFirst(), as: UTF8.self), radix: 16),
                      size >= 0, size <= bytes.endIndex - comma - 1 else { throw NewsError.invalidData }
                let end = comma + 1 + size
                references["$" + key] = String(data: bytes[(comma + 1)..<end], encoding: .utf8)
                bytes = bytes[end...]
                continue
            }
            let end = bytes.firstIndex(of: UInt8(ascii: "\n")) ?? bytes.endIndex
            let record = bytes[..<end]
            bytes = bytes[end...].dropFirst()
            guard record.first == UInt8(ascii: "["),
                  let fields = try? JSONSerialization.jsonObject(with: record) as? [Any],
                  let props = fields.last as? Object, props["range"] as? String == "24h" else { continue }
            for name in ["risingTweets", "hotTweets"] {
                if let entries = props[name] as? [Object] { rows += entries }
            }
        }
        return (rows, references)
    }
}
