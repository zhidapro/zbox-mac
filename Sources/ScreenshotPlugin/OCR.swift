import AppKit
import Vision
import CoreImage
import ToolboxUI

struct OCRLine {
    let text: String
    let rect: CGRect // Image pixels, origin at the bottom left.
    var confidence: Float = 1
    var edgeDistance: CGFloat = .greatestFiniteMagnitude // Distance from an artificial tile edge, in line heights.
}

enum ScreenshotOCR {
    static func recognize(_ image: CGImage, forTranslation: Bool = false) throws -> [OCRLine] {
        var lines: [OCRLine] = []
        var extraRequests = 0
        // Tile long screenshots at native resolution; Vision should not shrink an entire long image.
        let tileHeight = 2048, overlap = 100
        var top = 0
        while top < image.height {
            try Task.checkCancellation()
            let height = min(tileHeight, image.height - top)
            guard let tile = image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height)) else { break }
            let recognition = try recognizeTile(tile, forTranslation: forTranslation,
                prepareSmallImage: image.height <= tileHeight && image.width * image.height <= 1_000_000)
            extraRequests += recognition.extraRequests
            let tileLines = recognition.lines.map { line in
                var distance = CGFloat.greatestFiniteMagnitude
                if top > 0 { distance = CGFloat(height) - line.rect.maxY }
                if top + height < image.height { distance = min(distance, line.rect.minY) }
                return OCRLine(text: line.text, rect: line.rect.offsetBy(dx: 0, dy: CGFloat(image.height - top - height)),
                               confidence: line.confidence, edgeDistance: distance / max(1, line.rect.height))
            }
            mergeTile(tileLines, into: &lines)
            if top + height == image.height { break }
            top += tileHeight - overlap
        }
        lines = try refine(lines, in: image, remainingRetries: 3 - extraRequests) {
            try recognizeTile($0, forTranslation: forTranslation).lines
        }
        try Task.checkCancellation()
        var rows: [[OCRLine]] = []
        for line in lines.sorted(by: { $0.rect.midY > $1.rect.midY }) {
            if let index = rows.firstIndex(where: { row in
                let rect = row[0].rect
                return min(rect.maxY, line.rect.maxY) - max(rect.minY, line.rect.minY) > min(rect.height, line.rect.height) * 0.5
            }) { rows[index].append(line) }
            else { rows.append([line]) }
        }
        return rows.map { row in
            let ordered = row.sorted { $0.rect.minX < $1.rect.minX }
            return OCRLine(text: ordered.map(\.text).joined(separator: " "), rect: ordered.dropFirst().reduce(ordered[0].rect) { $0.union($1.rect) },
                           confidence: ordered.map(\.confidence).min() ?? 1)
        }
    }
    private static func recognizeTile(_ image: CGImage, forTranslation: Bool, prepareSmallImage: Bool = false) throws -> (lines: [OCRLine], extraRequests: Int) {
        try Task.checkCancellation()
        // Sparse small text on a light, uniform background benefits from one larger first pass.
        // Retry crops have already been enhanced; do not enlarge them a second time.
        let scaled = !forTranslation && prepareSmallImage && shouldEnlargeSmallText(image) ? enhancementContext.createCGImage(
            CIImage(cgImage: image).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 2]),
            from: CGRect(x: 0, y: 0, width: image.width * 2, height: image.height * 2)) : nil
        let input = scaled ?? image
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate; request.usesLanguageCorrection = forTranslation
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.automaticallyDetectsLanguage = true
        if forTranslation {
            let supported = try request.supportedRecognitionLanguages()
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"].filter { supported.contains($0) }
        }
        try VNImageRequestHandler(cgImage: input, options: [:]).perform([request])
        try Task.checkCancellation()
        let original = request.results ?? []
        var observations = original
        var extraRequests = 0
        let text = original.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        if !forTranslation, prepareSmallImage, isNumericCode(text) {
            // Language detection is unreliable for JSON dominated by digits rather than words.
            // One bounded Latin retry; enlarge multiline input to retain standalone braces.
            let centers = original.map { $0.boundingBox.midY }
            let rowHeight = original.map { $0.boundingBox.height }.max() ?? 1
            let multiline = (centers.max() ?? 0) - (centers.min() ?? 0) > rowHeight
            let numericInput = multiline ? enhancementContext.createCGImage(
                CIImage(cgImage: image).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 2]),
                from: CGRect(x: 0, y: 0, width: image.width * 2, height: image.height * 2)) ?? image : image
            request.recognitionLanguages = ["en-US"]; request.automaticallyDetectsLanguage = false
            request.usesLanguageCorrection = true
            extraRequests = 1
            do {
                try Task.checkCancellation()
                try VNImageRequestHandler(cgImage: numericInput, options: [:]).perform([request])
                let candidates = request.results ?? []
                let originalConfidence = original.map { $0.topCandidates(1).first?.confidence ?? 0 }.reduce(0, +) / Float(max(1, original.count))
                let candidateConfidence = candidates.map { $0.topCandidates(1).first?.confidence ?? 0 }.reduce(0, +) / Float(max(1, candidates.count))
                if candidates.count >= original.count && candidateConfidence >= originalConfidence { observations = candidates }
            } catch is CancellationError { throw CancellationError() }
            catch { /* Keep the first pass if this optional retry fails. */ }
        }
        try Task.checkCancellation()
        let lines: [OCRLine] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, !candidate.string.isEmpty else { return nil }
            return OCRLine(text: candidate.string,
                           rect: VNImageRectForNormalizedRect(observation.boundingBox, image.width, image.height),
                           confidence: candidate.confidence)
        }
        return (lines, extraRequests)
    }
    static func isNumericCode(_ text: String) -> Bool {
        let characters = text.filter { !$0.isWhitespace }
        let digits = characters.filter { $0.isASCII && $0.isNumber }.count
        return digits >= 8 && digits * 2 > characters.count
            && characters.filter { $0 == "\"" }.count >= 2
            && (characters.contains(":") || characters.contains("："))
            && characters.unicodeScalars.allSatisfy {
                $0.value < 0x0250 || (0x2000...0x206F).contains($0.value) || (0xFF01...0xFF5E).contains($0.value)
            }
    }
    static func shouldEnlargeSmallText(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        // Bound both the scan and the expanded Vision input to four million pixels.
        guard width >= 32, height >= 16, width <= 2048, width * height <= 1_000_000 else { return false }
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            context.setFillColor(gray: 1, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return false }
        let corners = [pixels[0], pixels[width - 1], pixels[(height - 1) * width], pixels.last!]
        guard let background = corners.min(), background >= 200, Int(corners.max()!) - Int(background) <= 8 else { return false }
        let threshold = background - 24
        var bands: [Int] = [], bandHeight = 0, inkPixels = 0
        for y in 0..<height {
            var ink = 0
            for x in 0..<width where pixels[y * width + x] < threshold { ink += 1 }
            // Rules, large controls and textured backgrounds are not small text.
            if ink > width / 2 { return false }
            inkPixels += ink
            if ink >= 3 {
                bandHeight += 1
                if bandHeight > 11 { return false }
            }
            else if bandHeight > 0 { bands.append(bandHeight); bandHeight = 0 }
        }
        if bandHeight > 0 { bands.append(bandHeight) }
        return bands.count >= 2 && bands.allSatisfy { (4...11).contains($0) }
            && inkPixels < width * height / 5
    }
    static func mergeTile(_ incoming: [OCRLine], into lines: inout [OCRLine]) {
        // Only deduplicate across tiles, never between observations from the same tile.
        let previous = lines
        var replaced = Set<Int>(), additions: [OCRLine] = []
        for line in incoming {
            let matches = previous.indices.filter { isDuplicate(previous[$0], line) }
            guard !matches.isEmpty else { additions.append(line); continue }
            guard matches.allSatisfy({ !replaced.contains($0) }) else { continue }
            let oldRect = matches.reduce(CGRect.null) { $0.union(previous[$1].rect) }
            let confidence = matches.map { previous[$0].confidence }.min() ?? 1
            let distance = matches.map { previous[$0].edgeDistance }.min() ?? .greatestFiniteMagnitude
            let oldClipped = distance < 0.2, newClipped = line.edgeDistance < 0.2
            // A tile may detect words separately where its neighbour detected a whole line.
            // Keep the whole line rather than replacing it with just one confident word.
            guard oldClipped || line.rect.width >= oldRect.width * 0.8 else { continue }
            let preferNew = oldClipped != newClipped ? oldClipped
                : (abs(line.confidence - confidence) > 0.05 ? line.confidence > confidence
                   : line.edgeDistance > distance || (matches.count > 1 && line.confidence >= confidence))
            if preferNew { replaced.formUnion(matches); additions.append(line) }
        }
        lines = previous.indices.filter { !replaced.contains($0) }.map { previous[$0] } + additions
    }
    private static let enhancementContext = CIContext(options: [.cacheIntermediates: false])

    struct RetryRegion {
        var rect: CGRect
        var indices: [Int]
        var recoversSmallText: Bool
    }

    static func retryRegions(_ lines: [OCRLine], imageSize: CGSize) -> [RetryRegion] {
        let bounds = CGRect(origin: .zero, size: imageSize)
        let seeds = lines.indices.filter {
            lines[$0].confidence < 0.4 || (lines[$0].confidence < 0.8 && lines[$0].rect.height.rounded() <= 11)
        }.sorted { lines[$0].confidence == lines[$1].confidence ? $0 < $1 : lines[$0].confidence < lines[$1].confidence }
        func padded(_ line: OCRLine, small: Bool = false) -> CGRect {
            let padding = max(6, line.rect.height * 0.4)
            return line.rect.insetBy(dx: -(small ? max(padding, line.rect.height * 4) : padding),
                                    dy: -(small ? max(padding, line.rect.height * 3) : padding)).integral.intersection(bounds)
        }
        var regions: [RetryRegion] = []
        for index in seeds {
            if regions.contains(where: { $0.indices.contains(index) }) { continue }
            let small = lines[index].rect.height.rounded() <= 11
            var region = RetryRegion(rect: padded(lines[index], small: small), indices: [index], recoversSmallText: small)
            for neighbour in lines.indices where neighbour != index && lines[neighbour].confidence < 0.8 {
                let other = padded(lines[neighbour])
                let intersection = region.rect.intersection(other)
                let union = region.rect.union(other)
                if !intersection.isNull, intersection.width > min(region.rect.width, other.width) * 0.5,
                   union.height <= max(96, lines[index].rect.height * 4), union.width * union.height * 4 <= 2_000_000 {
                    region.rect = union; region.indices.append(neighbour)
                }
            }
            guard region.rect.width > 0, region.rect.height > 0, region.rect.width * region.rect.height * 4 <= 2_000_000 else { continue }
            regions.append(region)
            if regions.count == 3 { break }
        }
        return regions
    }

    static func refine(_ lines: [OCRLine], in image: CGImage, remainingRetries: Int = 3,
                       recognize: (CGImage) throws -> [OCRLine]) throws -> [OCRLine] {
        try Task.checkCancellation()
        var result = lines
        let regions = retryRegions(lines, imageSize: CGSize(width: image.width, height: image.height))
        for group in regions.prefix(remainingRetries) {
            try Task.checkCancellation()
            let region = group.rect
            // CGImage cropping uses top-left pixels; OCR boxes use bottom-left pixels.
            let cropRect = CGRect(x: region.minX, y: CGFloat(image.height) - region.maxY, width: region.width, height: region.height)
            guard let crop = image.cropping(to: cropRect) else { continue }
            let enhanced = CIImage(cgImage: crop)
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.2])
                .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 2, kCIInputAspectRatioKey: 1])
            guard let input = enhancementContext.createCGImage(enhanced, from: CGRect(x: 0, y: 0, width: region.width * 2, height: region.height * 2)) else { continue }
            do {
                let candidates = try recognize(input).map {
                    OCRLine(text: $0.text, rect: CGRect(x: region.minX + $0.rect.minX / 2, y: region.minY + $0.rect.minY / 2,
                                                       width: $0.rect.width / 2, height: $0.rect.height / 2), confidence: $0.confidence)
                }
                try Task.checkCancellation()
                for index in group.indices {
                    let original = result[index]
                    // A confident word or neighbouring line must not replace a complete original line.
                    if let candidate = candidates.filter({ isDuplicate(original, $0) && $0.rect.width >= original.rect.width * 0.8
                        && $0.rect.width <= original.rect.width * 1.25 && $0.rect.height <= original.rect.height * 1.5 })
                        .max(by: { $0.confidence < $1.confidence }), candidate.confidence >= original.confidence + 0.1 {
                        result[index] = candidate
                    }
                }
                if group.recoversSmallText {
                    for candidate in candidates where candidate.confidence >= 0.5 && candidate.text.count >= 3
                        && candidate.rect.height >= 4 && candidate.rect.height <= 22 && candidate.rect.width >= candidate.rect.height * 2 {
                        // Recovery adds missing rows, not another fragment of a row already present.
                        let overlapsRow = result.contains {
                            let overlap = $0.rect.intersection(candidate.rect)
                            return !overlap.isNull && overlap.width > 0 && overlap.height > min($0.rect.height, candidate.rect.height) * 0.5
                        }
                        if !overlapsRow { result.append(candidate) }
                    }
                }
            } catch is CancellationError { throw CancellationError() }
            catch { /* An optional enhancement failure must not discard the original recognition. */ }
        }
        try Task.checkCancellation()
        return result
    }
    static func isDuplicate(_ a: OCRLine, _ b: OCRLine) -> Bool {
        let intersection = a.rect.intersection(b.rect)
        let area = min(a.rect.width * a.rect.height, b.rect.width * b.rect.height)
        return !intersection.isNull && area > 0 && intersection.width * intersection.height / area > 0.6
            && intersection.height > min(a.rect.height, b.rect.height) * 0.6
    }
    static func merged(_ text: String) -> String {
        text.components(separatedBy: .newlines).filter { !$0.isEmpty }.reduce("") { result, line in
            let value = line.trimmingCharacters(in: .whitespaces)
            guard !result.isEmpty else { return value }
            let latin = result.last?.isASCII == true && value.first?.isASCII == true
            return result + (latin ? " " : "") + value
        }
    }
}

private final class OCRPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" { performClose(nil); return true }
        return super.performKeyEquivalent(with: event)
    }
}

private final class OCRPreview: NSImageView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
}

final class OCRTextView: NSTextView {
    var onEscape: (() -> Void)?
    private func shortcut(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "w": window?.performClose(nil)
        case "a": selectAll(nil)
        case "c": copy(nil)
        case "v": paste(nil)
        case "x": cut(nil)
        case "z": event.modifierFlags.contains(.shift) ? undoManager?.redo() : undoManager?.undo()
        default: return false
        }
        return true
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { shortcut(event) || super.performKeyEquivalent(with: event) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() }
        else if !shortcut(event) { super.keyDown(with: event) }
    }
}

@MainActor
final class CaptureOCR: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private let image: CGImage
    private(set) var panel: NSPanel?
    private var worker: Task<[OCRLine], Error>?
    private let text = OCRTextView()
    private let status = label("正在识别文字…", size: 12, secondary: true)
    private var buttons: [NSButton] = []
    private var ready = false
    var onClose: (() -> Void)?

    init(image: CGImage) { self.image = image }
    func show(on screen: NSScreen) {
        let size = CGSize(width: min(900, screen.visibleFrame.width - 40), height: min(620, screen.visibleFrame.height - 40))
        let frame = CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2, width: size.width, height: size.height)
        let panel = OCRPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "OCR 文字识别"; panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.delegate = self
        panel.minSize = CGSize(width: 680, height: 420)
        let preview = OCRPreview(); preview.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.widthAnchor.constraint(equalToConstant: 260).isActive = true
        text.onEscape = { [weak self] in self?.close() }
        text.delegate = self; text.isRichText = false; text.font = .systemFont(ofSize: 15); text.isEditable = false
        text.textContainerInset = CGSize(width: 12, height: 12); text.allowsUndo = true
        text.isVerticallyResizable = true; text.autoresizingMask = [.width]
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.borderType = .lineBorder; scroll.documentView = text
        text.frame = CGRect(x: 0, y: 0, width: 500, height: 400)
        text.textContainer?.widthTracksTextView = true
        let body = stack([preview, scroll], vertical: false, spacing: 16)
        body.alignment = .height
        let select = ActionButton("全选") { [weak self] in self?.panel?.makeFirstResponder(self?.text); self?.text.selectAll(nil) }
        let merge = ActionButton("合并换行") { [weak self] in
            guard let self else { return }; text.string = ScreenshotOCR.merged(text.string)
        }
        let copy = ActionButton("复制文字", primary: true) { [weak self] in
            guard let self else { return }
            let range = text.selectedRange()
            let value = range.length > 0 ? (text.string as NSString).substring(with: range) : text.string
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string)
            status.stringValue = range.length > 0 ? "已复制所选文字" : "已复制全部文字"
        }
        let retry = ActionButton("重新识别") { [weak self] in self?.recognize() }
        let back = ActionButton("关闭") { [weak self] in self?.close() }
        for button in [select, merge, retry, back, copy] { button.toolTip = button.title }
        buttons = [select, merge, copy]
        let actions = stack([NSView(), select, merge, retry, back, copy], vertical: false, spacing: 8)
        let content = stack([status, body, actions], spacing: 14)
        actions.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        fill(content, in: panel.contentView!, inset: 18)
        self.panel = panel; WindowPlacement.remember(panel, key: "ocr")
        panel.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        recognize()
    }
    private func recognize() {
        worker?.cancel(); ready = false; text.undoManager?.removeAllActions()
        text.string = ""; text.isEditable = false; buttons.forEach { $0.isEnabled = false }
        status.stringValue = "正在本地识别中文和英文…"
        let image = self.image
        let job = Task.detached(priority: .userInitiated) { try ScreenshotOCR.recognize(image) }
        worker = job
        Task { @MainActor [weak self] in
            let result = await job.result
            guard let self, panel != nil, !job.isCancelled else { return }
            switch result {
            case .success(let lines):
                text.string = lines.map(\.text).joined(separator: "\n")
                ready = true; text.isEditable = true; buttons.forEach { $0.isEnabled = !lines.isEmpty }
                status.stringValue = lines.isEmpty ? "未识别到文字，可重新识别或关闭后重新截图。" : "识别到 \(lines.count) 行文字 · 可编辑，选中文字后可仅复制选中部分"
                panel?.makeFirstResponder(text)
            case .failure(let error): status.stringValue = "识别失败：\(error.localizedDescription)，可重新识别。"
            }
        }
    }
    func textDidChange(_ notification: Notification) {
        buttons.forEach { $0.isEnabled = ready && !text.string.isEmpty }
    }
    func testingState() -> [String: String] {
        guard let panel else { return [:] }
        let controls = panel.contentView?.subviews.flatMap { flatten($0) } ?? []
        return ["ocrReady": String(ready), "ocrText": text.string, "ocrStatus": status.stringValue,
                "ocrImageSize": "\(image.width)x\(image.height)",
                "ocrControls": String(data: (try? JSONSerialization.data(withJSONObject: controls)) ?? Data(), encoding: .utf8) ?? "[]"]
    }
    private func flatten(_ view: NSView) -> [[String: Any]] {
        var values: [[String: Any]] = []
        if let control = view as? NSControl, let panel {
            let rect = panel.convertToScreen(view.convert(view.bounds, to: nil))
            values.append(["title": (control as? NSButton)?.title ?? control.accessibilityLabel() ?? "", "x": rect.midX,
                           "y": (NSScreen.screens.first?.frame.maxY ?? 0) - rect.midY, "enabled": control.isEnabled])
        }
        if view === text, let panel {
            let rect = panel.convertToScreen(view.convert(view.visibleRect, to: nil))
            values.append(["title": "识别结果", "x": rect.midX, "y": (NSScreen.screens.first?.frame.maxY ?? 0) - rect.midY])
        }
        return values + view.subviews.flatMap { flatten($0) }
    }
    func windowWillClose(_ notification: Notification) { close() }
    func close() {
        guard let panel else { return }
        self.panel = nil; worker?.cancel(); worker = nil
        panel.delegate = nil; panel.orderOut(nil); panel.close()
        let callback = onClose; onClose = nil; callback?()
    }
}
