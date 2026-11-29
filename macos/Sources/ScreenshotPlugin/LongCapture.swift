import AppKit
import ApplicationServices
import ScreenCaptureKit
import ToolboxCore
import ToolboxUI

@MainActor
final class LongCapture {
    private weak var editor: CaptureEditor?
    private var timer: Timer?
    private var controls: CapturePanel?
    private var toolbarPanel: CapturePanel?
    private var stitcher: ScrollStitcher?
    private var active = false
    private var displayFilter: SCContentFilter?
    private var sampling = false
    private var liveBaselineReady = false
    private var pendingOutput: String?
    private var atPixelLimit = false
    private var composing = false
    private var finishing = false
    private var automatic = false
    private var unchangedFrames = 0
    private var unmatchedFrames = 0
    private var settleUntil = Date.distantPast
    private var awaitingWheelFrame = false
    private var autoButton: ActionButton?
    private var state: [String: String] = ["scrolling": "true"]
    private var controlButtons: [NSButton] = []
    private var escapeMonitor: Any?
    private var globalEscapeMonitor: Any?
    var testingState: [String: String] {
        var value = state
        value["previewWidth"] = String(Double(preview.image?.size.width ?? 0))
        value["previewViewportWidth"] = String(Double(scroll.contentSize.width))
        value["scrollStatus"] = status.stringValue
        if let toolbarPanel {
            let buttons = controlButtons.map { button -> [String: Any] in
                let rect = toolbarPanel.convertToScreen(button.convert(button.bounds, to: nil))
                return ["title": button.title, "x": rect.midX, "y": (NSScreen.screens.first?.frame.maxY ?? 0) - rect.midY, "width": rect.width, "height": rect.height, "enabled": button.isEnabled]
            }
            value["scrollControls"] = String(data: (try? JSONSerialization.data(withJSONObject: buttons)) ?? Data(), encoding: .utf8)
        }
        return value
    }
    private let titleLabel = label("长截图", size: 15, weight: .semibold)
    private let status = label("", size: 11, secondary: true)
    private var statusText = ("在选区内向下滚动。\n请避开固定栏、视频和动图。", "Scroll down within the selection.\nAvoid fixed bars, video and animation.")
    private let preview = NSImageView()
    private let scroll = NSScrollView()

    init(editor: CaptureEditor) { self.editor = editor }
    func start() {
        guard let editor else { return }
        let pixelRect = Geometry.pixelRect(editor.selection, points: editor.bounds.size, pixels: CGSize(width: editor.display.image.width, height: editor.display.image.height))
        guard let first = editor.display.image.cropping(to: pixelRect) else { editor.stopLongCapture(); return }
        guard let stitcher = ScrollStitcher(first) else {
            editor.stopLongCapture()
            editor.setSessionVisible?(false)
            _ = presentReminder(title: editor.english ? "Could not start scrolling capture" : "无法开始长截图",
                                message: editor.english ? "Select an area at least 40 × 80 pixels and at most 40 megapixels, then try again." : "请调整选区后重试。选区至少为 40 × 80 像素，总像素最多为 4,000 万。",
                                primary: editor.english ? "Back" : "返回")
            editor.setSessionVisible?(true)
            return
        }
        self.stitcher = stitcher; active = true
        state["scrollWidth"] = String(stitcher.width); state["scrollHeight"] = String(stitcher.height)
        let frame = editor.display.screen.frame
        let selection = editor.selection.offsetBy(dx: frame.minX, dy: frame.minY)
        let x = selection.maxX + 292 < frame.maxX ? selection.maxX + 12 : max(frame.minX + 12, selection.minX - 292)
        let panelHeight = min(620, frame.height - 24)
        let panel = CapturePanel(contentRect: CGRect(x: x, y: max(frame.minY + 12, min(selection.maxY - panelHeight, frame.maxY - panelHeight - 12)), width: 280, height: panelHeight),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = Surface(Style.surface, border: Style.line, radius: 10); panel.contentView = surface
        scroll.hasVerticalScroller = false; scroll.hasHorizontalScroller = false; scroll.scrollerStyle = .overlay; scroll.borderType = .lineBorder
        scroll.documentView = preview
        scroll.widthAnchor.constraint(equalToConstant: 252).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        status.widthAnchor.constraint(equalToConstant: 252).isActive = true
        let auto = ActionButton(editor.english ? "Auto scroll" : "自动滚轮", symbol: "capture-scroll") { [weak self] in self?.toggleAutomatic() }; autoButton = auto
        let ocr = ActionButton(editor.english ? "Recognize text" : "文字识别", symbol: "ocr") { [weak self] in self?.finish("ocr") }
        let translate = ActionButton(editor.english ? "Translate" : "截图翻译", symbol: "capture-translate") { [weak self] in self?.finish("translate") }
        let cancel = ActionButton(editor.english ? "Back to annotation" : "返回标注", symbol: "back") { [weak self] in
            guard let editor = self?.editor else { return }; editor.stopLongCapture()
            editor.window?.makeKey(); editor.window?.makeFirstResponder(editor)
        }
        let save = ActionButton(editor.english ? "Save capture" : "保存截图", symbol: "download") { [weak self] in self?.finish("save") }
        let copy = ActionButton(editor.english ? "Copy and finish" : "完成并复制", symbol: "copy", primary: true) { [weak self] in self?.finish("copy") }
        controlButtons = [auto, ocr, translate, cancel, save, copy]
        for button in controlButtons {
            guard let button = button as? ActionButton else { continue }
            button.iconOnly = true; button.toolTip = button.title
            if button !== copy { button.tone = .chip }
        }
        auto.toolTip = editor.english ? "Scroll down automatically; click again to pause" : "在选区内自动向下滚动，再次点击暂停"
        func separator() -> NSView {
            let view = Surface(Style.line); view.widthAnchor.constraint(equalToConstant: 1).isActive = true
            view.heightAnchor.constraint(equalToConstant: 22).isActive = true; return view
        }
        let actions = stack([auto, separator(), ocr, translate, separator(), cancel, save, copy], vertical: false, spacing: 5)
        actions.edgeInsets = NSEdgeInsets(top: 6, left: 7, bottom: 6, right: 7)
        let toolbarWidth: CGFloat = 255, toolbarHeight: CGFloat = 48
        let toolbarX = min(max(frame.minX + 8, selection.midX - toolbarWidth / 2), frame.maxX - toolbarWidth - 8)
        let below = selection.minY - toolbarHeight - 10
        let toolbarY = below >= frame.minY + 8 ? below : min(frame.maxY - toolbarHeight - 8, selection.maxY + 10)
        let toolbar = CapturePanel(contentRect: CGRect(x: toolbarX, y: max(frame.minY + 8, toolbarY), width: toolbarWidth, height: toolbarHeight),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        toolbar.identifier = .init("capture.long-toolbar")
        toolbar.isOpaque = false; toolbar.backgroundColor = .clear
        toolbar.level = panel.level; toolbar.isReleasedWhenClosed = false; toolbar.hidesOnDeactivate = false
        toolbar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let toolbarSurface = Surface(Style.surface, border: Style.line, radius: 9); toolbar.contentView = toolbarSurface
        fill(actions, in: toolbarSurface)
        let content = stack([titleLabel, status, scroll], spacing: 12)
        updateContext()
        fill(content, in: surface, inset: 14)
        controls = panel; toolbarPanel = toolbar
        panel.orderFrontRegardless(); panel.layoutIfNeeded()
        toolbar.orderFrontRegardless(); toolbar.layoutIfNeeded()
        updatePreview(stitcher.preview())
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleEscape(event) == true }
            return handled ? nil : event
        }
        globalEscapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { _ = self?.handleEscape(event) }
        }
        startTimer()
    }
    private func setStatus(_ chinese: String, _ english: String) {
        statusText = (chinese, english); status.stringValue = editor?.english == true ? english : chinese
    }
    func updateContext() {
        let english = editor?.english == true
        titleLabel.stringValue = english ? "Scrolling capture" : "长截图"
        status.stringValue = english ? statusText.1 : statusText.0
        let titles = [automatic ? (english ? "Pause auto scroll" : "暂停自动滚轮") : (english ? "Auto scroll" : "自动滚轮"),
                      english ? "Recognize text" : "文字识别", english ? "Translate" : "截图翻译",
                      english ? "Back to annotation" : "返回标注", english ? "Save capture" : "保存截图", english ? "Copy and finish" : "完成并复制"]
        for (button, title) in zip(controlButtons, titles) { button.title = title; button.toolTip = title; button.setAccessibilityLabel(title) }
    }
    private func handleEscape(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53, active, controls?.isVisible == true, let editor, editor.ocr == nil, editor.translation == nil else { return false }
        editor.onCancel?(); return true
    }
    private func startTimer() {
        timer?.invalidate(); timer = nil
        guard active, !finishing, !atPixelLimit, controls?.isVisible == true else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in Task { @MainActor in self?.sample() } }
    }
    private func toggleAutomatic() {
        guard !finishing, !atPixelLimit else { return }
        if automatic { stopAutomatic(); setStatus("自动滚轮已暂停，可继续手动滚动。", "Auto scroll paused. You can continue scrolling manually."); return }
        guard CGPreflightPostEventAccess() else {
            setStatus("自动滚轮需要系统辅助功能授权。\n授权后再次点击；也可手动滚动截图。", "Auto scroll requires Accessibility permission.\nAfter allowing access, try again or scroll manually.")
            if presentReminder(title: "需要辅助功能权限 / Accessibility required", message: status.stringValue,
                               primary: "返回 / Back", secondary: "系统设置 / Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
            return
        }
        automatic = true; unchangedFrames = 0; unmatchedFrames = 0
        autoButton?.title = editor?.english == true ? "Pause auto scroll" : "暂停自动滚轮"; autoButton?.selected = true
        autoButton?.setAccessibilityLabel(autoButton?.title)
        autoButton?.toolTip = editor?.english == true ? "Pause auto scroll" : "暂停自动滚轮，可继续手动滚动或完成截图"
        state["autoScrolling"] = "true"
        setStatus("正在自动向下滚动，点击按钮可暂停。", "Auto scrolling; click the button to pause.")
        // Finish any in-flight sample before issuing a wheel event, so steps cannot accumulate.
        sample()
    }
    private func stopAutomatic() {
        automatic = false; autoButton?.title = editor?.english == true ? "Auto scroll" : "自动滚轮"; autoButton?.selected = false
        autoButton?.setAccessibilityLabel(autoButton?.title)
        autoButton?.toolTip = editor?.english == true ? "Scroll down automatically; click again to pause" : "在选区内自动向下滚动，再次点击暂停"
        state["autoScrolling"] = "false"
    }
    private func postScroll() {
        guard automatic, let editor else { return }
        let rect = editor.selection.offsetBy(dx: editor.display.screen.frame.minX, dy: editor.display.screen.frame.minY)
        let point = CGPoint(x: rect.midX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.midY)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        Self.scrollEvent(at: point, distance: min(360, rect.height * 0.45))?.post(tap: .cghidEventTap)
        awaitingWheelFrame = true
        settleUntil = Date().addingTimeInterval(0.25)
    }
    static func scrollEvent(at point: CGPoint, distance: CGFloat) -> CGEvent? {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -Int32(distance), wheel2: 0, wheel3: 0)
        event?.location = point
        return event
    }
    // Browser scroll and reveal animations can outlast delivery of the wheel event.
    // Compare small viewport thumbnails so static pages advance quickly. A continuously
    // animated region must not keep the capture waiting indefinitely.
    private func sampleFrame(_ filter: SCContentFilter, editor: CaptureEditor) async throws -> (image: CGImage, settledAfterWheel: Bool) {
        func capture() async throws -> CGImage {
            let image = try await CaptureBackend.image(filter)
            let rect = Geometry.pixelRect(editor.selection, points: editor.bounds.size, pixels: CGSize(width: image.width, height: image.height))
            guard let frame = image.cropping(to: rect) else { throw WireError.invalid }
            return frame
        }
        var frame = try await capture()
        guard awaitingWheelFrame else { return (frame, false) }
        awaitingWheelFrame = false
        let width = 96, height = 96
        guard let thumbnail = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let bytes = thumbnail.data else { return (frame, false) }
        func fingerprint(_ image: CGImage) -> Data {
            thumbnail.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return Data(bytes: bytes, count: width * height)
        }
        var previous = fingerprint(frame)
        let deadline = Date().addingTimeInterval(1)
        while active && Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
            guard active else { break }
            frame = try await capture()
            let current = fingerprint(frame)
            if current == previous { return (frame, true) }
            previous = current
        }
        return (frame, false)
    }
    private func sample() {
        guard active, !composing, !atPixelLimit, !sampling, Date() >= settleUntil, let editor, editor.ocr == nil, stitcher != nil else { return }
        sampling = true
        Task { @MainActor [weak self, weak editor] in
            guard let self, let editor else { return }
            do {
                if displayFilter == nil {
                    let content = try await CaptureBackend.content()
                    displayFilter = try CaptureBackend.displayFilter(editor.display.screen, content: content)
                }
                guard active, let displayFilter else { return }
                let (frame, settledAfterWheel) = try await sampleFrame(displayFilter, editor: editor)
                guard active else { return }
                // The selection image can be seconds old. Start from the live viewport before
                // issuing the first wheel event, rather than matching against that stale image.
                let previous = liveBaselineReady ? self.stitcher : nil
                let (stitcher, result, preview) = try await Task.detached(priority: .userInitiated) {
                    guard let previous else {
                        guard let live = ScrollStitcher(frame) else { throw WireError.invalid }
                        return (live, ScrollStitcher.Result.unchanged, live.preview())
                    }
                    let result = previous.append(frame, settledAfterWheel: settledAfterWheel)
                    if case .added = result { return (previous, result, previous.preview()) }
                    return (previous, result, nil)
                }.value
                guard active else { return }
                self.stitcher = stitcher; liveBaselineReady = true
                var canScroll = true
                switch result {
                case .added: unchangedFrames = 0; unmatchedFrames = 0; setStatus("\(stitcher.width) × \(stitcher.height) px\n继续向下滚动，或完成截图。", "\(stitcher.width) × \(stitcher.height) px\nContinue scrolling or finish the capture.")
                case .unchanged:
                    unmatchedFrames = 0
                    if automatic {
                        unchangedFrames += 1
                        if unchangedFrames >= 4 { stopAutomatic(); setStatus("滚动内容已停止变化，自动滚轮已暂停。\n可完成截图，或手动继续。", "The content stopped changing; auto scroll paused.\nFinish the capture or continue manually.") }
                    }
                case .limitReached:
                    atPixelLimit = true; canScroll = false; stopAutomatic(); timer?.invalidate()
                    autoButton?.isEnabled = false
                    setStatus("已达长图尺寸上限，可保存当前截图。", "Image size limit reached. You can save the current capture.")
                case .reverse: stopAutomatic(); setStatus("已保留现有长图。\n请滚回已捕获位置后继续向下。", "The captured image has been retained.\nReturn to the captured position before scrolling down.")
                case .unmatched:
                    // A transient animation or partially repainted frame must not abort automatic capture.
                    canScroll = false; unmatchedFrames += 1
                    if unmatchedFrames >= 8 {
                        stopAutomatic(); setStatus("滚动跨度过大或画面仍在变化。\n请稍向上滚动，恢复重叠后会继续拼接。", "The scroll was too large or the content is changing.\nScroll up slightly to restore overlap.")
                    } else { setStatus("正在等待画面稳定，请暂缓滚动。\n已拼接的内容会保留。", "Waiting for the content to settle; pause scrolling.\nThe captured image will be retained.") }
                }
                state["scrollHeight"] = String(stitcher.height)
                state["scrollStatus"] = status.stringValue
                if let preview { updatePreview(preview) }
                sampleFinished()
                if pendingOutput == nil, canScroll { postScroll() }
            } catch {
                displayFilter = nil
                guard active else { return }
                setStatus("采集失败：\(error.localizedDescription)\n可保存已经捕获的内容。", "Capture failed: \(error.localizedDescription)\nYou can save the captured content.")
                stopAutomatic(); timer?.invalidate(); sampleFinished()
                if !CGPreflightScreenCaptureAccess() {
                    _ = presentReminder(title: "需要屏幕录制权限 / Screen Recording required",
                                        message: "屏幕录制权限已撤销，请在系统设置中重新授权。已捕获的内容仍可保存。\nAllow Screen Recording in System Settings. You can still save the captured content.", primary: "返回 / Back")
                }
            }
        }
    }
    private func updatePreview(_ image: CGImage?) {
        guard let image else { return }
        let width = scroll.contentSize.width
        let size = CGSize(width: width, height: width * CGFloat(image.height) / CGFloat(image.width))
        preview.image = NSImage(cgImage: image, size: size)
        preview.imageScaling = .scaleNone; preview.imageAlignment = .alignTopLeft
        preview.frame = CGRect(x: 0, y: 0, width: width, height: max(scroll.contentSize.height, size.height))
        preview.scroll(CGPoint(x: 0, y: 0))
    }
    private func sampleFinished() {
        sampling = false
        if let pendingOutput { output(pendingOutput) }
    }
    func finish(_ action: String) {
        guard active, !finishing else { return }
        finishing = true; stopAutomatic(); timer?.invalidate()
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Capture the last wheel movement before exporting, including when the user finishes immediately.
            while active && (sampling || Date() < settleUntil) { try? await Task.sleep(for: .milliseconds(100)) }
            guard active else { return }
            if atPixelLimit { output(action) } else { pendingOutput = action; sample() }
        }
    }
    private func output(_ action: String) {
        guard let stitcher, let editor else { return }
        pendingOutput = nil; composing = true
        Task { @MainActor [weak self, weak editor] in
            let image = await Task.detached(priority: .userInitiated) { stitcher.image() }.value
            guard let self, active, let editor else { return }
            composing = false; finishing = false
            guard let image else {
                setStatus("无法生成长图，请重试。", "Could not generate the image. Please retry.")
                startTimer(); return
            }
            if action == "ocr" { editor.recognizeText(image); return }
            if action == "translate" { editor.translateSelection(image); return }
            editor.onOutput?(image, action)
            if active { startTimer() }
        }
    }
    func setControlsVisible(_ visible: Bool) {
        if visible { controls?.orderFrontRegardless(); toolbarPanel?.orderFrontRegardless(); startTimer() }
        else { controls?.orderOut(nil); toolbarPanel?.orderOut(nil); timer?.invalidate(); timer = nil }
    }
    func close() {
        active = false; stopAutomatic(); timer?.invalidate(); timer = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }
        if let globalEscapeMonitor { NSEvent.removeMonitor(globalEscapeMonitor); self.globalEscapeMonitor = nil }
        controls?.orderOut(nil); controls?.close(); controls = nil
        toolbarPanel?.orderOut(nil); toolbarPanel?.close(); toolbarPanel = nil
    }
    deinit {
        timer?.invalidate()
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        if let globalEscapeMonitor { NSEvent.removeMonitor(globalEscapeMonitor) }
    }
}
