import AppKit
import ScreenCaptureKit
import ToolboxCore
import ToolboxUI
import ScreenshotSupport

final class CaptureEditor: NSView, NSTextViewDelegate {
    let display: CapturedDisplay
    var selection: CGRect = .zero {
        didSet {
            cachedPreview = nil
            if oldValue != selection { clearCompositionWindow() }
        }
    }
    var annotations: [Annotation] = [] { didSet { cachedPreview = nil } }
    var redoStack: [Annotation] = []
    private(set) var selectedAnnotation: Int? { didSet { needsLayout = true } }
    private var pendingAnnotation: Int?
    private var movingAnnotation: Annotation?
    private let stylesURL: URL?
    private var resizeHandle: Int?
    private var resizingAnnotation: Annotation?
    private var annotationResizePoint: CGPoint?
    private var editingStep: Int? { didSet { cachedPreview = nil } }
    private var originalStepText = ""
    var tool = "select"
    var mode = "region"
    var pinOnSelection = false
    var onOutput: ((CGImage, String) -> Void)?
    var onCancel: (() -> Void)?
    var onResultClosed: ((String) -> Void)?
    var onScrollStep: ((CGRect) -> Void)?
    var onHideHint: (() -> Void)?
    var onEffectsError: ((Error) -> Void)?
    let effects: CaptureEffectsState
    private let effectsBar: CaptureEffectsBar
    private var effectsButton: ActionButton!
    private var effectsVisible = false
    private let grip = CaptureToolbarGrip()
    private let hintClose = CaptureHintClose(frame: .zero)
    private var toolbarOrigin: CGPoint?
    private var dragOrigin: CGPoint?
    private var originBeforeDrag: CGPoint?
    var windowImage: CGImage? { didSet { cachedPreview = nil } }
    private var compositionWindow: SCWindow?
    private var compositionWindowImage: CGImage?
    private var windowCapture: Task<Void, Never>?
    private var pendingWindowOutput: String?
    private var candidate: SCWindow?
    private var hoverSelection = CGRect.zero
    private var choosing = false
    private var draggedSelection = false
    private var anchor = CGPoint.zero
    private var original = CGRect.zero
    private var dragKind = "new"
    private var selectionResizeEdges: [CGRectEdge] = []
    private var activeResizeEdges: [CGRectEdge] = []
    private let magnifier = CaptureMagnifier()
    private var selectionCursor = "arrow"
    private(set) var sampledColor: ScreenColor?
    private let colorFeedback = CaptureCopyFeedback()
    private var draft: Annotation? { didSet { cachedPreview = nil } }
    private var cachedPreview: (placement: CaptureCompositionPreview, image: CGImage, bounds: CGRect, scale: CGFloat)?
    private var previewFailed = false
    private var adjustingPreviewSelection = false
    private var pointerDown = CGPoint.zero
    private var rawEnd = CGPoint.zero
    private var styles: [String: AnnotationStyle] = [:]
    private let properties = ToolProperties()
    private let renderer = AnnotationRenderer()
    private var historyButtons: [String: ActionButton] = [:]
    private var textEditor: NSTextView?
    private var textSourceFrame = CGRect.zero
    private var textOrigin = CGPoint.zero
    private var textStyle = AnnotationStyle()
    var ocr: CaptureOCR?
    var translation: CaptureTranslation?
    var setSessionVisible: ((Bool) -> Void)?
    var english = false { didSet { updateTranslationContext() } }
    var translationProvider = "youdao" { didSet { updateTranslationContext() } }
    private var translationButton: ActionButton?
    var longCapture: LongCapture?
    var currentStyle: AnnotationStyle { styles[tool] ?? .defaults(for: tool) }
    var nextStep: Int { (annotations.filter { $0.tool == "step" }.map(\.number).max() ?? 0) + 1 }
    private let toolbar = NSStackView()
    private var toolButtons: [String: ActionButton] = [:]
    private let hint = Surface(Style.color(0x243956).withAlphaComponent(0.9), radius: 7)
    private let hintText = label("", size: 11)
    override var acceptsFirstResponder: Bool { true }

    init(display: CapturedDisplay, effects: CaptureEffectsState = CaptureEffectsState(), stylesURL: URL? = ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"].map { URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("annotation-styles.json") }) {
        self.display = display; self.stylesURL = stylesURL
        self.effects = effects; effectsBar = CaptureEffectsBar(state: effects)
        if let stylesURL, let data = try? Data(contentsOf: stylesURL), let saved = try? JSONDecoder().decode([String: AnnotationStyle].self, from: data) { styles = saved }
        super.init(frame: CGRect(origin: .zero, size: display.screen.frame.size))
        toolbar.orientation = .horizontal; toolbar.alignment = .centerY; toolbar.spacing = 5
        toolbar.identifier = .init("capture-toolbar")
        grip.identifier = .init("capture.toolbar-grip"); toolbar.addArrangedSubview(grip)
        grip.setAccessibilityLabel("移动工具栏")
        grip.onBegin = { [weak self] in
            guard let self else { return }; originBeforeDrag = toolbarOrigin; dragOrigin = toolbar.frame.origin
            window?.makeFirstResponder(self)
        }
        grip.onDrag = { [weak self] delta in
            guard let self, let dragOrigin else { return }
            toolbarOrigin = CGPoint(x: dragOrigin.x + delta.x, y: dragOrigin.y + delta.y)
            needsLayout = true; layoutSubtreeIfNeeded()
        }
        grip.onEnd = { [weak self] in self?.dragOrigin = nil }
        for (title, name, glyph) in [("矩形标注", "rectangle", "square"), ("椭圆标注", "ellipse", "ellipse"), ("直线标注", "line", "line"), ("箭头标注", "arrow", "arrow"), ("铅笔标注", "pencil", "pencil"), ("马赛克标注", "mosaic", "mosaic"), ("文字标注", "text", "text"), ("步骤标注", "step", "step"), ("高亮标注", "highlight", "highlight")] {
            let button = ActionButton(title, symbol: glyph) { [weak self] in
                guard let self else { return }; chooseTool(tool == name ? "select" : name)
            }
            button.iconOnly = true; button.tone = .chip; button.toolTip = title + "（再次点击返回选区）"
            toolbar.addArrangedSubview(button); toolButtons[name] = button
        }
        toolbar.addArrangedSubview(separator())
        for (title, glyph) in [("撤销", "undo"), ("重做", "redo")] {
            let button = ActionButton(title, symbol: glyph) { [weak self] in glyph == "undo" ? self?.undoAnnotation() : self?.redoAnnotation() }
            button.iconOnly = true; button.tone = .ghost; button.toolTip = title; toolbar.addArrangedSubview(button); historyButtons[glyph] = button
        }
        toolbar.addArrangedSubview(separator())
        let recognize = ActionButton("OCR 文字识别", symbol: "ocr") { [weak self] in self?.recognizeText() }
        recognize.iconOnly = true; recognize.tone = .chip; recognize.toolTip = "识别截图中的文字（O）"
        toolbar.addArrangedSubview(recognize)
        let translate = ActionButton("截图翻译", symbol: "capture-translate") { [weak self] in self?.translateSelection() }
        translate.iconOnly = true; translate.tone = .chip
        translate.toolTip = "截图翻译"; translationButton = translate
        toolbar.addArrangedSubview(translate)
        let scrolling = ActionButton("长截图", symbol: "capture-scroll") { [weak self] in self?.startLongCapture() }
        scrolling.iconOnly = true; scrolling.tone = .chip
        scrolling.toolTip = "长截图：标注前框选至少 40 × 80 点的可滚动内容"
        toolbar.addArrangedSubview(scrolling); toolButtons["scroll"] = scrolling
        for (title, action) in [("贴图", "pin"), ("保存", "save"), ("复制", "copy")] {
            if action == "save" {
                effectsButton = ActionButton("特效", symbol: "capture-effects") { [weak self] in self?.toggleEffects() }
                effectsButton.iconOnly = true; effectsButton.tone = .chip; effectsButton.identifier = .init("capture.effects")
                toolbar.addArrangedSubview(effectsButton)
            }
            let button = ActionButton(title, symbol: action == "save" ? "download" : action, primary: action == "copy") { [weak self] in self?.finish(action) }
            button.iconOnly = true; button.toolTip = action == "copy" ? "复制后关闭" : title
            if action != "copy" { button.tone = .chip }
            button.font = .systemFont(ofSize: 11, weight: .medium); toolbar.addArrangedSubview(button)
        }
        let delete = ActionButton("删除标记", symbol: "trash") { [weak self] in self?.deleteSelectedAnnotation() }
        delete.iconOnly = true; delete.tone = .standard; delete.toolTip = "删除选中的标记（Delete）"
        addSubview(delete); historyButtons["delete"] = delete
        let surface = Surface(Style.surface, border: Style.line, radius: 9); surface.autoresizingMask = [.width, .height]
        toolbar.addSubview(surface, positioned: .below, relativeTo: nil)
        toolbar.edgeInsets = NSEdgeInsets(top: 6, left: 7, bottom: 6, right: 7)
        // AppKit checks even hidden stacks before the first layout pass positions them.
        for bar in [toolbar, properties, effectsBar] {
            bar.frame.size = bar.fittingSize
            addSubview(bar)
        }
        effectsBar.isHidden = true
        effectsBar.onError = { [weak self] in self?.onEffectsError?($0) }
        properties.onChange = { [weak self] style in self?.applyStyle(style) }
        properties.isHidden = true; refreshHistory()
        hint.identifier = NSUserInterfaceItemIdentifier("capture-hint")
        hintText.textColor = .white; hintText.usesSingleLineMode = true
        hintText.maximumNumberOfLines = 1; hintText.cell?.wraps = false
        hintText.lineBreakMode = .byTruncatingTail
        hintClose.identifier = .init("capture.hide-hint")
        hintClose.closeHint = { [weak self] in self?.onHideHint?() }
        hint.addSubview(hintClose)
        hint.addSubview(hintText); addSubview(hint)
        addSubview(magnifier)
        updateTranslationContext()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func separator() -> NSView {
        let view = Surface(Style.line); view.widthAnchor.constraint(equalToConstant: 1).isActive = true; view.heightAnchor.constraint(equalToConstant: 22).isActive = true; return view
    }
    override func layout() {
        super.layout(); refreshHistory()
        toolbar.isHidden = pinOnSelection || selection.width < 2 || selection.height < 2 || choosing || !magnifier.isHidden || longCapture != nil
        properties.isHidden = toolbar.isHidden || tool == "select" || effectsVisible
        effectsBar.isHidden = toolbar.isHidden || !effectsVisible
        if let delete = historyButtons["delete"] {
            delete.isHidden = toolbar.isHidden || selectedAnnotation == nil
            if let index = selectedAnnotation, annotations.indices.contains(index) {
                let mark = annotations[index].selectionBounds.applying(sourceToView)
                delete.frame = CGRect(x: min(max(4, mark.maxX - 14), bounds.maxX - 32), y: min(max(4, mark.maxY + 4), bounds.maxY - 32), width: 28, height: 28)
            }
        }
        hintText.stringValue = selection.isEmpty || choosing
            ? (english ? "Move to pick a window / display · Click to confirm · Drag to select · Esc cancel" : "移动鼠标预选窗口 / 整屏　 ·　单击确认　 ·　拖动框选　 ·　Esc 取消")
            : (english ? "Shift square / circle · ⌘Z undo · ⇧⌘Z redo · Right-click reselect · Enter copy · Esc cancel" : "Shift 正方形 / 正圆　 ·　⌘Z 撤销　 ·　⇧⌘Z 重做　 ·　右键重选　 ·　Enter 复制　 ·　Esc 取消")
        if pinOnSelection { hintText.stringValue = english ? "Drag to pin · Click to select a window / display · Esc cancel" : "拖动框选，松手贴图　 ·　单击选取窗口 / 整屏　 ·　Esc 取消" }
        else {
            hintText.stringValue += english ? " · R copy RGB · H copy HEX" : "　 ·　R 复制 RGB　 ·　H 复制十六进制"
        }
        hintClose.isHidden = pinOnSelection
        hintClose.toolTip = english ? "Hide hints. Turn them on again in light app settings." : "关闭提示条，可在轻应用设置中重新开启"
        hintClose.setAccessibilityLabel(english ? "Hide hints" : "关闭提示条")
        hint.isHidden = longCapture != nil || !magnifier.isHidden || (!pinOnSelection && !effects.settings.showToolbarHint)
        let closeWidth: CGFloat = pinOnSelection ? 0 : 28
        let naturalWidth = ceil((hintText.stringValue as NSString).size(withAttributes: [.font: hintText.font!]).width) + 4
        let textWidth = min(naturalWidth, bounds.width - 40 - closeWidth)
        let textHeight = ceil(hintText.font!.ascender - hintText.font!.descender) + 2
        let hintSize = CGSize(width: textWidth + 24 + closeWidth, height: max(26, textHeight + 12))
        let activeProperties: NSView? = !effectsBar.isHidden ? effectsBar : (!properties.isHidden ? properties : nil)
        let propertyWidth = min(activeProperties?.fittingSize.width ?? 0, bounds.width - 16)
        let barWidth = min(toolbar.fittingSize.width, bounds.width - 16)
        let groupWidth = max(barWidth, propertyWidth, hint.isHidden ? 0 : hintSize.width)
        let below = (activeProperties == nil ? 0.0 : 56.0) + (hint.isHidden ? 0 : hintSize.height + 8)
        let outputRect = compositionPreview()?.placement.canvas ?? selection
        let center = toolbarOrigin.map { $0.x + barWidth / 2 } ?? (selection.isEmpty ? bounds.midX : outputRect.midX)
        let centerX = min(max(8 + groupWidth / 2, center), bounds.maxX - 8 - groupWidth / 2)
        let barY = min(max(8 + below, toolbarOrigin?.y ?? outputRect.minY - 60), bounds.maxY - 56)
        toolbar.frame = CGRect(x: centerX - barWidth / 2, y: barY, width: barWidth, height: 48)
        if toolbarOrigin != nil { toolbarOrigin = toolbar.frame.origin }
        activeProperties?.frame = CGRect(x: centerX - propertyWidth / 2, y: barY - 56, width: propertyWidth, height: 48)
        toolbar.subviews.first(where: { $0 is Surface })?.frame = toolbar.bounds
        let hintY = toolbar.isHidden ? 78 : (activeProperties?.frame.minY ?? barY) - hintSize.height - 8
        hint.frame = CGRect(x: centerX - hintSize.width / 2, y: hintY, width: hintSize.width, height: hintSize.height)
        hintText.frame = CGRect(x: 12, y: (hintSize.height - textHeight) / 2, width: textWidth, height: textHeight)
        hintClose.frame = CGRect(x: hintSize.width - 30, y: (hintSize.height - 22) / 2, width: 24, height: 22)
    }
    func refreshEffects() {
        cachedPreview = nil; previewFailed = false
        if effects.composeBackground { loadCompositionWindow() }
        else { pendingWindowOutput = nil }
        effectsBar.refresh(); needsLayout = true; needsDisplay = true
    }

    func compositionPreview() -> (placement: CaptureCompositionPreview, image: CGImage)? {
        guard effects.composeBackground, !pinOnSelection, longCapture == nil, !choosing,
              !adjustingPreviewSelection, !previewFailed, compositionWindow == nil || compositionWindowImage != nil, selection.width >= 2, selection.height >= 2 else { return nil }
        let scale = window?.backingScaleFactor ?? display.screen.backingScaleFactor
        if let cachedPreview, cachedPreview.bounds == bounds, cachedPreview.scale == scale {
            return (cachedPreview.placement, cachedPreview.image)
        }
        do {
            let background = try effects.backgroundForPreview()
            var marks = annotations
            if let editingStep, marks.indices.contains(editingStep) { marks[editingStep].text = "" }
            if let draft { marks.append(draft) }
            guard let source = rendered(marks: marks, composedWindow: compositionWindowImage) else { throw ScreenshotCompositionError.allocationFailed }
            let settings = effects.effectiveSettings
            let layout = try ScreenshotLayout(width: source.width, height: source.height,
                                              background: background.map { CGSize(width: $0.width, height: $0.height) }, settings: settings)
            // Leave room for the toolbar, effects row, hints and the size label even for full-display captures.
            let bottom = min(170, bounds.height / 3), top = min(38, bounds.height / 8)
            let available = CGRect(x: bounds.minX, y: bounds.minY + bottom, width: bounds.width, height: bounds.height - bottom - top)
            let placement = CaptureCompositionPreview(layout: layout, selection: selection, available: available, backingScale: scale)
            let image = try ScreenshotComposition.render(source, settings: settings, background: background,
                                                         maximumPreviewDimension: placement.maximumDimension)
            cachedPreview = (placement, image, bounds, scale)
            return (placement, image)
        } catch {
            previewFailed = true
            DispatchQueue.main.async { [weak self] in
                guard let self, previewFailed, effects.composeBackground else { return }
                onEffectsError?(error)
            }
            return nil
        }
    }

    private var visibleSubject: CGRect { compositionPreview()?.placement.subject ?? selectionOutline(selection) }
    private var sourceToView: CGAffineTransform { compositionPreview()?.placement.sourceToView ?? .identity }
    private func sourcePoint(_ point: CGPoint) -> CGPoint { point.applying(sourceToView.inverted()) }

    private func toggleEffects() {
        commitText(); properties.closeColorPicker(); effectsVisible.toggle(); effectsButton.selected = effectsVisible
        needsLayout = true; window?.makeFirstResponder(self)
    }
    override func draw(_ dirtyRect: NSRect) {
        if longCapture != nil {
            NSColor.clear.setFill(); bounds.fill(using: .copy)
            let mask = NSBezierPath(rect: bounds); mask.appendRect(selectionOutline(selection)); mask.windingRule = .evenOdd
            CaptureSelection.maskColor.setFill(); mask.fill()
            return
        }
        let image = NSImage(cgImage: display.image, size: bounds.size)
        image.draw(in: bounds)
        CaptureSelection.maskColor.setFill(); bounds.fill()
        let preview = compositionPreview()
        let captureRect = preview?.placement.subject ?? selectionOutline(selection.isEmpty ? hoverSelection : selection)
        if !captureRect.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            if let preview {
                let context = NSGraphicsContext.current!.cgContext
                Style.canvas.setFill(); preview.placement.canvas.fill()
                context.interpolationQuality = .none
                context.draw(preview.image, in: preview.placement.canvas)
                context.concatenate(preview.placement.sourceToView)
                selection.clip()
            } else {
                selectionPreviewPath(captureRect).addClip()
                image.draw(in: bounds)
                if let windowImage { NSImage(cgImage: windowImage, size: captureRect.size).draw(in: captureRect) }
                var visibleAnnotations = annotations
                if let editingStep, visibleAnnotations.indices.contains(editingStep) { visibleAnnotations[editingStep].text = "" }
                renderer.draw(visibleAnnotations + (draft.map { [$0] } ?? []), base: windowImage ?? display.image, in: windowImage == nil ? bounds : captureRect)
            }
            if let selectedAnnotation, annotations.indices.contains(selectedAnnotation) {
                if annotations[selectedAnnotation].resizeHandles.isEmpty {
                    let outline = NSBezierPath(rect: annotations[selectedAnnotation].selectionBounds)
                    Style.blue.setStroke(); outline.lineWidth = 1
                    outline.setLineDash([4, 3], count: 2, phase: 0); outline.stroke()
                }
                for point in annotations[selectedAnnotation].resizeHandles {
                    let grip = NSBezierPath(rect: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6))
                    NSColor.white.setFill(); grip.fill(); Style.blue.setStroke(); grip.lineWidth = 1; grip.stroke()
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            drawSelectionFrame(captureRect, strokeSubject: preview == nil)
            let outputRect = preview?.placement.canvas ?? captureRect
            let pixels = Geometry.pixelRect(selection.isEmpty ? hoverSelection : selection, points: bounds.size, pixels: CGSize(width: display.image.width, height: display.image.height))
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            let size = preview?.placement.outputSize ?? pixels.size
            let text = NSAttributedString(string: "\(Int(size.width)) × \(Int(size.height)) px", attributes: [.font: font, .foregroundColor: pinOnSelection ? Style.secondary : NSColor.black])
            let sample = pinOnSelection ? nil : sampledColor
            let details = sample.map { color in
                [color.rgb, color.hex, "R/H"].map { NSAttributedString(string: $0, attributes: [.font: font, .foregroundColor: NSColor.black]) }
            } ?? []
            let gap: CGFloat = 12, swatchSize: CGFloat = 16
            let detailWidth = details.isEmpty ? 0 : gap * 5 + swatchSize + 1 + details.reduce(CGFloat.zero) { $0 + ceil($1.size().width) }
            let width = min(bounds.width, ceil(text.size().width) + detailWidth + 20)
            let rect = CGRect(x: max(bounds.minX, min(outputRect.minX, bounds.maxX - width)), y: max(bounds.minY, min(outputRect.maxY + 4, bounds.maxY - 30)), width: width, height: 30)
            NSColor.white.setFill(); NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            NSGraphicsContext.saveGraphicsState(); rect.clip()
            text.draw(at: CGPoint(x: rect.minX + 10, y: rect.midY - text.size().height / 2))
            if let sample {
                var x = rect.minX + 10 + ceil(text.size().width) + gap
                let swatch = CGRect(x: x, y: rect.midY - swatchSize / 2, width: swatchSize, height: swatchSize)
                NSColor(srgbRed: CGFloat(sample.red) / 255, green: CGFloat(sample.green) / 255, blue: CGFloat(sample.blue) / 255, alpha: 1).setFill()
                NSBezierPath(roundedRect: swatch, xRadius: 2, yRadius: 2).fill()
                Style.color(0xD1D1D1).setStroke()
                let border = NSBezierPath(roundedRect: swatch.insetBy(dx: 0.5, dy: 0.5), xRadius: 1.5, yRadius: 1.5)
                border.lineWidth = 1; border.stroke()
                x += swatchSize + gap
                for (index, detail) in details.enumerated() {
                    if index == 2 {
                        Style.color(0xE8E8E8).setFill()
                        CGRect(x: x, y: rect.midY - 8, width: 1, height: 16).fill()
                        x += 1 + gap
                    }
                    detail.draw(at: CGPoint(x: x, y: rect.midY - detail.size().height / 2))
                    x += ceil(detail.size().width) + gap
                }
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    private func drawSelectionFrame(_ rect: CGRect, strokeSubject: Bool) {
        let scale = window?.backingScaleFactor ?? display.screen.backingScaleFactor
        let pixel = 1 / scale
        func aligned(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }

        // Put the stroke inside the crop so even a full-display selection has four visible edges.
        let frame = CGRect(x: aligned(rect.minX), y: aligned(rect.minY),
                           width: aligned(rect.maxX) - aligned(rect.minX), height: aligned(rect.maxY) - aligned(rect.minY))
        let stroke = frame.insetBy(dx: pixel / 2, dy: pixel / 2)
        let accent = Style.accent.withAlphaComponent(0.8)
        let guides = NSBezierPath()
        for edge in activeResizeEdges {
            switch edge {
            case .minXEdge, .maxXEdge:
                let x = edge == .minXEdge ? stroke.minX : stroke.maxX
                guides.move(to: CGPoint(x: x, y: bounds.minY)); guides.line(to: CGPoint(x: x, y: bounds.maxY))
            case .minYEdge, .maxYEdge:
                let y = edge == .minYEdge ? stroke.minY : stroke.maxY
                guides.move(to: CGPoint(x: bounds.minX, y: y)); guides.line(to: CGPoint(x: bounds.maxX, y: y))
            }
        }
        Style.accent.withAlphaComponent(0.4).setStroke(); guides.lineWidth = pixel; guides.stroke()
        if strokeSubject {
            let border = NSBezierPath(rect: stroke)
            accent.setStroke(); border.lineWidth = pixel; border.stroke()
        }

        guard !selection.isEmpty, !choosing else { return }
        for (point, _) in CaptureSelection.handles(in: frame) {
            let square = CGRect(x: aligned(point.x - 3), y: aligned(point.y - 3), width: 6, height: 6)
            NSColor.white.setFill(); square.fill()
            let handle = NSBezierPath(rect: square.insetBy(dx: pixel / 2, dy: pixel / 2))
            accent.setStroke(); handle.lineWidth = pixel; handle.stroke()
        }
    }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateSelectionCursor(at: point)
        guard longCapture == nil, ocr == nil, translation == nil else { return }
        window?.makeKey()
        if textEditor == nil, !(window?.firstResponder is NSTextView) { window?.makeFirstResponder(self) }
        updateHover(at: point)
    }
    override func cursorUpdate(with event: NSEvent) { updateSelectionCursor(at: convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        setCursor(.arrow, name: "arrow")
        guard selection.isEmpty, !choosing else { return }
        candidate = nil; hoverSelection = .zero; needsDisplay = true
    }
    private func setCursor(_ cursor: NSCursor, name: String) { selectionCursor = name; cursor.set() }
    private func updateSelectionCursor(at point: CGPoint) {
        guard longCapture == nil, ocr == nil, translation == nil else { setCursor(.arrow, name: "arrow"); return }
        if let (cursor, name) = CaptureSelection.cursor(for: activeResizeEdges.isEmpty ? selectionResizeEdges : activeResizeEdges) { setCursor(cursor, name: name); return }
        guard bounds.contains(point) else { setCursor(.arrow, name: "arrow"); return }
        if let hit = hitTest(convert(point, to: superview)), hit !== self {
            if hit === grip { setCursor(dragOrigin == nil ? .openHand : .closedHand, name: "toolbar"); return }
            setCursor(hit is NSTextView ? .iBeam : .arrow, name: hit is NSTextView ? "text" : "arrow"); return
        }
        let transform = sourceToView
        if let index = selectedAnnotation, annotations.indices.contains(index),
           annotations[index].resizeHandles.map({ $0.applying(transform) }).contains(where: { hypot($0.x - point.x, $0.y - point.y) <= 8 }) {
            let annotation = annotations[index]
            let cursor = ["rectangle", "ellipse"].contains(annotation.tool)
                ? CaptureSelection.cursor(for: CaptureSelection.edges(at: point, in: annotation.rect.applying(transform)))?.0 : nil
            setCursor(cursor ?? .crosshair, name: "annotation"); return
        }
        let subject = visibleSubject
        if let (cursor, name) = CaptureSelection.cursor(for: CaptureSelection.edges(at: point, in: subject)) { setCursor(cursor, name: name); return }
        let canMove = tool == "select" && subject.contains(point)
        setCursor(canMove ? .openHand : .crosshair, name: canMove ? "move" : "crosshair")
    }
    private func clearRangeFeedback() {
        adjustingPreviewSelection = false
        magnifier.isHidden = true; selectionResizeEdges.removeAll(); activeResizeEdges.removeAll()
        setCursor(.arrow, name: "arrow"); needsLayout = true; needsDisplay = true
    }
    private func showMagnifier(at point: CGPoint, edges: [CGRectEdge]) {
        magnifier.show(image: display.image, selection: selection, point: point, edges: edges, in: bounds)
    }
    private func selectionOutline(_ rect: CGRect) -> CGRect {
        CaptureSelection.outline(rect, points: bounds.size, pixels: CGSize(width: display.image.width, height: display.image.height))
    }
    func updateSample(at point: CGPoint) {
        guard bounds.contains(point), !pinOnSelection else { return }
        let color = CapturePixelColor.sample(display.image, at: point, in: bounds.size)
        if color != sampledColor { sampledColor = color; needsDisplay = true; needsLayout = true }
    }
    func selectionPreviewPath(_ rect: CGRect) -> NSBezierPath {
        let radius = CGFloat(pinOnSelection ? 0 : effects.effectiveSettings.cornerRadius)
        let sx = CGFloat(display.image.width) / bounds.width, sy = CGFloat(display.image.height) / bounds.height
        let pixels = min(max(0, radius), min(rect.width * sx, rect.height * sy) / 2)
        return NSBezierPath(roundedRect: rect, xRadius: pixels / sx, yRadius: pixels / sy)
    }
    func updateHover(at point: CGPoint) {
        updateSample(at: compositionPreview()?.placement.subject.contains(point) == true ? sourcePoint(point) : point)
        guard selection.isEmpty, !choosing, bounds.contains(point) else { return }
        let global = CGPoint(x: display.screen.frame.minX + point.x, y: display.screen.frame.minY + point.y)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        candidate = display.windows.first { Geometry.appKitRect($0.frame, mainHeight: mainHeight).contains(global) }
        hoverSelection = candidate.map {
            Geometry.appKitRect($0.frame, mainHeight: mainHeight)
                .offsetBy(dx: -display.screen.frame.minX, dy: -display.screen.frame.minY).intersection(bounds)
        } ?? bounds
        needsDisplay = true; needsLayout = true
    }
    private func confirmHover() {
        guard !hoverSelection.isEmpty else { return }
        selection = hoverSelection
        mode = selection == bounds ? "display" : "window"
        if !pinOnSelection, let candidate {
            compositionWindow = candidate
            if effects.composeBackground { loadCompositionWindow() }
        }
        refreshHistory(); needsDisplay = true; needsLayout = true
    }
    private func clearCompositionWindow() {
        windowCapture?.cancel(); windowCapture = nil
        compositionWindow = nil; compositionWindowImage = nil; pendingWindowOutput = nil
    }

    private func loadCompositionWindow() {
        guard let target = compositionWindow, windowCapture == nil, compositionWindowImage == nil else { return }
        // The frozen display has wallpaper baked into window corners. Only window composition
        // needs an isolated image; keep the selected portion when the window spans displays.
        let frame = Geometry.appKitRect(target.frame, mainHeight: NSScreen.screens.first?.frame.height ?? 0)
        let local = selection.offsetBy(dx: display.screen.frame.minX - frame.minX, dy: display.screen.frame.minY - frame.minY)
        windowCapture = Task { @MainActor [weak self] in
            do {
                let image = try await CaptureBackend.window(target)
                guard !Task.isCancelled, let self else { return }
                let pixels = Geometry.pixelRect(local, points: frame.size, pixels: CGSize(width: image.width, height: image.height))
                guard let visible = image.cropping(to: pixels) else { throw ScreenshotCompositionError.allocationFailed }
                compositionWindowImage = visible; windowCapture = nil
                cachedPreview = nil; needsDisplay = true; needsLayout = true
                if let action = pendingWindowOutput {
                    pendingWindowOutput = nil
                    finish(action)
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                windowCapture = nil; pendingWindowOutput = nil
                if effects.composeBackground { onEffectsError?(error) }
            }
        }
    }
    override func rightMouseDown(with event: NSEvent) {
        guard longCapture == nil, ocr == nil, translation == nil else { return }
        commitText(); properties.closeColorPicker(); chooseTool("select")
        selection = .zero; windowImage = nil; renderer.reset()
        annotations.removeAll(); redoStack.removeAll(); choosing = false; draggedSelection = false
        mode = "region"; refreshHistory()
        updateHover(at: convert(event.locationInWindow, from: nil))
        updateSelectionCursor(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseDown(with event: NSEvent) {
        guard longCapture == nil, ocr == nil, translation == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        let startsAnotherText = editingStep == nil && textEditor.map { point.x >= $0.frame.maxX && point.y >= $0.frame.minY && point.y <= $0.frame.maxY } == true
        commitText(); window?.makeFirstResponder(self)
        pointerDown = point; anchor = sourcePoint(point); original = selection
        updateSample(at: anchor)
        clearRangeFeedback()
        if startsAnotherText, selection.contains(anchor) {
            selectedAnnotation = nil; beginText(at: anchor); return
        }
        if selection.isEmpty {
            updateHover(at: anchor); choosing = true; draggedSelection = false; dragKind = "new"
            return
        }
        if let index = selectedAnnotation {
            let transform = sourceToView
            let distances = annotations[index].resizeHandles.map { handle in
                let visible = handle.applying(transform)
                return hypot(visible.x - point.x, visible.y - point.y)
            }
            if let handle = distances.indices.min(by: { distances[$0] < distances[$1] }), distances[handle] <= 8 {
                resizeHandle = handle; resizingAnnotation = annotations[index]; return
            }
        }
        selectionResizeEdges = CaptureSelection.edges(at: point, in: visibleSubject)
        if !selectionResizeEdges.isEmpty { updateSelectionCursor(at: point); return }
        pendingAnnotation = selection.contains(anchor) ? annotations.indices.reversed().first { annotations[$0].contains(anchor) } : nil
        if pendingAnnotation != nil { return }
        selectedAnnotation = nil; needsDisplay = true
        guard tool == "select" else { beginAnnotation(); return }
        dragKind = selection.contains(anchor) ? "move" : "new"
        if dragKind == "new" {
            anchor = point
            mode = "region"; windowImage = nil; renderer.reset(); selection = .zero
            annotations.removeAll(); redoStack.removeAll(); updateHover(at: anchor)
            choosing = true; draggedSelection = false; refreshHistory()
        }
    }
    override func mouseDragged(with event: NSEvent) {
        guard longCapture == nil, ocr == nil, translation == nil else { return }
        let pointer = convert(event.locationInWindow, from: nil)
        let movingRange = tool == "select" && dragKind == "move" && pendingAnnotation == nil && movingAnnotation == nil && resizingAnnotation == nil
        if !adjustingPreviewSelection, !selectionResizeEdges.isEmpty || movingRange, compositionPreview() != nil {
            adjustingPreviewSelection = true
        }
        let p = adjustingPreviewSelection ? CGPoint(x: anchor.x + pointer.x - pointerDown.x, y: anchor.y + pointer.y - pointerDown.y) : sourcePoint(pointer)
        updateSample(at: p)
        let end = CGPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height))
        if !selectionResizeEdges.isEmpty {
            var low = original.origin, high = CGPoint(x: original.maxX, y: original.maxY)
            for edge in selectionResizeEdges {
                switch edge {
                case .minXEdge: low.x = min(max(0, original.minX + p.x - anchor.x), bounds.width)
                case .maxXEdge: high.x = min(max(0, original.maxX + p.x - anchor.x), bounds.width)
                case .minYEdge: low.y = min(max(0, original.minY + p.y - anchor.y), bounds.height)
                case .maxYEdge: high.y = min(max(0, original.maxY + p.y - anchor.y), bounds.height)
                }
            }
            let rect = CGRect(x: min(low.x, high.x), y: min(low.y, high.y), width: abs(high.x - low.x), height: abs(high.y - low.y))
            if rect.width >= 2, rect.height >= 2 { selection = rect }
            activeResizeEdges = selectionResizeEdges.map { edge in
                switch edge {
                case .minXEdge: return low.x > high.x ? .maxXEdge : .minXEdge
                case .maxXEdge: return low.x > high.x ? .minXEdge : .maxXEdge
                case .minYEdge: return low.y > high.y ? .maxYEdge : .minYEdge
                case .maxYEdge: return low.y > high.y ? .minYEdge : .maxYEdge
                }
            }
            showMagnifier(at: end, edges: activeResizeEdges); updateSelectionCursor(at: end)
            needsDisplay = true; needsLayout = true; return
        }
        if updateAnnotationResize(at: p, shift: event.modifierFlags.contains(.shift)) { return }
        if choosing {
            guard draggedSelection || hypot(end.x - anchor.x, end.y - anchor.y) >= 3 else { return }
            draggedSelection = true; mode = "region"
        }
        if pendingAnnotation != nil {
            guard hypot(end.x - anchor.x, end.y - anchor.y) >= 3 else { return }
            if let index = pendingAnnotation, (selectedAnnotation == index || tool == "select") {
                let saved = annotations[index]
                selectAnnotation(index); movingAnnotation = saved
            } else {
                pendingAnnotation = nil; selectedAnnotation = nil
                beginAnnotation()
            }
        }
        if let saved = movingAnnotation, let index = selectedAnnotation {
            let bounds = saved.selectionBounds
            let dx = min(max(end.x - anchor.x, selection.minX - bounds.minX), selection.maxX - bounds.maxX)
            let dy = min(max(end.y - anchor.y, selection.minY - bounds.minY), selection.maxY - bounds.maxY)
            annotations[index] = saved; annotations[index].move(dx: dx, dy: dy)
            redoStack.removeAll(); needsDisplay = true; needsLayout = true; return
        }
        if draft != nil {
            rawEnd = end; updateDraft(shift: event.modifierFlags.contains(.shift))
            if tool == "pencil" || tool == "mosaic" {
                let point = Annotation.endpoint(from: anchor, to: end, square: false, in: selection)
                draft?.points.append(point)
            }
        }
        else if tool == "select" {
            if dragKind == "move" {
                let dx = min(max(end.x - anchor.x, -original.minX), bounds.width - original.maxX)
                let dy = min(max(end.y - anchor.y, -original.minY), bounds.height - original.maxY)
                selection = original.offsetBy(dx: dx, dy: dy)
                setCursor(.closedHand, name: "moving")
            } else {
                let a = anchor
                selection = CGRect(x: min(a.x, end.x), y: min(a.y, end.y), width: abs(end.x - a.x), height: abs(end.y - a.y))
                showMagnifier(at: end, edges: [end.x < a.x ? .minXEdge : .maxXEdge, end.y < a.y ? .minYEdge : .maxYEdge])
                setCursor(.crosshair, name: "crosshair")
            }
        }
        needsDisplay = true; needsLayout = true
    }
    override func mouseUp(with event: NSEvent) {
        guard longCapture == nil, ocr == nil, translation == nil else { return }
        defer {
            adjustingPreviewSelection = false
            magnifier.isHidden = true; needsLayout = true; needsDisplay = true
            if pinOnSelection { setCursor(.arrow, name: "arrow") }
            else { updateSelectionCursor(at: convert(event.locationInWindow, from: nil)) }
        }
        if !selectionResizeEdges.isEmpty { clearRangeFeedback(); refreshHistory(); return }
        if choosing {
            choosing = false
            if !draggedSelection { confirmHover() }
            else if selection.width < 2 || selection.height < 2 {
                selection = .zero; updateHover(at: convert(event.locationInWindow, from: nil))
            }
            refreshHistory(); needsDisplay = true; needsLayout = true
            if pinOnSelection, selection.width >= 2, selection.height >= 2 { finish("pin") }
            return
        }
        if resizingAnnotation != nil {
            resizingAnnotation = nil; resizeHandle = nil; annotationResizePoint = nil; refreshHistory(); return
        }
        if movingAnnotation != nil { movingAnnotation = nil; refreshHistory(); return }
        if let pendingAnnotation {
            self.pendingAnnotation = nil; selectAnnotation(pendingAnnotation)
            if event.clickCount == 2, annotations[pendingAnnotation].tool == "step" { beginStepText(pendingAnnotation) }
            return
        }
        if draft != nil {
            rawEnd = sourcePoint(convert(event.locationInWindow, from: nil)); updateDraft(shift: event.modifierFlags.contains(.shift))
            if let draft, ["pencil", "mosaic"].contains(tool) || hypot(draft.end.x - draft.start.x, draft.end.y - draft.start.y) >= 1 { append(draft) }
            self.draft = nil
        }; needsDisplay = true
    }
    private func beginAnnotation() {
        guard selection.contains(anchor) else { return }
        if tool == "text" { beginText(at: anchor) }
        else if tool == "step" {
            append(Annotation(tool: tool, start: anchor, end: anchor, style: currentStyle, number: nextStep))
            beginStepText(annotations.count - 1)
        }
        else { draft = Annotation(tool: tool, start: anchor, end: anchor, style: currentStyle, points: [anchor]); rawEnd = anchor }
    }
    func append(_ annotation: Annotation) {
        annotations.append(annotation); redoStack.removeAll(); selectAnnotation(annotations.count - 1); refreshHistory()
    }
    private func selectAnnotation(_ index: Int) {
        guard annotations.indices.contains(index) else { return }
        let annotation = annotations[index]
        styles[annotation.tool] = annotation.style
        chooseTool(annotation.tool); selectedAnnotation = index
        refreshHistory()
    }
    private func applyStyle(_ style: AnnotationStyle) {
        styles[tool] = style; draft?.style = style
        if let stylesURL, let data = try? JSONEncoder().encode(styles) {
            try? FileManager.default.createDirectory(at: stylesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: stylesURL, options: .atomic)
        }
        if textEditor != nil { textStyle = style; applyTextStyle(); resizeText() }
        if let selectedAnnotation, annotations.indices.contains(selectedAnnotation), annotations[selectedAnnotation].tool == tool {
            annotations[selectedAnnotation].style = style
            if tool == "text" {
                let annotation = annotations[selectedAnnotation], rect = annotation.rect
                let height = (annotation.text as NSString).boundingRect(with: CGSize(width: rect.width, height: 10000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: style.textAttributes).height
                annotations[selectedAnnotation].start = CGPoint(x: rect.minX, y: max(selection.minY, rect.maxY - ceil(height) - 6))
                annotations[selectedAnnotation].end = CGPoint(x: rect.maxX, y: rect.maxY)
            }
            redoStack.removeAll()
        }
        if tool == "highlight" {
            // Highlight regions share one dimming layer; shape changes still affect only the selected region.
            for index in annotations.indices where annotations[index].tool == "highlight" { annotations[index].style.opacity = style.opacity }
            for index in redoStack.indices where redoStack[index].tool == "highlight" { redoStack[index].style.opacity = style.opacity }
        }
        if editingStep != nil { resizeText() }
        refreshHistory(); needsDisplay = true; needsLayout = true
    }
    func chooseTool(_ name: String) {
        clearRangeFeedback()
        commitText(); effectsVisible = false; effectsButton.selected = false
        tool = name; draft = nil; selectedAnnotation = nil; pendingAnnotation = nil
        toolButtons.forEach { $0.value.state = .off; $0.value.selected = $0.key == name }
        properties.configure(tool: name, style: currentStyle)
        needsLayout = true; needsDisplay = true; window?.makeFirstResponder(self)
        if let window, window.isKeyWindow { updateSelectionCursor(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
    }
    func deleteSelectedAnnotation() {
        guard let index = selectedAnnotation, annotations.indices.contains(index) else { return }
        commitText()
        annotations.remove(at: index); selectedAnnotation = nil; pendingAnnotation = nil; movingAnnotation = nil
        redoStack.removeAll(); refreshHistory(); needsDisplay = true; window?.makeFirstResponder(self)
    }
    private func updateDraft(shift: Bool) {
        draft?.end = Annotation.endpoint(from: anchor, to: rawEnd, square: shift && ["rectangle", "ellipse", "highlight"].contains(tool), in: selection)
    }
    @discardableResult
    private func updateAnnotationResize(at point: CGPoint, shift: Bool) -> Bool {
        guard let saved = resizingAnnotation, let handle = resizeHandle, let index = selectedAnnotation else { return false }
        annotationResizePoint = point
        annotations[index] = saved.resized(handle: handle, to: point, in: selection, preserveAspectRatio: shift)
        redoStack.removeAll(); needsDisplay = true; needsLayout = true
        return true
    }
    override func flagsChanged(with event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        if let point = annotationResizePoint { updateAnnotationResize(at: point, shift: shift) }
        else if draft != nil { updateDraft(shift: shift); needsDisplay = true }
    }
    private func refreshHistory() {
        historyButtons["delete"]?.isEnabled = selectedAnnotation != nil
        historyButtons["undo"]?.isEnabled = !annotations.isEmpty
        historyButtons["redo"]?.isEnabled = !redoStack.isEmpty
        toolButtons["scroll"]?.isEnabled = annotations.isEmpty && windowImage == nil && selection.width >= 40 && selection.height >= 80
    }
    func selectWindow(_ window: SCWindow) async throws {
        let rect = Geometry.appKitRect(window.frame, mainHeight: NSScreen.screens.first?.frame.height ?? 0)
            .offsetBy(dx: -display.screen.frame.minX, dy: -display.screen.frame.minY)
        // Cross-display windows need a separate composition policy; avoid distorting a partial frame.
        guard bounds.contains(rect) else { throw NSError(domain: "Screenshot", code: 1, userInfo: [NSLocalizedDescriptionKey: "当前原型仅捕获完全位于单个显示器的窗口，请先将窗口移入当前显示器。"] ) }
        windowImage = try await CaptureBackend.window(window)
        renderer.reset(); selection = rect; annotations.removeAll(); redoStack.removeAll(); selectedAnnotation = nil; pendingAnnotation = nil; refreshHistory(); needsDisplay = true; needsLayout = true
    }
    func undoAnnotation() { commitText(); if let last = annotations.popLast() { redoStack.append(last); selectedAnnotation = nil; pendingAnnotation = nil; refreshHistory(); needsDisplay = true }; window?.makeFirstResponder(self) }
    func redoAnnotation() { commitText(); if let last = redoStack.popLast() { annotations.append(last); selectAnnotation(annotations.count - 1); refreshHistory(); needsDisplay = true }; window?.makeFirstResponder(self) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if textEditor == nil, !(window?.firstResponder is NSTextView), event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "z" {
            event.modifierFlags.contains(.shift) ? redoAnnotation() : undoAnnotation()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if dragOrigin != nil { toolbarOrigin = originBeforeDrag; dragOrigin = nil; grip.cancel(); needsLayout = true }
            else if effectsVisible { toggleEffects() }
            else if !selectionResizeEdges.isEmpty { selection = original; clearRangeFeedback(); needsDisplay = true }
            else { clearRangeFeedback(); onCancel?() }
        }
        else if [51, 117].contains(event.keyCode) { deleteSelectedAnnotation() }
        else if event.keyCode == 36 { finish(pinOnSelection ? "pin" : "copy") }
        else if pinOnSelection { super.keyDown(with: event) }
        else if textEditor == nil, !(window?.firstResponder is NSTextView),
                event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                let key = event.charactersIgnoringModifiers?.lowercased(), ["r", "h"].contains(key), let sampledColor {
            let value = key == "r" ? sampledColor.rgb : sampledColor.hex
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(value, forType: .string) {
                if let window {
                    colorFeedback.show(value, english: english, relativeTo: window,
                                       centeredIn: convert(selection.isEmpty ? bounds : selection, to: nil))
                }
            }
        }
        else if event.modifierFlags.intersection([.command, .control, .option]).isEmpty, event.charactersIgnoringModifiers?.lowercased() == "o" { recognizeText() }
        else if event.modifierFlags.intersection([.command, .control, .option]).isEmpty, event.charactersIgnoringModifiers?.lowercased() == "s" { startLongCapture() }
        else if event.modifierFlags.intersection([.command, .control, .option]).isEmpty, event.charactersIgnoringModifiers == "9" { chooseTool("highlight") }
        else if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "z" {
            event.modifierFlags.contains(.shift) ? redoAnnotation() : undoAnnotation()
        } else { super.keyDown(with: event) }
    }
    private func beginStepText(_ index: Int) {
        let mark = annotations[index]
        editingStep = index; originalStepText = mark.text; textStyle = mark.style
        let editor = NSTextView(frame: mark.stepTextRect)
        editor.isRichText = false; editor.drawsBackground = false
        editor.textContainerInset = .zero; editor.textContainer?.lineFragmentPadding = 0
        editor.isVerticallyResizable = false; editor.isHorizontallyResizable = false
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = CGSize(width: .greatestFiniteMagnitude, height: mark.stepDiameter)
        editor.delegate = self; editor.allowsUndo = true; editor.string = mark.text
        editor.insertionPointColor = mark.style.color
        editor.toolTip = "输入步骤说明，回车确认；双击步骤重新编辑"
        textEditor = editor; addSubview(editor); applyTextStyle(); resizeText()
        window?.makeFirstResponder(editor); editor.setSelectedRange(NSRange(location: (mark.text as NSString).length, length: 0))
    }
    private func beginText(at point: CGPoint) {
        textOrigin = point; textStyle = currentStyle
        let editor = NSTextView(frame: CGRect(x: point.x, y: point.y - 32, width: max(24, selection.maxX - point.x), height: 32))
        editor.isRichText = true; editor.importsGraphics = false; editor.font = textStyle.font; editor.textColor = textStyle.color
        editor.drawsBackground = false; editor.backgroundColor = .clear
        editor.textContainerInset = .zero; editor.textContainer?.lineFragmentPadding = 0
        editor.isVerticallyResizable = false; editor.isHorizontallyResizable = false
        editor.delegate = self; editor.allowsUndo = true
        editor.toolTip = "输入文字，点击其他位置或 ⌘Enter 确认；Esc 取消文字"
        addSubview(editor); textEditor = editor; applyTextStyle(); resizeText(); window?.makeFirstResponder(editor)
    }
    private func applyTextStyle() {
        guard let textEditor else { return }
        textEditor.typingAttributes = textStyle.textAttributes
        textEditor.textStorage?.setAttributes(textStyle.textAttributes, range: NSRange(location: 0, length: (textEditor.string as NSString).length))
        textEditor.alphaValue = textStyle.opacity
        textEditor.insertionPointColor = textStyle.color
    }
    func textDidChange(_ notification: Notification) {
        applyTextStyle()
        if let editingStep, let textEditor { annotations[editingStep].text = textEditor.string; needsDisplay = true; needsLayout = true }
        resizeText()
    }
    private func resizeText() {
        guard let textEditor else { return }
        func setFrame(_ rect: CGRect) {
            textSourceFrame = rect
            textEditor.frame = rect.applying(sourceToView)
            textEditor.bounds.size = rect.size
        }
        if let editingStep {
            let mark = annotations[editingStep], rect = mark.stepTextRect
            setFrame(CGRect(x: rect.minX, y: rect.minY, width: max(24, selection.maxX - rect.minX), height: rect.height))
            return
        }
        guard let container = textEditor.textContainer, let layout = textEditor.layoutManager else { return }
        let available = max(1, selection.maxX - textOrigin.x)
        container.widthTracksTextView = false; container.heightTracksTextView = false
        container.containerSize = CGSize(width: available, height: 10000)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let width = min(available, max(2, ceil(used.maxX) + 2))
        let height = max(used.maxY, layout.extraLineFragmentTextContainer === container ? layout.extraLineFragmentRect.maxY : 0)
        let h = min(max(32, ceil(height) + 6), max(1, textOrigin.y - selection.minY))
        setFrame(CGRect(x: textOrigin.x, y: textOrigin.y - h, width: width, height: h))
    }
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if let editingStep { annotations[editingStep].text = originalStepText }
            editingStep = nil; textView.removeFromSuperview(); textEditor = nil; needsDisplay = true
            window?.makeFirstResponder(self); return true
        }
        if editingStep != nil, commandSelector == #selector(NSResponder.insertNewline(_:)) { commitText(); return true }
        if commandSelector == #selector(NSResponder.insertNewline(_:)), NSApp.currentEvent?.modifierFlags.contains(.command) == true { commitText(); return true }
        return false
    }
    func commitText() {
        guard let editor = textEditor else { return }
        let value = editor.string; let rect = textSourceFrame
        if let index = editingStep {
            annotations[index].text = value; editingStep = nil
            editor.removeFromSuperview(); textEditor = nil; window?.makeFirstResponder(self)
            redoStack.removeAll(); refreshHistory(); needsDisplay = true; needsLayout = true; return
        }
        editor.removeFromSuperview(); textEditor = nil; window?.makeFirstResponder(self)
        if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            append(Annotation(tool: "text", start: rect.origin, end: CGPoint(x: rect.maxX, y: rect.maxY), text: value, style: textStyle))
        }
    }
    func startLongCapture() {
        commitText()
        guard longCapture == nil, windowImage == nil, annotations.isEmpty, selection.width >= 40, selection.height >= 80 else { return }
        chooseTool("select")
        longCapture = LongCapture(editor: self)
        window?.isOpaque = false; window?.backgroundColor = .clear; window?.ignoresMouseEvents = true
        needsLayout = true; needsDisplay = true; displayIfNeeded()
        longCapture?.start()
    }
    func recognizeText(_ image: CGImage? = nil) {
        commitText(); properties.closeColorPicker()
        guard ocr == nil, translation == nil, let image = image ?? rendered() else { return }
        clearRangeFeedback()
        let recognizer = CaptureOCR(image: image)
        ocr = recognizer
        recognizer.onClose = { [weak self] in
            guard let self else { return }; ocr = nil; onResultClosed?("ocr")
        }
        stopLongCapture(); setSessionVisible?(false)
        recognizer.show(on: display.screen)
    }
    private func updateTranslationContext() {
        effectsBar.english = english
        effectsButton.title = english ? "Effects" : "特效"
        effectsButton.setAccessibilityLabel(effectsButton.title)
        effectsButton.toolTip = english ? "Preview effects for saved and copied captures" : "预览保存和复制截图时使用的特效"
        grip.toolTip = english ? "Drag toolbar" : "拖动工具栏"
        grip.setAccessibilityLabel(grip.toolTip)
        translationButton?.title = english ? "Translate" : "截图翻译"
        translationButton?.setAccessibilityLabel(english ? "Translate capture" : "截图翻译")
        translationButton?.toolTip = english ? "Translate capture" : "截图翻译"
        translation?.updateContext(english: english, provider: translationProvider)
        longCapture?.updateContext()
        needsLayout = true
    }
    func translateSelection(_ image: CGImage? = nil) {
        guard !pinOnSelection, ocr == nil, translation == nil else { return }
        commitText(); properties.closeColorPicker()
        if image == nil, let longCapture { longCapture.finish("translate"); return }
        guard let image = image ?? rendered() else { return }
        clearRangeFeedback()
        let result = CaptureTranslation(image: image, provider: translationProvider, english: english)
        translation = result
        result.onClose = { [weak self] in
            guard let self else { return }; translation = nil; onResultClosed?("translate")
        }
        stopLongCapture(); setSessionVisible?(false); result.show(on: display.screen)
    }
    func setCaptureVisible(_ visible: Bool) {
        if !visible { clearRangeFeedback(); colorFeedback.hide() }
        longCapture?.setControlsVisible(visible)
        if visible, longCapture == nil { window?.makeKey(); window?.makeFirstResponder(self) }
    }
    func closeAuxiliaryPanels() {
        clearCompositionWindow()
        colorFeedback.hide()
        clearRangeFeedback()
        translation?.onClose = nil; translation?.close(); translation = nil
        ocr?.onClose = nil; ocr?.close(); ocr = nil; stopLongCapture()
    }
    func stopLongCapture() {
        properties.closeColorPicker()
        longCapture?.close(); longCapture = nil
        window?.ignoresMouseEvents = false; window?.isOpaque = true; window?.backgroundColor = .black
        needsLayout = true; needsDisplay = true
    }
    func rendered() -> CGImage? { rendered(marks: annotations) }
    private func rendered(marks: [Annotation], composedWindow: CGImage? = nil) -> CGImage? {
        guard selection.width >= 2, selection.height >= 2 else { return nil }
        let pixels = Geometry.pixelRect(selection, points: bounds.size, pixels: CGSize(width: display.image.width, height: display.image.height))
        let windowSource = composedWindow ?? windowImage
        guard let base = windowSource ?? display.image.cropping(to: pixels) else { return nil }
        if marks.isEmpty { return base }
        guard let context = ScreenshotComposition.bitmapContext(for: base, width: base.width, height: base.height) else { return nil }
        context.interpolationQuality = .none
        context.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        context.scaleBy(x: CGFloat(base.width) / selection.width, y: CGFloat(base.height) / selection.height)
        context.translateBy(x: -selection.minX, y: -selection.minY)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        selection.clip(); renderer.draw(marks, base: windowSource ?? display.image, in: windowSource == nil ? bounds : selection); NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
    func testingState() -> [String: String] {
        func controls(_ view: NSView) -> [[String: Any]] {
            guard !view.isHidden else { return [] }
            var result: [[String: Any]] = []
            if let control = view as? NSControl, let window = view.window {
                let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
                let title = (control as? NSButton)?.title ?? control.accessibilityLabel() ?? control.identifier?.rawValue ?? ""
                result.append(["title": title, "key": control.identifier?.rawValue ?? "", "x": rect.midX,
                               "y": (NSScreen.screens.first?.frame.maxY ?? 0) - rect.midY, "width": rect.width, "height": rect.height,
                               "enabled": control.isEnabled, "value": control.stringValue, "tooltip": control.toolTip ?? "",
                               "iconOnly": (control as? ActionButton)?.iconOnly ?? false,
                               "options": (control as? NSPopUpButton)?.itemTitles ?? []])
            }
            return result + view.subviews.flatMap { controls($0) }
        }
        func style(_ value: AnnotationStyle) -> [String: Any] {
            let color = value.color.usingColorSpace(.sRGB) ?? .black
            let background = value.textBackgroundColor, stroke = value.textStrokeColor
            return ["size": value.size, "opacity": value.opacity, "filled": value.filled, "rounded": value.rounded,
                    "effect": value.effect, "region": value.region, "strength": value.strength, "fontName": value.fontName,
                    "textStyle": value.textStyle, "highlightShape": value.highlightShape, "color": [color.redComponent, color.greenComponent, color.blueComponent],
                    "textBackground": [background.redComponent, background.greenComponent, background.blueComponent],
                    "textStroke": [stroke.redComponent, stroke.greenComponent, stroke.blueComponent]]
        }
        let objects: [[String: Any]] = annotations.map { a in
            var object = style(a.style)
            object.merge(["tool": a.tool, "x": a.rect.minX, "y": a.rect.minY, "width": a.rect.width, "height": a.rect.height,
                          "points": a.points.count, "number": a.number, "text": a.text,
                          "start": [a.start.x, a.start.y], "end": [a.end.x, a.end.y], "handles": a.resizeHandles.count]) { _, new in new }
            return object
        }
        func json(_ value: Any) -> String { String(data: (try? JSONSerialization.data(withJSONObject: value)) ?? Data(), encoding: .utf8) ?? "[]" }
        var state = ["active": String(NSApp.isActive), "keyWindow": String(window?.isKeyWindow ?? false), "frontmost": String(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0), "tool": tool, "currentStyle": json(style(currentStyle)), "annotations": json(objects), "redo": String(redoStack.count), "controls": json(controls(self)),
                     "selection": json([selection.minX, selection.minY, selection.width, selection.height]), "textEditing": String(textEditor != nil)]
        state["captureKind"] = mode
        func rect(_ view: NSView) -> String { json([view.frame.minX, view.frame.minY, view.frame.width, view.frame.height]) }
        state["toolbarFrame"] = rect(toolbar); state["hintFrame"] = rect(hint)
        state["propertiesFrame"] = rect(effectsVisible ? effectsBar : properties)
        state["hintVisible"] = String(!hint.isHidden); state["effectsVisible"] = String(effectsVisible)
        state["radiusOverride"] = effects.radiusOverride.map(String.init) ?? ""
        state["sampleRGB"] = sampledColor?.rgb ?? ""; state["sampleHEX"] = sampledColor?.hex ?? ""
        state["colorFeedbackVisible"] = String(colorFeedback.isVisible)
        state["textEditorFrame"] = textEditor.map(rect) ?? ""
        state["effectiveRadius"] = String(effects.effectiveSettings.cornerRadius)
        state["composeBackground"] = String(effects.composeBackground)
        if let window {
            let point = window.convertPoint(toScreen: grip.convert(CGPoint(x: grip.bounds.midX, y: grip.bounds.midY), to: nil))
            state["toolbarGrip"] = json([point.x, (NSScreen.screens.first?.frame.maxY ?? 0) - point.y])
        }
        state["hoverSelection"] = json([hoverSelection.minX, hoverSelection.minY, hoverSelection.width, hoverSelection.height])
        state["hoverWindowID"] = candidate.map { String($0.windowID) } ?? ""
        state["selectedAnnotation"] = selectedAnnotation.map(String.init) ?? ""
        state["selectionCursor"] = selectionCursor
        state["magnifierVisible"] = String(!magnifier.isHidden)
        if !magnifier.isHidden {
            state["magnifierPixel"] = json([magnifier.pixel.x, magnifier.pixel.y])
            state["magnifierFrame"] = json([magnifier.frame.minX, magnifier.frame.minY, magnifier.frame.width, magnifier.frame.height])
        }
        if let tooltip = NSApp.windows.first(where: { $0.identifier?.rawValue == "capture-tooltip" && $0.isVisible }),
           let caption = tooltip.contentView?.subviews.compactMap({ $0 as? NSTextField }).first {
            state["tooltip"] = caption.stringValue
        }
        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible {
            let panel = NSColorPanel.shared
            state["colorPanelLevel"] = String(panel.level.rawValue)
            state["colorControls"] = json(panel.contentView.map { controls($0) } ?? [])
            if let close = panel.standardWindowButton(.closeButton) {
                let rect = panel.convertToScreen(close.convert(close.bounds, to: nil))
                state["colorClose"] = json([rect.midX, (NSScreen.screens.first?.frame.maxY ?? 0) - rect.midY])
            }
        }
        if let ocr { state.merge(ocr.testingState()) { _, new in new } }
        if let longCapture { state.merge(longCapture.testingState) { _, new in new } }
        return state
    }
    func finish(_ action: String) {
        guard ocr == nil, translation == nil else { return }
        clearRangeFeedback()
        commitText()
        if let longCapture { longCapture.finish(action); return }
        if selection.isEmpty { confirmHover() }
        let compose = effects.composeBackground && (action == "save" || action == "copy")
        if compose, compositionWindow != nil, compositionWindowImage == nil {
            pendingWindowOutput = action
            loadCompositionWindow()
            return
        }
        if let image = rendered(marks: annotations, composedWindow: compose ? compositionWindowImage : nil) { onOutput?(image, action) }
    }
}
