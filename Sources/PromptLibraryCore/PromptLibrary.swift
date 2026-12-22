import Foundation
import os

public enum PromptLibraryError: Error {
    case invalidTitle, invalidText, invalidSource, invalidGroup, duplicateGroup, invalidLibrary, invalidDestination
}

public struct PromptGroup: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

public enum LibraryScope: Hashable, Sendable {
    case all, starred, recent, group(UUID?)
}

public enum PromptSort: Hashable, CaseIterable, Sendable {
    case edited, uses, title, recent
}

public struct PromptLibrary: Codable, Equatable, Sendable {
    private var version = 1
    public var prompts: [Prompt] = []
    public var groups: [PromptGroup] = []

    public init() {}

    public mutating func upsert(_ prompt: Prompt) throws {
        var value = prompt
        value.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.text = value.text.trimmingCharacters(in: .whitespacesAndNewlines)
        value.source = value.source.trimmingCharacters(in: .whitespacesAndNewlines)
        value.tags = Prompt.parseTags(value.tags.joined(separator: ","))
        try validate(value, groupIDs: Set(groups.map(\.id)))
        if let index = prompts.firstIndex(where: { $0.id == value.id }) {
            prompts[index] = value
        } else {
            prompts.append(value)
        }
    }

    public mutating func delete(_ id: UUID) {
        prompts.removeAll { $0.id == id }
    }

    public mutating func recordCopy(_ id: UUID) {
        guard let index = prompts.firstIndex(where: { $0.id == id }) else { return }
        if prompts[index].copyCount < Int.max { prompts[index].copyCount += 1 }
        prompts[index].lastCopied = Date()
    }

    public mutating func saveGroup(_ group: PromptGroup) throws {
        let value = PromptGroup(id: group.id, name: group.name.trimmingCharacters(in: .whitespacesAndNewlines))
        var names = Set(groups.filter { $0.id != group.id }.map { $0.name.lowercased() })
        try validate(value, names: &names)
        if let index = groups.firstIndex(where: { $0.id == value.id }) {
            groups[index] = value
        } else {
            groups.append(value)
        }
    }

    public mutating func removeGroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
        for index in prompts.indices where prompts[index].groupID == id {
            prompts[index].groupID = nil
        }
    }

    public func filtered(view: LibraryScope, tags: Set<String>, query: String, sort: PromptSort) -> [Prompt] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let matches: @Sendable (Prompt, inout [String: Bool]) -> Bool = { prompt, tagMatches in
            switch view {
            case .all: break
            case .starred: guard prompt.starred else { return false }
            case .recent: guard prompt.lastCopied != nil else { return false }
            case .group(let id): guard id == prompt.groupID else { return false }
            }
            return tags.isSubset(of: prompt.tags) && terms.allSatisfy { term in
                prompt.title.localizedCaseInsensitiveContains(term) ||
                    prompt.text.localizedCaseInsensitiveContains(term) ||
                    prompt.tags.contains { tag in
                        // Only reuse a tag match when every prompt is testing the same single term.
                        guard terms.count == 1 else { return tag.localizedCaseInsensitiveContains(term) }
                        if let hit = tagMatches[tag] { return hit }
                        let hit = tag.localizedCaseInsensitiveContains(term)
                        if tagMatches.count < 128 { tagMatches[tag] = hit }
                        return hit
                    }
            }
        }
        var results: [Prompt]
        let batches = min(8, prompts.count / 100)
        if !terms.isEmpty, batches > 1 {
            // Search immutable slices. Ascending indices preserve stable sort ties.
            let hits = OSAllocatedUnfairLock(initialState: IndexSet())
            DispatchQueue.concurrentPerform(iterations: batches) { batch in
                let first = batch * prompts.count / batches, end = (batch + 1) * prompts.count / batches
                var tagMatches = [String: Bool]()
                let indices = IndexSet((first..<end).filter { matches(prompts[$0], &tagMatches) })
                hits.withLock { $0.formUnion(indices) }
            }
            results = hits.withLock { $0 }.map { prompts[$0] }
        } else {
            var tagMatches = [String: Bool]()
            results = prompts.filter { matches($0, &tagMatches) }
        }
        results.sort { a, b in
            switch sort {
            case .title:
                let order = a.title.localizedStandardCompare(b.title)
                if order != .orderedSame { return order == .orderedAscending }
            case .uses where a.copyCount != b.copyCount: return a.copyCount > b.copyCount
            case .recent where a.lastCopied != b.lastCopied:
                return (a.lastCopied ?? .distantPast) > (b.lastCopied ?? .distantPast)
            default: break
            }
            return a.edited > b.edited
        }
        return results
    }

    private func validate(_ group: PromptGroup, names: inout Set<String>) throws {
        let name = group.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty else { throw PromptLibraryError.invalidGroup }
        guard name != "未分组", name != "ungrouped", names.insert(name).inserted else {
            throw PromptLibraryError.duplicateGroup
        }
    }

    private func validate(_ prompt: Prompt, groupIDs: Set<UUID>) throws {
        guard !prompt.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PromptLibraryError.invalidTitle }
        guard !prompt.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PromptLibraryError.invalidText }
        guard Prompt.isValidSource(prompt.source) else { throw PromptLibraryError.invalidSource }
        if let id = prompt.groupID, !groupIDs.contains(id) { throw PromptLibraryError.invalidGroup }
        guard prompt.copyCount >= 0, Set(prompt.tags).count == prompt.tags.count,
              !prompt.tags.contains("") else { throw PromptLibraryError.invalidLibrary }
    }

    func validate() throws {
        let groupIDs = Set(groups.map(\.id))
        guard version == 1, groupIDs.count == groups.count, Set(prompts.map(\.id)).count == prompts.count else {
            throw PromptLibraryError.invalidLibrary
        }
        var names = Set<String>()
        for group in groups { try validate(group, names: &names) }
        for prompt in prompts { try validate(prompt, groupIDs: groupIDs) }
    }
}
