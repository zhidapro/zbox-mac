import AppKit
import PromptLibraryCore
@testable import PromptLibraryPlugin
import XCTest

@MainActor
final class PromptPerformanceTests: XCTestCase {
    func testLoadSearchAndStar() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ZBOX_NATIVE_PERF"] == "1")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(root: root)
        let store = try XCTUnwrap(model.store)
        for count in [500, 3000] {
            var library = PromptLibrary()
            let body = String(repeating: "请整理所提供的工作笔记，区分关键信息与后续计划。", count: 20)
            library.prompts = (1...count).map {
                Prompt(title: "工作 \($0)", text: body + "条目\($0)", tags: ["汇总", "办公"])
            }
            try store.save(library)
            var load = [Double](), search = [Double](), star = [Double]()
            for index in 1...7 {
                var start = ProcessInfo.processInfo.systemUptime
                model.load()
                load.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                XCTAssertEqual(model.visible.count, count)
                start = ProcessInfo.processInfo.systemUptime
                model.query = "条目\(count - index)"
                search.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                XCTAssertEqual(model.visible.count, 1)
                model.query = ""
                let entry = try XCTUnwrap(model.current)
                start = ProcessInfo.processInfo.systemUptime
                model.star(entry)
                star.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                XCTAssertNotEqual(entry.starred, model.current?.starred)
            }
            print("NATIVE_PERF prompts \(count) entries median ms n=7 load=\(load.sorted()[3]) search=\(search.sorted()[3]) star=\(star.sorted()[3])")
        }
    }
}
