import AppKit

enum RichClipboard {
    static func write(html: String, text: String, to pasteboard: NSPasteboard) throws {
        let item = NSPasteboardItem()
        guard item.setString(html, forType: .html), item.setString(text, forType: .string) else { throw WebServiceError(code: "clipboard_failed") }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { throw WebServiceError(code: "clipboard_failed") }
    }
}
