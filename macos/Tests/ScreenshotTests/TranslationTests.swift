import XCTest
import AppKit
import CommonCrypto
import CryptoKit
@testable import ScreenshotPlugin

private final class TranslationStub: URLProtocol {
    static var response: (URLRequest) throws -> (Int, Data) = { _ in (500, Data()) }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (code, data) = try Self.response(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: ["Content-Type": "text/plain"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class TranslationTests: XCTestCase {
    @MainActor func testTranslationOCRRecognizesEnglishAndChineseLocally() throws {
        _ = NSApplication.shared
        let context = try XCTUnwrap(CGContext(data: nil, width: 800, height: 240, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: 800, height: 240))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (y, text) in [(160, "Hello world 12345"), (70, "屏幕截图 中文识别")] {
            (text as NSString).draw(at: CGPoint(x: 30, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
        }
        NSGraphicsContext.restoreGraphicsState()
        let result = try ScreenshotOCR.recognize(XCTUnwrap(context.makeImage()), forTranslation: true).map(\.text).joined(separator: "\n")
        XCTAssertTrue(result.contains("Hello world 12345"), result); XCTAssertTrue(result.contains("屏幕截图"), result)
    }
    private func client() -> CaptureTranslationClient {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [TranslationStub.self]
        return CaptureTranslationClient(configuration: config)
    }
    private let bingPage = #"IG:"request-ig" data-iid="translator.5023" params_AbusePreventionHelper = [123456,"sample-token",3600000];"#

    func testSmartDirectionAndInputBounds() throws {
        XCTAssertEqual(CaptureTranslationClient.direction("你好", target: "smart").to, "en")
        XCTAssertEqual(CaptureTranslationClient.direction("Hello", target: "smart").to, "zh")
        XCTAssertEqual(CaptureTranslationClient.direction("日本語です", target: "smart").from, "ja")
        XCTAssertEqual(CaptureTranslationClient.direction("한국어", target: "en").from, "ko")
        XCTAssertNoThrow(try CaptureTranslationClient.validate(String(repeating: "a", count: 3000)))
        XCTAssertThrowsError(try CaptureTranslationClient.validate(String(repeating: "a", count: 3001)))
        XCTAssertThrowsError(try CaptureTranslationClient.validate("a" + String(repeating: "\u{301}", count: 7000)))
        XCTAssertThrowsError(try CaptureTranslationClient.validate(" \n"))
        XCTAssertEqual(CaptureTranslationClient.form(["text": "a+b & 中文"]), "text=a%2Bb%20%26%20%E4%B8%AD%E6%96%87")
    }
    func testBingParsesDynamicTokensAndOnlyUsesSelectedService() async throws {
        var requests: [URLRequest] = []
        TranslationStub.response = { [bingPage] request in
            requests.append(request)
            return request.url!.path == "/translator" ? (200, Data(bingPage.utf8)) : (200, Data(#"[{"translations":[{"text":"你好","to":"zh-Hans"}]}]"#.utf8))
        }
        let result = try await client().translate("Hello", provider: "bing")
        XCTAssertEqual(result, "你好"); XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests.allSatisfy { $0.url?.host == "cn.bing.com" })
        XCTAssertEqual(requests.last?.httpMethod, "POST")
        XCTAssertTrue(requests.last?.url?.absoluteString.contains("IG=request-ig") == true)
        let tokens = try CaptureTranslationClient.bingTokens(bingPage)
        XCTAssertEqual(tokens.key, "123456"); XCTAssertEqual(tokens.token, "sample-token")
        XCTAssertThrowsError(try CaptureTranslationClient.bingTokens("unexpected webpage"))
    }
    func testRateLimitMalformedAndOversizedResponsesAreFailures() async throws {
        for (code, data, expected) in [(429, Data(), "rate"), (200, Data("changed page".utf8), "changed"), (200, Data(repeating: 32, count: 1_048_577), "large")] {
            TranslationStub.response = { _ in (code, data) }
            do { _ = try await client().translate("Hello", provider: "bing"); XCTFail("Unexpected success") }
            catch let error as CaptureTranslationError {
                switch (expected, error) {
                case ("rate", .rateLimited), ("changed", .webChanged), ("large", .responseTooLarge): break
                default: XCTFail("Unexpected error \(error)")
                }
            }
        }
    }
    func testYoudaoSessionSignatureAndEncryptedResult() async throws {
        let clear = Data(#"{"code":0,"translateResult":[[{"tgt":"你好"}],[{"tgt":"世界"}]]}"#.utf8)
        let key = Data(Insecure.MD5.hash(data: Data("sample-key".utf8))), iv = Data(Insecure.MD5.hash(data: Data("sample-iv".utf8)))
        let capacity = clear.count + kCCBlockSizeAES128
        var cipher = Data(count: capacity), count = 0
        let status = cipher.withUnsafeMutableBytes { dest in clear.withUnsafeBytes { src in key.withUnsafeBytes { key in iv.withUnsafeBytes { iv in
            CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key.baseAddress, key.count, iv.baseAddress, src.baseAddress, clear.count, dest.baseAddress, capacity, &count)
        } } } }
        XCTAssertEqual(status, Int32(kCCSuccess)); cipher.count = count
        let encoded = cipher.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        var paths: [String] = []
        TranslationStub.response = { request in
            paths.append(request.url!.path)
            switch request.url!.path {
            case "/index.html": return (200, Data("page".utf8))
            case "/webtranslate/key":
                XCTAssertTrue(request.url!.absoluteString.contains("sign=")); XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                return (200, Data(#"{"code":0,"data":{"secretKey":"website-secret","aesKey":"sample-key","aesIv":"sample-iv"}}"#.utf8))
            default: return (200, Data(encoded.utf8))
            }
        }
        let result = try await client().translate("Hello world", provider: "youdao")
        XCTAssertEqual(result, "你好\n世界"); XCTAssertEqual(paths, ["/index.html", "/webtranslate/key", "/webtranslate"])
        XCTAssertThrowsError(try CaptureTranslationClient.decryptYoudao(Data("broken!".utf8), key: "sample-key", iv: "sample-iv"))
    }
    func testRealServicesWithNonSensitiveSampleWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["ZBOX_TRANSLATION_LIVE_TESTS"] == "1" else { throw XCTSkip("Explicit live-service check only") }
        for provider in ["youdao", "bing"] {
            let result = try await CaptureTranslationClient().translate("Hello world", provider: provider, target: "zh")
            XCTAssertFalse(result.isEmpty); XCTAssertNotEqual(result, "Hello world")
            print("LIVE_TRANSLATION \(provider): \(result)")
        }
    }
}

@MainActor
final class CaptureTranslationWindowTests: XCTestCase {
    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }
    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        XCTFail("Timed out waiting for translation state")
    }
    private func controls(_ view: NSView) -> [NSControl] { ((view as? NSControl).map { [$0] } ?? []) + view.subviews.flatMap(controls) }
    private func snapshot(_ view: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["ZBOX_SCREENSHOT_REVIEW_DIR"] else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds)); view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
    }
    func testParagraphsWrapWithoutHorizontalOverflowInRestoredWindow() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(#"{"x":791,"y":468,"width":990,"height":697}"#.utf8).write(to: directory.appendingPathComponent("translation.json"))
        let previous = ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"]
        setenv("TOOLBOX_WINDOW_STATE_DIRECTORY", directory.path, 1)
        defer {
            if let previous { setenv("TOOLBOX_WINDOW_STATE_DIRECTORY", previous, 1) }
            else { unsetenv("TOOLBOX_WINDOW_STATE_DIRECTORY") }
            try? FileManager.default.removeItem(at: directory)
        }
        let source = """
        八、快捷回复
        1. 设置面板中，点击管理分组后，展示的窗口排序需要优化，新增和编辑窗口存在同样问题，需要优化。
        2. 快捷语列表需重新设计，支持 CRUD，保持风格一致，界面逻辑清晰。
        3. 快捷回复窗口也需重新设计，要求精简、美观、逻辑清晰，风格一致。支持快捷语列表和搜索，点击快捷语后将快捷语内容粘贴到当前光标中，其他功能和按钮保持可用。
        """
        let result = """
        VIII. Quick Response

        1. In the Settings panel, after clicking Manage Groups, the displayed window ordering needs improvement. New and edited windows have the same issue and need to be optimized.

        2. The list of shortcuts needs to be redesigned to support CRUD, maintaining a consistent style with clear interface logic.

        3. The quick reply window also needs to be redesigned. It should be concise, clear and consistent in style, with a list of quick phrases and search. After clicking a quick phrase, paste it at the current cursor. All other functions and buttons should remain available.
        """
        let view = CaptureTranslation(image: try image(), provider: "youdao", english: false,
                                      recognize: { _ in source.components(separatedBy: "\n").map { OCRLine(text: $0, rect: .zero) } },
                                      translate: { _, _, _ in
            try await Task.sleep(for: .milliseconds(300)); return result
        })
        view.show(on: try XCTUnwrap(NSScreen.main)); defer { view.close() }
        try await wait { view.translated.string == result }
        for text in [view.original, view.translated] {
            let scroll = try XCTUnwrap(text.enclosingScrollView), container = try XCTUnwrap(text.textContainer)
            let layout = try XCTUnwrap(text.layoutManager)
            XCTAssertEqual(text.frame.width, scroll.contentSize.width, accuracy: 1)
            XCTAssertLessThanOrEqual(container.containerSize.width + 2 * text.textContainerInset.width, scroll.contentSize.width + 1)
            XCTAssertLessThanOrEqual(layout.usedRect(for: container).width + 2 * text.textContainerInset.width, scroll.contentSize.width + 1)
            var bounds = scroll.contentView.bounds; bounds.origin.x = 200
            XCTAssertEqual(scroll.contentView.constrainBoundsRect(bounds).minX, 0, accuracy: 1)
            // Reproduce an oversized document left by a layout pass, as in the reported clipping.
            text.setFrameSize(CGSize(width: scroll.contentSize.width + 350, height: text.frame.height))
            scroll.tile()
            XCTAssertEqual(text.frame.width, scroll.contentSize.width, accuracy: 1)
            XCTAssertLessThanOrEqual(layout.usedRect(for: container).width + 2 * text.textContainerInset.width, scroll.contentSize.width + 1)
            XCTAssertEqual(scroll.contentView.constrainBoundsRect(bounds).minX, 0, accuracy: 1)
        }
        try snapshot(try XCTUnwrap(view.panel?.contentView), name: "translation-paragraphs-restored")
    }
    func testLongInitialResultsWrapWithoutChangingTextLayoutEngine() async throws {
        _ = NSApplication.shared
        let source = String(repeating: "这是需要自动换行的截图原文。", count: 60)
        let result = String(repeating: "LongTranslationWithoutSpaces", count: 60)
        let view = CaptureTranslation(image: try image(), provider: "youdao", english: false,
                                      recognize: { _ in [OCRLine(text: source, rect: .zero)] }, translate: { _, _, _ in result })
        view.show(on: try XCTUnwrap(NSScreen.main)); defer { view.close() }
        for text in [view.original, view.translated] {
            let scroll = try XCTUnwrap(text.enclosingScrollView)
            XCTAssertGreaterThan(scroll.contentSize.width, 0)
            XCTAssertEqual(text.frame.width, scroll.contentSize.width, accuracy: 1)
        }
        try await wait { view.translated.string == result }
        let panel = try XCTUnwrap(view.panel), content = try XCTUnwrap(panel.contentView)
        for width in [0.0, 860.0, 680.0, 1100.0, 700.0] {
            if width > 0 {
                panel.setContentSize(CGSize(width: width, height: 430))
                content.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(30))
            }
            for text in [view.original, view.translated] {
                let scroll = try XCTUnwrap(text.enclosingScrollView), container = try XCTUnwrap(text.textContainer)
                XCTAssertEqual(text.frame.width, scroll.contentSize.width, accuracy: 1)
                XCTAssertLessThanOrEqual(container.containerSize.width + 2 * text.textContainerInset.width, scroll.contentSize.width + 1)
                var lines = 0
                // Reading layoutManager on a TextKit 2 view switches engines and can hide layout bugs.
                if let layout = text.textLayoutManager {
                    layout.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
                        for line in fragment.textLineFragments {
                            lines += 1
                            XCTAssertLessThanOrEqual(line.typographicBounds.width, container.containerSize.width)
                        }
                        return true
                    }
                } else {
                    let layout = try XCTUnwrap(text.layoutManager)
                    layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, used, _, _, _ in
                        lines += 1; XCTAssertLessThanOrEqual(used.width, container.containerSize.width)
                    }
                }
                XCTAssertGreaterThan(lines, 1)
                XCTAssertGreaterThan(text.frame.height, scroll.contentSize.height, "\(width): \(text === view.original ? "original" : "translated")")
            }
            try snapshot(content, name: "translation-initial-wrapped-\(Int(width))")
        }
        XCTAssertEqual(view.original.string, source); XCTAssertEqual(view.translated.string, result)
    }
    func testCommandWClosesFromWindowAndBothTextPanesAndCancelsTranslation() async throws {
        _ = NSApplication.shared
        for focus in 0..<4 {
            let view = CaptureTranslation(image: try image(), provider: "youdao", english: false,
                                          recognize: { _ in [OCRLine(text: "Original", rect: .zero)] }, translate: { _, _, _ in
                try await Task.sleep(for: .milliseconds(60)); return "Translation"
            })
            var closed = 0; view.onClose = { closed += 1 }
            view.show(on: try XCTUnwrap(NSScreen.main)); defer { view.close() }
            try await wait { view.original.isEditable }
            let panel = try XCTUnwrap(view.panel)
            let target = try XCTUnwrap(controls(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSPopUpButton }.first)
            let responder: NSResponder = [panel, view.original, view.translated, target][focus]
            XCTAssertTrue(panel.makeFirstResponder(responder)); panel.makeKey()
            XCTAssertTrue(panel.firstResponder === responder)
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                     timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                     characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
            XCTAssertTrue(panel.performKeyEquivalent(with: event))
            XCTAssertNil(view.panel); XCTAssertFalse(panel.isVisible); XCTAssertEqual(closed, 1)
            try await Task.sleep(for: .milliseconds(90))
            XCTAssertTrue(view.translated.string.isEmpty)
            view.close(); XCTAssertEqual(closed, 1)
        }
    }
    func testWrappingAndScrollersFollowTextHeightAfterResize() async throws {
        _ = NSApplication.shared
        let view = CaptureTranslation(image: try image(), provider: "youdao", english: false,
                                      recognize: { _ in [OCRLine(text: "短原文", rect: .zero)] }, translate: { _, _, _ in "Short translation" })
        view.show(on: try XCTUnwrap(NSScreen.main)); defer { view.close() }
        try await wait { view.translated.string == "Short translation" }
        let panel = try XCTUnwrap(view.panel), content = try XCTUnwrap(panel.contentView)
        for width in [700.0, 860.0] {
            panel.setContentSize(CGSize(width: width, height: 430))
            for long in [false, true, false] {
                for text in [view.original, view.translated] {
                    text.string = long ? String(repeating: text === view.original ? "自动换行 WrapTextWithoutSpaces" : "https://example.com/VeryLongTextWithoutSpaces", count: 60) : "Short 短文"
                }
                content.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(30))
                for text in [view.original, view.translated] {
                    let scroll = try XCTUnwrap(text.enclosingScrollView), container = try XCTUnwrap(text.textContainer), layout = try XCTUnwrap(text.layoutManager)
                    layout.ensureLayout(for: container)
                    XCTAssertEqual(text.frame.width, scroll.contentSize.width, accuracy: 1)
                    XCTAssertLessThanOrEqual(layout.usedRect(for: container).width + text.textContainerInset.width * 2, scroll.contentSize.width + 1)
                    XCTAssertEqual(scroll.verticalScroller?.isHidden, !long)
                    XCTAssertFalse(scroll.hasHorizontalScroller)
                    if long {
                        XCTAssertGreaterThan(text.frame.height, scroll.contentSize.height)
                        let scroller = try XCTUnwrap(scroll.verticalScroller)
                        XCTAssertGreaterThan(scroller.frame.width, 0); XCTAssertLessThan(scroller.knobProportion, 1)
                    }
                }
                if long { try snapshot(content, name: "translation-wrapped-\(Int(width))") }
            }
        }
        view.updateContext(english: true, provider: "youdao"); panel.setContentSize(CGSize(width: 700, height: 430))
        panel.appearance = NSAppearance(named: .darkAqua); content.layoutSubtreeIfNeeded()
        for button in controls(content).compactMap({ $0 as? NSButton }) {
            XCTAssertTrue(content.bounds.contains(button.convert(button.bounds, to: content)), button.title)
        }
        let target = try XCTUnwrap(controls(content).compactMap { $0 as? NSPopUpButton }.first)
        XCTAssertLessThan(target.frame.width, 160)
        try snapshot(content, name: "translation-short-english-dark")
    }
    func testCopyFeedbackResetsIndependentlyAndRepeatedClickRestartsDelay() async throws {
        _ = NSApplication.shared
        let pasteboard = NSPasteboard.general
        let previous = (pasteboard.pasteboardItems ?? []).map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        defer { pasteboard.clearContents(); pasteboard.writeObjects(previous) }
        let view = CaptureTranslation(image: try image(), provider: "youdao", english: false,
                                      recognize: { _ in [OCRLine(text: "Hello world", rect: .zero)] }, translate: { _, _, _ in "你好世界" })
        view.show(on: try XCTUnwrap(NSScreen.main)); defer { view.close() }
        try await wait { view.translated.string == "你好世界" }
        let content = try XCTUnwrap(view.panel?.contentView)
        let buttons = controls(content).compactMap { $0 as? NSButton }
        let original = try XCTUnwrap(buttons.first { $0.title == "复制原文" }), translated = try XCTUnwrap(buttons.first { $0.title == "复制译文" })
        let originalSize = original.frame.size
        view.original.setSelectedRange(NSRange(location: 0, length: 5)); original.performClick(nil)
        XCTAssertEqual(pasteboard.string(forType: .string), "Hello"); XCTAssertEqual(original.title, "已复制")
        translated.performClick(nil); XCTAssertEqual(pasteboard.string(forType: .string), "你好世界")
        XCTAssertEqual(translated.title, "已复制"); content.layoutSubtreeIfNeeded()
        XCTAssertEqual(original.frame.size, originalSize); XCTAssertLessThanOrEqual(original.frame.height, 26)
        try snapshot(content, name: "translation-copied")
        try await Task.sleep(for: .milliseconds(1200)); original.performClick(nil)
        try await Task.sleep(for: .milliseconds(1000))
        XCTAssertEqual(original.title, "已复制"); XCTAssertEqual(translated.title, "复制译文")
        view.updateContext(english: true, provider: "youdao"); XCTAssertEqual(original.title, "Copied")
        try await Task.sleep(for: .milliseconds(1100)); XCTAssertEqual(original.title, "Copy original")
        original.performClick(nil); view.close()
    }
    func testResultEditingCancellationAndSmallEnglishWindow() async throws {
        _ = NSApplication.shared
        let view = CaptureTranslation(image: try image(), provider: "youdao", english: true,
                                      recognize: { _ in [OCRLine(text: "Hello world", rect: .zero)] },
                                      translate: { text, provider, _ in
            try await Task.sleep(for: .milliseconds(40)); return provider + ": " + text
        })
        view.show(on: try XCTUnwrap(NSScreen.main)); defer { view.close() }
        try await wait { view.translated.string == "youdao: Hello world" }
        let panel = try XCTUnwrap(view.panel)
        panel.setContentSize(CGSize(width: 700, height: 480)); panel.contentView?.layoutSubtreeIfNeeded()
        let content = try XCTUnwrap(panel.contentView)
        for button in controls(content).compactMap({ $0 as? NSButton }) {
            XCTAssertTrue(content.bounds.contains(button.convert(button.bounds, to: content)), button.title)
        }
        view.original.string = "edited"; view.textDidChange(Notification(name: NSText.didChangeNotification))
        XCTAssertTrue(view.translated.string.isEmpty)
        view.startTranslation(); view.original.string = "newer"; view.textDidChange(Notification(name: NSText.didChangeNotification))
        try await Task.sleep(for: .milliseconds(90)); XCTAssertTrue(view.translated.string.isEmpty, "Cancelled request must not overwrite newer input")
        view.updateContext(english: false, provider: "bing"); view.startTranslation()
        try await wait { view.translated.string == "bing: newer" }
        if let path = ProcessInfo.processInfo.environment["ZBOX_SCREENSHOT_REVIEW_DIR"] {
            let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds)); content.cacheDisplay(in: content.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent("translation-native.png"))
        }
        view.startTranslation(); view.close(); try await Task.sleep(for: .milliseconds(90)); XCTAssertNil(view.panel)
    }
    func testEmptyRecognitionAndNetworkFailureKeepSession() async throws {
        _ = NSApplication.shared
        let empty = CaptureTranslation(image: try image(), provider: "youdao", english: false, recognize: { _ in [] }, translate: { _, _, _ in XCTFail("Empty OCR must not make a request"); return "" })
        empty.show(on: try XCTUnwrap(NSScreen.main)); try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(empty.original.string.isEmpty); XCTAssertNotNil(empty.panel); empty.close()
        let failed = CaptureTranslation(image: try image(), provider: "youdao", english: false, recognize: { _ in [OCRLine(text: "Original kept", rect: .zero)] }, translate: { _, _, _ in throw CaptureTranslationError.rateLimited })
        failed.show(on: try XCTUnwrap(NSScreen.main)); defer { failed.close() }
        try await Task.sleep(for: .milliseconds(80)); XCTAssertEqual(failed.original.string, "Original kept"); XCTAssertTrue(failed.translated.string.isEmpty)
        XCTAssertNotNil(failed.panel)
    }
}
