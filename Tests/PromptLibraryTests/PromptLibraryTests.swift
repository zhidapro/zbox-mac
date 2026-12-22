import XCTest
import PromptLibraryCore

final class PromptLibraryTests: XCTestCase {
    func testVariablesPreserveOrderAndInsertLiteralValuesOnce() {
        let prompt = Prompt(text: "🌱{{ 主题 }} → {{读者}}\n{{主题}} - {{未填}}")
        XCTAssertEqual(prompt.variables, ["主题", "读者", "未填"])
        XCTAssertEqual(prompt.placeholders.map { String(prompt.text[$0.range]) },
                       ["{{ 主题 }}", "{{读者}}", "{{主题}}", "{{未填}}"])
        let values = ["主题": "$1 {{读者}}", "读者": "同学\n家长", "未填": " "]
        XCTAssertEqual(prompt.rendered(values), "🌱$1 {{读者}} → 同学\n家长\n$1 {{读者}} - {{未填}}")
        XCTAssertEqual(prompt.rendered([:]), prompt.text)
    }

    func testUnrecognizedPlaceholdersRemainText() {
        let long = String(repeating: "名", count: 41)
        let prompt = Prompt(text: "{{}} {{ }} {{跨\n行}} {{\(long)}} {x} {{x}}{{x}}")
        XCTAssertEqual(prompt.variables, ["x"])
        XCTAssertEqual(prompt.rendered(["x": "A"]), "{{}} {{ }} {{跨\n行}} {{\(long)}} {x} AA")
    }

    func testValidationLeavesPreviousPromptIntact() throws {
        var library = PromptLibrary()
        var prompt = Prompt(title: " 英文邮件 ", text: " 改写\n正文 ", tags: ["#写作", " 工作，写作、英文\n英文", " C# "])
        try library.upsert(prompt)
        let saved = try XCTUnwrap(library.prompts.first)
        XCTAssertEqual(saved.title, "英文邮件")
        XCTAssertEqual(saved.text, "改写\n正文")
        XCTAssertEqual(saved.tags, ["写作", "工作", "英文", "C#"])
        prompt.title = "\n "
        XCTAssertThrowsError(try library.upsert(prompt))
        prompt.title = "新标题"
        prompt.text = " "
        XCTAssertThrowsError(try library.upsert(prompt))
        prompt.text = "新正文"
        prompt.groupID = UUID()
        XCTAssertThrowsError(try library.upsert(prompt))
        prompt.groupID = nil
        prompt.source = "file:///example"
        XCTAssertThrowsError(try library.upsert(prompt))
        XCTAssertEqual(library.prompts, [saved])
        prompt.source = " https://www.aishort.top/ "
        try library.upsert(prompt)
        XCTAssertEqual(library.prompts.map(\.title), ["新标题"])
        XCTAssertEqual(library.prompts.first?.source, "https://www.aishort.top/")
    }

    func testSourcesOnlyAllowOptionalWebLinks() {
        for source in ["", "http://example.org/q?q=A%20B", "HTTPS://例子.测试/写作", "https://example.org:8443/item"] {
            XCTAssertTrue(Prompt.isValidSource(source), source)
        }
        for source in ["file:///tmp/example", "javascript:alert(1)", "/local", "example.org", "http://",
                       "https://u:p@example.org", "https://example.org\\@host", "https://host:65536",
                       "https://host:999999999999999999999", "https://example%2fother.org", "https://host/\ntext"] {
            XCTAssertFalse(Prompt.isValidSource(source), source)
        }
    }

    func testGroupsAreUniqueAcrossLanguagesAndRemovalKeepsPrompts() throws {
        var library = PromptLibrary()
        let group = PromptGroup(name: " Editing ")
        try library.saveGroup(group)
        for name in ["", "\n ", "editing", "未分组", " Ungrouped "] {
            XCTAssertThrowsError(try library.saveGroup(PromptGroup(name: name)))
        }
        var prompt = Prompt(title: "标题", text: "正文", groupID: group.id, starred: true)
        try library.upsert(prompt)
        try library.saveGroup(PromptGroup(id: group.id, name: "写作"))
        XCTAssertEqual(library.groups.map(\.name), ["写作"])
        XCTAssertEqual(library.prompts.first?.groupID, group.id)
        library.removeGroup(group.id)
        prompt.groupID = nil
        XCTAssertEqual(library.prompts, [prompt])
        library.delete(prompt.id)
        XCTAssertEqual(library, PromptLibrary())
    }

    func testLargeLibrarySearchPreservesTiedOrderAndCombinedFilters() {
        var library = PromptLibrary()
        let edited = Date(timeIntervalSince1970: 100)
        library.prompts = (0..<503).map { index in
            Prompt(title: "Work \(index)", text: index.isMultiple(of: 3) ? "周报" : "月报",
                   tags: index.isMultiple(of: 5) ? ["文案", "AI"] : ["AI"],
                   starred: index.isMultiple(of: 2), edited: edited)
        }
        let matches = library.filtered(view: .starred, tags: ["文案"], query: "work 周报 ai", sort: .edited)
        XCTAssertEqual(matches, stride(from: 0, to: 503, by: 30).map { library.prompts[$0] })
        let byTag = library.filtered(view: .all, tags: [], query: "文案", sort: .edited)
        XCTAssertEqual(byTag, stride(from: 0, to: 503, by: 5).map { library.prompts[$0] })
        XCTAssertEqual(library.filtered(view: .all, tags: [], query: "work", sort: .edited), library.prompts)
        XCTAssertTrue(library.filtered(view: .all, tags: [], query: "无结果", sort: .edited).isEmpty)
    }

    func testSearchCombinesViewTagsAndTermsAcrossFields() throws {
        var library = PromptLibrary()
        let group = PromptGroup(name: "工作")
        try library.saveGroup(group)
        let early = Date(timeIntervalSince1970: 100), late = Date(timeIntervalSince1970: 200)
        let a = Prompt(title: "AI 2", text: "周报", groupID: group.id, tags: ["工作", "总结"], starred: true,
                       edited: early, copyCount: 2, lastCopied: late)
        let b = Prompt(title: "AI 10", text: "周报", tags: ["工作"], edited: late, copyCount: 3, lastCopied: early)
        let c = Prompt(title: "Review", text: "周末", tags: ["工作", "总结"], edited: late)
        for p in [c, b, a] { try library.upsert(p) }
        func matches(_ view: LibraryScope = .all, _ tags: Set<String> = [], _ query: String = "",
                     sort: PromptSort = .edited) -> [Prompt] {
            library.filtered(view: view, tags: tags, query: query, sort: sort)
        }
        XCTAssertEqual(matches(.all, ["工作", "总结"], " ai \n周报 "), [a])
        XCTAssertEqual(matches(.all, [], "周 总结"), [c, a])
        XCTAssertEqual(matches(.group(nil), ["总结"]), [c])
        XCTAssertEqual(matches(.group(group.id)), [a])
        XCTAssertEqual(matches(.starred), [a])
        XCTAssertEqual(matches(.recent, sort: .recent), [a, b])
        XCTAssertEqual(matches(sort: .uses), [b, a, c])
        XCTAssertEqual(matches(sort: .title), [a, b, c])
        library.recordCopy(c.id)
        let copied = try XCTUnwrap(matches(.recent, sort: .recent).first)
        XCTAssertEqual(copied.id, c.id)
        XCTAssertEqual(copied.edited, c.edited)
        XCTAssertEqual(copied.copyCount, 1)
    }
}
