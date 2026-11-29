import XCTest
import Foundation
import AppKit
import WebKit
@testable import NotesExportCore

private final class HTMLNavigationObserver: NSObject, WKNavigationDelegate {
    let loaded: XCTestExpectation
    init(_ loaded: XCTestExpectation) { self.loaded = loaded }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded.fulfill() }
}

final class NotesHTMLTests: XCTestCase {
    func testEmbeddedMarkdownDocumentRendersAndPreservesCode() throws {
        let source = """
        <div><b><h1>Document</h1></b></div><div><h1><br></h1></div><div><br></div>
        <div>## First heading</div><div><br></div><div><b>**Important**</b> text</div>
        <div>- One</div><div>- Two</div><div>- Three</div><div><br></div>
        <div>| Name | Value |</div><div>| --- | --- |</div><div>| key | value |</div><div><br></div>
        <div>## Second heading</div><div><br></div><div>```bash</div><div>if [ 1 &lt; 2 ]; then</div><div>echo **literal**</div><div>```</div>
        """
        let result = try NotesHTML.sanitize(source, renderEmbeddedMarkdown: true)
        XCTAssertTrue(result.html.contains("role=\"heading\" aria-level=\"1\""))
        XCTAssertTrue(result.html.contains("<h2>First heading</h2>"))
        XCTAssertTrue(result.html.contains("<h2>Second heading</h2>"))
        XCTAssertTrue(result.html.contains("<strong>Important</strong>"))
        XCTAssertTrue(result.html.contains("<table>")); XCTAssertTrue(result.html.contains("<ul>"))
        XCTAssertTrue(result.html.contains("<pre><code class=\"language-bash\">"))
        XCTAssertTrue(result.html.contains("if [ 1 &lt; 2 ]; then\necho **literal**"))
    }

    func testMarkdownDetectionDoesNotDiscardNativeFormattingOrAssets() throws {
        let text = "<div>## First</div><div>- one</div><div>- two</div><div>- three</div><div>## Second</div>"
        let plain = try NotesHTML.sanitize(text, renderEmbeddedMarkdown: true)
        XCTAssertTrue(plain.html.contains("<h2>First</h2>"))
        let styled = try NotesHTML.sanitize(text + "<div><b>native bold</b></div>", renderEmbeddedMarkdown: true)
        XCTAssertTrue(styled.html.contains("## First")); XCTAssertTrue(styled.html.contains("<b>native bold</b>"))
        XCTAssertTrue(styled.issues.contains("Embedded Markdown kept as text to preserve content"))
        let media = try NotesHTML.sanitize(text + "<div><img src='cid:photo'></div>", localAttachments: ["cid:photo": ["images", "a.png"]], renderEmbeddedMarkdown: true)
        XCTAssertTrue(media.html.contains("## First")); XCTAssertTrue(media.html.contains("src=\"images/a.png\""))
        let markdownImage = try NotesHTML.sanitize(text + "<div>![image][photo]</div><div>[photo]: image.png</div>", renderEmbeddedMarkdown: true)
        XCTAssertTrue(markdownImage.html.contains("![image][photo]"))
        let relativeLink = try NotesHTML.sanitize(text + "<div>[manual](other.md)</div>", renderEmbeddedMarkdown: true)
        XCTAssertTrue(relativeLink.html.contains("[manual](other.md)"))
        XCTAssertTrue(relativeLink.issues.contains("Embedded Markdown kept as text to preserve content"))
        let ordinary = try NotesHTML.sanitize("<div>## single example</div><div>**not a document**</div>", renderEmbeddedMarkdown: true)
        XCTAssertTrue(ordinary.html.contains("## single example"))
    }

    func testMarkdownHtmlIsNotExecuted() throws {
        let source = "<div>## First</div><div>- one</div><div>- two</div><div>- three</div><div>## Second</div><div>&lt;script&gt;alert(1)&lt;/script&gt;</div>"
        let result = try NotesHTML.sanitize(source, renderEmbeddedMarkdown: true)
        XCTAssertTrue(result.html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertFalse(result.html.contains("<script>"))
    }

    @MainActor func testEmbeddedMarkdownDisplaysAsFormattedHTML() async throws {
        _ = NSApplication.shared
        let source = "<div>## First heading</div><div><b>**Important**</b></div><div>- One</div><div>- Two</div><div>- Three</div><div>## Second heading</div><div>| Name | Value |</div><div>| --- | --- |</div><div>| key | value |</div><div>```</div><div>**literal**</div><div>```</div>"
        let html = try NotesHTML.sanitize(source, renderEmbeddedMarkdown: true).html
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 600))
        let window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = web; window.orderFront(nil); defer { window.close() }
        let loaded = expectation(description: "Markdown rendered")
        let observer = HTMLNavigationObserver(loaded); web.navigationDelegate = observer
        web.loadHTMLString(html, baseURL: nil)
        await fulfillment(of: [loaded], timeout: 10)
        let result = try await web.evaluateJavaScript("""
        (() => { const heading = document.querySelector('h2'), bold = document.querySelector('strong'), code = document.querySelector('pre code');
          return document.querySelectorAll('h2').length === 2 && heading.textContent === 'First heading' &&
            parseFloat(getComputedStyle(heading).fontSize) > parseFloat(getComputedStyle(document.body).fontSize) &&
            bold.textContent === 'Important' && parseInt(getComputedStyle(bold).fontWeight, 10) >= 600 &&
            document.querySelectorAll('ul li').length === 3 && document.querySelectorAll('table tr').length === 2 &&
            code.textContent === '**literal**\\n'; })()
        """)
        XCTAssertEqual(result as? Bool, true)
        _ = observer
    }

    func testUserMarkdownArticleWhenProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["ZBOX_NOTES_MARKDOWN_ARTICLE"] else { throw XCTSkip("Real article not supplied") }
        let source = try String(contentsOfFile: path, encoding: .utf8)
        let result = try NotesHTML.sanitize(source, renderEmbeddedMarkdown: true)
        XCTAssertGreaterThanOrEqual(result.html.components(separatedBy: "<h2>").count - 1, 5)
        XCTAssertGreaterThanOrEqual(result.html.components(separatedBy: "<h3>").count - 1, 5)
        XCTAssertGreaterThanOrEqual(result.html.components(separatedBy: "<table>").count - 1, 3)
        XCTAssertGreaterThanOrEqual(result.html.components(separatedBy: "<pre>").count - 1, 8)
        XCTAssertTrue(result.html.contains("<strong>实践要点</strong>"))
        if let output = ProcessInfo.processInfo.environment["ZBOX_NOTES_MARKDOWN_OUTPUT"] { try result.html.write(toFile: output, atomically: true, encoding: .utf8) }
    }
    @MainActor func testHeadingsWrappedInInlineFormattingStayOnTheirOwnLines() async throws {
        _ = NSApplication.shared
        let input = "<div><b><h2>1.</h2></b><b><h2> Confirm</h2></b><b><h2><br></h2></b></div><div>Body</div><div><span><b><h2>2.</h2></b></span><b><h2> Create</h2></b><i><h2> service</h2></i></div><div><h2>Explicit<br>break</h2></div>"
        let result = try NotesHTML.sanitize(input)
        XCTAssertEqual(try NotesHTML.plainText(result.html), "1. Confirm\nBody\n2. Create service\nExplicit\nbreak\n")
        XCTAssertTrue(result.html.contains("role=\"heading\" aria-level=\"2\""))
        XCTAssertFalse(result.html.contains("<h2> Confirm"))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 600))
        let window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = web; window.orderFront(nil); defer { window.close() }
        let loaded = expectation(description: "Wrapped headings rendered")
        let observer = HTMLNavigationObserver(loaded); web.navigationDelegate = observer
        web.loadHTMLString(result.html, baseURL: nil)
        await fulfillment(of: [loaded], timeout: 10)
        let value = try await web.evaluateJavaScript("""
        (() => { document.querySelector('head style').remove();
          const lines = document.body.children;
          const sameLine = index => { const headings = [...lines[index].querySelectorAll('strong')].filter(e => e.textContent.trim());
            const y = headings.map(e => e.getBoundingClientRect().top); return headings.length >= 2 && Math.max(...y) - Math.min(...y) < 2; };
          const text = lines[3].querySelector('strong'), first = document.createRange(), last = document.createRange();
          first.selectNodeContents(text.firstChild); last.selectNodeContents(text.lastChild);
          return sameLine(0) && sameLine(2) && lines[1].getBoundingClientRect().top > lines[0].getBoundingClientRect().top &&
            lines[2].getBoundingClientRect().top > lines[1].getBoundingClientRect().top && last.getBoundingClientRect().top > first.getBoundingClientRect().top; })()
        """)
        XCTAssertEqual(value as? Bool, true)
        _ = observer
    }
    @MainActor func testHeadingFragmentsRenderOnOneLineWithoutRemovingBreaks() async throws {
        _ = NSApplication.shared
        let html = "<div><h2>First</h2><h2>(</h2><h2>Name</h2><h2>)</h2></div><div><h3>Second</h3><b> mixed</b></div><div><h2>Third<br>Fourth</h2></div>"
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 600))
        let window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = web; window.orderFront(nil)
        defer { window.close() }
        let loaded = expectation(description: "HTML rendered")
        let observer = HTMLNavigationObserver(loaded); web.navigationDelegate = observer
        web.loadHTMLString(try NotesHTML.sanitize(html).html, baseURL: nil)
        await fulfillment(of: [loaded], timeout: 10)
        let result = try await web.evaluateJavaScript("""
        (() => { document.querySelector('head style').remove();
        const d = document.body.children, h = [...d[0].querySelectorAll('strong')];
        const y = h.map(e => e.getBoundingClientRect().top), t = d[2].querySelector('strong');
        const first = document.createRange(), last = document.createRange();
        first.selectNodeContents(t.firstChild); last.selectNodeContents(t.lastChild);
        return h.length === 4 && Math.max(...y) - Math.min(...y) < 2 &&
          d[1].getBoundingClientRect().top > Math.max(...y) &&
          Math.abs(d[1].querySelector('strong').getBoundingClientRect().bottom - d[1].querySelector('b').getBoundingClientRect().bottom) < 5 &&
          last.getBoundingClientRect().top > first.getBoundingClientRect().top; })()
        """)
        XCTAssertEqual(result as? Bool, true)
        _ = observer
    }
    func testNotesHeadingFragmentsKeepTheirContainingLine() throws {
        let html = "<div><h2>First</h2><h2> (</h2><h2>Name</h2><h2>)</h2></div><div><h3>Second</h3><h3><br></h3></div><div><h2>Third<br>Fourth</h2></div>"
        let result = try NotesHTML.sanitize(html)
        XCTAssertTrue(result.html.contains("<div role=\"heading\" aria-level=\"2\"><strong style=\"font-size: 1.25em\">First</strong><strong style=\"font-size: 1.25em\"> (</strong><strong style=\"font-size: 1.25em\">Name</strong><strong style=\"font-size: 1.25em\">)</strong></div>"))
        XCTAssertTrue(result.html.contains("<strong style=\"font-size: 1.1em\">Second</strong><strong style=\"font-size: 1.1em\"><br></strong>"))
        XCTAssertTrue(result.html.contains("<strong style=\"font-size: 1.25em\">Third<br>Fourth</strong>"))
        XCTAssertEqual(try NotesHTML.plainText(result.html), "First (Name)\nSecond\nThird\nFourth\n")
    }
    func testInlineHeadingLevelsAndMixedFormatting() throws {
        let input = "<div><h1>One</h1><b>bold</b><h2 style='color: red'>Two</h2><h3>Three</h3><h4>Four</h4><h5>Five</h5><h6>Six</h6></div><h2>Standalone</h2>"
        let result = try NotesHTML.sanitize(input)
        for size in ["1.5em", "1.25em", "1.1em", "1em", "0.83em", "0.67em"] {
            XCTAssertTrue(result.html.contains("<strong style=\"font-size: \(size)"))
        }
        XCTAssertTrue(result.html.contains("<b>bold</b>"))
        XCTAssertTrue(result.html.contains("font-size: 1.25em; color: red"))
        XCTAssertTrue(result.html.contains("<h2>Standalone</h2>"))
        XCTAssertEqual(try NotesHTML.plainText(result.html), "OneboldTwoThreeFourFiveSix\nStandalone\n")
    }
    func testKeepsUnicodeLineSeparatorsAndSpacesInListText() throws {
        let html = "<ul><li>First\u{2028} Second</li><li>Third</li></ul>"
        let result = try NotesHTML.sanitize(html)
        XCTAssertTrue(result.html.contains("First\u{2028} Second"))
        XCTAssertEqual(try NotesHTML.plainText(result.html), "First\u{2028} Second\nThird\n")
    }
    func testPreservesTextEntitiesAndIntentionalNewlinesAcrossElements() throws {
        let html = """
        <html><body><div>中文 &amp; &lt;tag&gt; &quot;quote&quot; &amp;quot;</div><div>{&quot;key&quot;:&quot;value&quot;}</div><p><span>inline</span><b> bold</b> tail</p><pre>first
        second
        </pre><div>line<br>break</div><ul><li>one</li><li>two</li></ul></body></html>
        """
        let result = try NotesHTML.sanitize(html)
        XCTAssertTrue(result.html.contains(#"<div>中文 &amp; &lt;tag&gt; "quote" &amp;quot;</div>"#))
        XCTAssertTrue(result.html.contains(#"<div>{"key":"value"}</div>"#))
        XCTAssertTrue(result.html.contains("<p><span>inline</span><b> bold</b> tail</p>"))
        XCTAssertTrue(result.html.contains("<pre>first\nsecond\n</pre>"))
        XCTAssertTrue(result.html.contains("<div>line<br>break</div>"))
        XCTAssertTrue(result.html.contains("<li>one</li><li>two</li>"))
        let text = try NotesHTML.plainText(result.html)
        XCTAssertEqual(text, "中文 & <tag> \"quote\" &quot;\n{\"key\":\"value\"}\ninline bold tail\nfirst\nsecond\nline\nbreak\none\ntwo\n")
    }

    func testPlainTextDoesNotAddBlankLinesForNestedBlocksOrTrailingBreaks() throws {
        let result = try NotesHTML.sanitize("<div><h1>Title</h1></div><div>One<br></div><div>Two</div><div></div><div>Three</div>")
        XCTAssertEqual(try NotesHTML.plainText(result.html), "Title\nOne\nTwo\n\nThree\n")
    }

    func testEscapesAttributeQuotesWithoutDoubleDecodingText() throws {
        let result = try NotesHTML.sanitize(#"<a href='https://example.com/?q=&quot;x&quot;&amp;y=1'>"quoted" &amp;quot; &amp;lt;</a>"#)
        XCTAssertTrue(result.html.contains(#"href="https://example.com/?q=&quot;x&quot;&amp;y=1""#))
        XCTAssertTrue(result.html.contains(#">"quoted" &amp;quot; &amp;lt;</a>"#))
        XCTAssertEqual(try NotesHTML.plainText(result.html), #""quoted" &quot; &lt;"#)
    }

    func testNotesLegacyEntitiesWithoutSemicolons() throws {
        let html = #"<div>{&quotkey&quot:&quotvalue&quot} &ltspan&gt &ampcopy &copy 2026 &#34x &#x22y</div><div>&amp;quot &amp;lt; &amp;amp</div><a href="https://example.com/?a=1&ampvalue=2">link</a>"#
        let result = try NotesHTML.sanitize(html)
        XCTAssertTrue(result.html.contains(#"<div>{"key":"value"} &lt;span&gt; &amp;copy © 2026 "x "y</div>"#))
        XCTAssertTrue(result.html.contains("<div>&amp;quot &amp;lt; &amp;amp</div>"))
        XCTAssertTrue(result.html.contains(#"href="https://example.com/?a=1&amp;ampvalue=2""#))
        XCTAssertEqual(try NotesHTML.plainText(result.html), "{\"key\":\"value\"} <span> &copy © 2026 \"x \"y\n&quot &lt; &amp\nlink")
    }
    func testPreservesSafeNotesFormattingAndOmitsHeadText() throws {
        let html = """
        <html><head><title>Hidden document title</title></head><body style="text-align: left"><div><h1>Title</h1></div><div><br></div><p><span style="font-size: 18px; color: rgb(20, 30, 40); font-weight: 700; text-decoration: underline; font-family: 苹方, sans-serif">中文 🐱</span> <font face="Helvetica Neue" color="#336699" size="4">legacy</font></p><ul><li>One</li><li>Two</li></ul><table><tr><td colspan="2">Cell</td></tr></table></body></html>
        """
        let result = try NotesHTML.sanitize(html)
        XCTAssertFalse(result.html.contains("Hidden document title"))
        XCTAssertTrue(result.html.contains("中文 🐱"))
        XCTAssertTrue(result.html.contains("font-size: 18px"))
        XCTAssertTrue(result.html.contains("color: rgb(20, 30, 40)"))
        XCTAssertTrue(result.html.contains("font-weight: 700"))
        XCTAssertTrue(result.html.contains("font-family: 苹方, sans-serif"))
        XCTAssertTrue(result.html.contains("font-family: Helvetica Neue"))
        XCTAssertTrue(result.html.contains("font-size: large"))
        XCTAssertTrue(result.html.contains("text-align: left"))
        XCTAssertTrue(result.html.contains("<ul>")); XCTAssertTrue(result.html.contains("colspan=\"2\""))
        XCTAssertTrue(result.html.contains("table { border-collapse: collapse; }"))
        XCTAssertTrue(result.issues.isEmpty, "\(result.issues)")
        let text = try NotesHTML.plainText(result.html)
        XCTAssertTrue(text.contains("中文 🐱")); XCTAssertFalse(text.contains("border-collapse")); XCTAssertFalse(text.contains("font-size"))
    }

    func testRejectsUnsafeCSSAndPreservesSafeDeclarations() throws {
        let html = """
        <p style="color: red; background-image: url(https://example.com/tracker); font-size: expression(alert(1)); font-family: x\\3b color:red; text-align: center">Sample</p>
        """
        let result = try NotesHTML.sanitize(html)
        XCTAssertTrue(result.html.contains("color: red"))
        XCTAssertTrue(result.html.contains("text-align: center"))
        XCTAssertFalse(result.html.contains("example.com"))
        XCTAssertFalse(result.html.contains("expression"))
        XCTAssertFalse(result.html.contains("x\\3b"))
        XCTAssertTrue(result.issues.contains("Some HTML formatting omitted"))
    }

    func testDoesNotLoadExternalEntities() throws {
        let secret = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try "private-sentinel-content".write(to: secret, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: secret) }
        let html = "<!DOCTYPE html [<!ENTITY xxe SYSTEM \"\(secret.absoluteString)\">]><html><body>&xxe;</body></html>"
        let result = try NotesHTML.sanitize(html)
        XCTAssertFalse(result.html.contains("private-sentinel-content"))
    }

    func testPreservesListNumbersAndChecklistState() throws {
        let html = "<ol start='4' type='A'><li value='6'>Item</li></ol><p><input type='checkbox' checked>Done</p><p><input type='checkbox'>Pending</p><input type='text' value='hidden'>"
        let result = try NotesHTML.sanitize(html)
        XCTAssertTrue(result.html.contains("<ol start=\"4\" type=\"A\">"))
        XCTAssertTrue(result.html.contains("<li value=\"6\">"))
        XCTAssertTrue(result.html.contains("<input type=\"checkbox\" disabled checked>"))
        XCTAssertTrue(result.html.contains("<input type=\"checkbox\" disabled>"))
        XCTAssertFalse(result.html.contains("value=\"hidden\""))
        let text = try NotesHTML.plainText(result.html)
        XCTAssertTrue(text.contains("☑ Done")); XCTAssertTrue(text.contains("☐ Pending"))
    }

    func testSanitizesScriptsExternalResourcesAndDangerousLinks() throws {
        let html = """
        <html><body><h1>Title</h1><p onclick="alert(1)">Safe &amp; sound</p><script>alert(1)</script><img src="https://example.com/tracker"><a href="javascript:alert(1)">bad</a><a href="https://example.com/a?x=1&amp;y=2">good</a><table><tr><td colspan="2">Cell</td></tr></table></body></html>
        """
        let result = try NotesHTML.sanitize(html)
        XCTAssertTrue(result.html.contains("<h1>Title"))
        XCTAssertTrue(result.html.contains("Safe &amp; sound"))
        XCTAssertTrue(result.html.contains("colspan=\"2\""))
        XCTAssertFalse(result.html.contains("onclick"))
        XCTAssertFalse(result.html.contains("<script"))
        XCTAssertFalse(result.html.contains("tracker"))
        XCTAssertFalse(result.html.contains("javascript:"))
        XCTAssertTrue(result.html.contains("href=\"https://example.com/a?x=1&amp;y=2\""))
        XCTAssertTrue(result.issues.contains("Image requires resolution"))
        let mapped = try NotesHTML.sanitize("<img src='cid:photo'><img src='cid:bad'>", localAttachments: ["cid:photo": ["附件", "a b.png"], "cid:bad": ["..", "bad"]])
        XCTAssertTrue(mapped.html.contains("src=\"%E9%99%84%E4%BB%B6/a%20b.png\""))
        XCTAssertFalse(mapped.html.contains("../bad")); XCTAssertTrue(mapped.issues.contains("Image requires resolution"))
    }
}
