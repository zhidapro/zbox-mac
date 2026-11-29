import AppKit
import ToolboxUI

private final class CaptureTranslationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" { performClose(nil); return true }
        return super.performKeyEquivalent(with: event)
    }
}

private final class CaptureTranslationScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let text = documentView as? NSTextView, contentSize.width > 0 else { return }
        let width = contentSize.width
        // The document must fit the viewport even when AppKit restores or resizes the window.
        text.maxSize.width = width
        if text.frame.width != width { text.setFrameSize(CGSize(width: width, height: text.frame.height)) }
        let containerWidth = max(0, width - text.textContainerInset.width * 2)
        if text.textContainer?.containerSize.width != containerWidth {
            text.textContainer?.containerSize = CGSize(width: containerWidth, height: .greatestFiniteMagnitude)
        }
    }
}

@MainActor
final class CaptureTranslation: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private let image: CGImage
    private var provider: String
    private var english: Bool
    private let recognize: @Sendable (CGImage) throws -> [OCRLine]
    private let translate: @Sendable (String, String, String) async throws -> String
    private var recognition: Task<[OCRLine], Error>?
    private var request: Task<Void, Never>?
    private var generation = UUID()
    private(set) var panel: NSPanel?
    // Keep first-result wrapping and document sizing synchronous, before the window's next display pass.
    let original = OCRTextView(usingTextLayoutManager: false), translated = OCRTextView(usingTextLayoutManager: false)
    private let status = label("", size: 12, secondary: true), service = label("", size: 12)
    private let sourceTitle = label("", weight: .semibold), targetTitle = label("", weight: .semibold)
    private let detectedLanguage = label("", size: 11, secondary: true)
    private let count = label("", size: 11, secondary: true)
    private let target = NSPopUpButton()
    private var targetWidth: NSLayoutConstraint?
    private var copyWidths: [NSLayoutConstraint] = []
    private var copyFeedback: [ObjectIdentifier: Task<Void, Never>] = [:]
    private let languages = ["smart", "zh", "en", "ja", "ko"]
    private var copyOriginal: ActionButton!, copyTranslation: ActionButton!, retry: ActionButton!, back: ActionButton!
    private enum State { case recognizing, translating, complete, edited, empty, failed(String) }
    private var state: State = .recognizing
    private var recognitionFailed = false
    var onClose: (() -> Void)?

    init(image: CGImage, provider: String, english: Bool,
         recognize: @escaping @Sendable (CGImage) throws -> [OCRLine] = { try ScreenshotOCR.recognize($0, forTranslation: true) },
         translate: @escaping @Sendable (String, String, String) async throws -> String = { try await CaptureTranslationClient().translate($0, provider: $1, target: $2) }) {
        self.image = image; self.provider = provider; self.english = english; self.recognize = recognize; self.translate = translate
    }
    private func t(_ zh: String, _ en: String) -> String { english ? en : zh }
    func show(on screen: NSScreen) {
        let size = CGSize(width: min(860, screen.visibleFrame.width - 40), height: min(560, screen.visibleFrame.height - 40))
        let panel = CaptureTranslationPanel(contentRect: CGRect(origin: CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2), size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.backgroundColor = Style.surface
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.delegate = self
        panel.contentView = Surface(Style.canvas)
        panel.minSize = CGSize(width: 680, height: 430)
        target.target = self; target.action = #selector(targetChanged); target.isBordered = false; target.font = .systemFont(ofSize: 12)
        targetWidth = target.widthAnchor.constraint(equalToConstant: 100); targetWidth?.isActive = true
        copyOriginal = ActionButton("") { [weak self] in self?.copy(from: self?.original) }
        copyTranslation = ActionButton("") { [weak self] in self?.copy(from: self?.translated) }
        copyWidths = [copyOriginal!, copyTranslation!].map { button in
            button.font = .systemFont(ofSize: 12, weight: .medium); button.tone = .text
            button.heightAnchor.constraint(equalToConstant: 26).isActive = true
            let width = button.widthAnchor.constraint(equalToConstant: 68); width.isActive = true; return width
        }
        retry = ActionButton("") { [weak self] in
            guard let self else { return }; if recognitionFailed { startRecognition() } else { startTranslation() }
        }
        back = ActionButton("", primary: true) { [weak self] in self?.close() }
        back.keyEquivalent = "\u{1b}"
        let left = pane(original, title: sourceTitle, accessory: detectedLanguage, footer: stack([count, NSView(), copyOriginal], vertical: false, spacing: 8))
        let right = pane(translated, title: targetTitle, accessory: target, footer: stack([NSView(), copyTranslation], vertical: false, spacing: 8))
        original.delegate = self; original.allowsUndo = true; original.isEditable = false; translated.isEditable = false
        let columns = stack([left, right], vertical: false, spacing: 16); columns.alignment = .height
        left.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true
        for button in [retry!, back!] { button.heightAnchor.constraint(equalToConstant: 32).isActive = true; button.widthAnchor.constraint(greaterThanOrEqualToConstant: 112).isActive = true }
        let heading = stack([status, NSView(), service], vertical: false, spacing: 12)
        let actions = stack([NSView(), retry!, back!], vertical: false, spacing: 10)
        let content = stack([heading, columns, actions], spacing: 16)
        content.arrangedSubviews.forEach { $0.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        fill(content, in: panel.contentView!, inset: 24)
        self.panel = panel; updateContext(english: english, provider: provider)
        WindowPlacement.remember(panel, key: "translation")
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true); startRecognition()
    }
    private func pane(_ text: OCRTextView, title: NSTextField, accessory: NSView, footer: NSStackView) -> NSView {
        text.onEscape = { [weak self] in self?.close() }; text.isRichText = false; text.font = .systemFont(ofSize: 15)
        text.textColor = Style.ink; text.backgroundColor = Style.surface; text.textContainerInset = CGSize(width: 14, height: 14)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
        text.defaultParagraphStyle = paragraph; text.typingAttributes[.paragraphStyle] = paragraph
        text.isVerticallyResizable = true; text.isHorizontallyResizable = false; text.autoresizingMask = [.width]
        text.minSize = .zero; text.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.containerSize = CGSize(width: 350, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true; text.textContainer?.heightTracksTextView = false
        text.textContainer?.lineBreakMode = .byWordWrapping
        text.frame = CGRect(x: 0, y: 0, width: 350, height: 0)
        let scroll = CaptureTranslationScrollView(); scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = false
        scroll.horizontalScrollElasticity = .none
        scroll.autohidesScrollers = true; scroll.scrollerStyle = .legacy; scroll.drawsBackground = false; scroll.documentView = text
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        let header = stack([title, NSView(), accessory], vertical: false, spacing: 8)
        header.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let content = stack([header, scroll, footer], spacing: 8)
        content.arrangedSubviews.forEach { $0.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        let surface = Surface(Style.surface, border: Style.line, radius: 9); fill(content, in: surface, inset: 12)
        return surface
    }
    func updateContext(english: Bool, provider: String) {
        let changedService = self.provider != provider
        self.english = english; self.provider = provider
        guard let panel else { return }
        panel.title = t("截图翻译", "Translate capture")
        service.stringValue = provider == "bing" ? t("Bing 翻译", "Bing Translator") : t("有道翻译", "Youdao")
        sourceTitle.stringValue = t("原文", "Original"); targetTitle.stringValue = t("译文", "Translation")
        detectedLanguage.stringValue = t("自动识别", "Auto-detect")
        original.setAccessibilityLabel(sourceTitle.stringValue); translated.setAccessibilityLabel(targetTitle.stringValue)
        let selected = max(0, target.indexOfSelectedItem)
        target.removeAllItems(); target.addItems(withTitles: [t("智能互译", "Smart direction"), t("简体中文", "Simplified Chinese"), t("英文", "English"), t("日文", "Japanese"), t("韩文", "Korean")]); target.selectItem(at: selected)
        targetWidth?.constant = max(96, ceil(target.itemTitles.map { ($0 as NSString).size(withAttributes: [.font: target.font!]).width }.max() ?? 0) + 28)
        target.setAccessibilityLabel(t("目标语言", "Target language"))
        for (index, title) in [t("复制原文", "Copy original"), t("复制译文", "Copy translation")].enumerated() {
            copyWidths[index].constant = ceil((title as NSString).size(withAttributes: [.font: copyOriginal.font!]).width) + 16
        }
        updateCopyTitles()
        back.title = t("关闭", "Close")
        [copyOriginal!, copyTranslation!, back!].forEach { $0.setAccessibilityLabel($0.title) }
        if changedService, recognition == nil { invalidateTranslation() } else { refresh() }
    }
    private func startRecognition() {
        cancelTasks(); recognitionFailed = false; state = .recognizing; original.string = ""; translated.string = ""; original.isEditable = false; refresh()
        let image = image, recognize = recognize, token = generation
        let job = Task.detached(priority: .userInitiated) { try recognize(image) }; recognition = job
        Task { @MainActor [weak self] in
            let result = await job.result
            guard let self, self.panel != nil, generation == token, !job.isCancelled else { return }
            recognition = nil; original.isEditable = true
            switch result {
            case .success(let lines):
                original.string = lines.map(\.text).joined(separator: "\n")
                original.sizeToFit()
                if original.string.isEmpty { state = .empty; refresh() } else { startTranslation() }
            case .failure(let error): recognitionFailed = true; state = .failed(t("文字识别失败：", "Recognition failed: ") + error.localizedDescription); refresh()
            }
        }
    }
    func startTranslation() {
        request?.cancel(); generation = UUID()
        do { try CaptureTranslationClient.validate(original.string) }
        catch { state = .failed((error as? CaptureTranslationError)?.message(english: english) ?? error.localizedDescription); refresh(); return }
        let text = original.string, provider = provider, language = languages[max(0, target.indexOfSelectedItem)], translate = translate, token = generation
        translated.string = ""; state = .translating; refresh()
        request = Task { @MainActor [weak self] in
            do {
                let result = try await translate(text, provider, language)
                guard let self, panel != nil, generation == token, !Task.isCancelled else { return }
                translated.string = result; translated.sizeToFit(); state = .complete; request = nil; refresh()
            } catch {
                guard let self, panel != nil, generation == token, !Task.isCancelled else { return }
                state = .failed((error as? CaptureTranslationError)?.message(english: english) ?? t("翻译失败，请检查网络后重试。", "Translation failed. Check your connection and retry.")); request = nil; refresh()
            }
        }
    }
    func textDidChange(_ notification: Notification) { invalidateTranslation() }
    @objc private func targetChanged() { if recognition == nil { invalidateTranslation() } }
    private func invalidateTranslation() {
        request?.cancel(); request = nil; generation = UUID(); translated.string = ""
        state = original.string.isEmpty ? .empty : .edited; refresh()
    }
    private func refresh() {
        guard panel != nil else { return }
        count.stringValue = "\(original.string.count) / 3000"
        copyOriginal.isEnabled = !original.string.isEmpty
        copyTranslation.isEnabled = false; retry.isEnabled = recognitionFailed || !original.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        retry.title = recognitionFailed ? t("重新识别", "Recognize again") : t("重新翻译", "Translate again")
        retry.setAccessibilityLabel(retry.title)
        switch state {
        case .recognizing: status.stringValue = t("正在本机识别文字…", "Recognizing text on this Mac…"); retry.isEnabled = false
        case .translating: status.stringValue = t("识别完成，正在翻译…", "Text recognized. Translating…"); retry.isEnabled = false
        case .complete: status.stringValue = t("翻译完成 · 原文可编辑", "Translation complete · Original text is editable"); copyTranslation.isEnabled = true
        case .edited: status.stringValue = t("原文或目标已调整，请重新翻译。", "Text or target changed. Translate again.")
        case .empty: status.stringValue = t("未识别到文字，可关闭后重新截图。", "No text found. Close this window and take another capture.")
        case .failed(let message): status.stringValue = message
        }
    }
    private func copy(from text: NSTextView?) {
        guard let text, !text.string.isEmpty else { return }
        let range = text.selectedRange(), value = range.length > 0 ? (text.string as NSString).substring(with: range) : text.string
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(value, forType: .string) else { return }
        let button = text === original ? copyOriginal! : copyTranslation!, key = ObjectIdentifier(button)
        copyFeedback[key]?.cancel()
        copyFeedback[key] = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, panel != nil else { return }
            copyFeedback.removeValue(forKey: key); updateCopyTitles()
        }
        updateCopyTitles()
    }
    private func updateCopyTitles() {
        for button in [copyOriginal!, copyTranslation!] {
            button.title = copyFeedback[ObjectIdentifier(button)] != nil ? t("已复制", "Copied") :
                button === copyOriginal ? t("复制原文", "Copy original") : t("复制译文", "Copy translation")
            button.setAccessibilityLabel(button.title)
        }
    }
    private func cancelTasks() { generation = UUID(); recognition?.cancel(); recognition = nil; request?.cancel(); request = nil }
    func windowWillClose(_ notification: Notification) { close() }
    func close() {
        copyFeedback.values.forEach { $0.cancel() }; copyFeedback.removeAll()
        cancelTasks(); guard let panel else { return }; self.panel = nil
        panel.delegate = nil; panel.orderOut(nil); panel.close()
        let callback = onClose; onClose = nil; callback?()
    }
}
