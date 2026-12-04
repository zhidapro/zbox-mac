import AppKit
import UniformTypeIdentifiers
import ToolboxCore
import ToolboxUI
import ScreenshotSupport

extension HostWindow {
    func screenshotSettings(to base: NSStackView) {
        let id = "official.screenshot", values = readToolSettings("official.screenshot")
        pluginRows(t("截图与输出", "Capture & output"), [
            (t("开始截图", "Start capture"), t("选择区域、窗口或当前显示器整屏。", "Select a region, window or display."), ActionButton(t("开始截图", "Capture"), symbol: "capture", primary: true) { [weak self] in self?.host.capture() }),
            (t("完成动作", "Default action"), t("复制到剪贴板；仅点击保存时生成 PNG 文件。", "Copy to the clipboard; save a PNG only when you choose Save."), badge("PNG", neutral: true)),
            (t("截图翻译服务", "Translation service"), t("本地识别，仅文字发送至选定服务。中文默认译成英文，其他语言译成简体中文。", "OCR runs locally; only text is sent to this service. Chinese translates to English; other languages to Simplified Chinese."), Popup([(t("有道翻译（默认）", "Youdao (default)"), "youdao"), (t("Bing 翻译", "Bing Translator"), "bing")], selected: ScreenshotSettings(values).translationProvider) { [weak self] in self?.saveToolSetting(id, key: "translationProvider", value: $0) })
        ], to: base)
        pluginRows(t("系统权限", "System permissions"), [
            (t("屏幕录制权限", "Screen Recording"), t("首次截图时按需请求系统授权。", "Requested when capturing."), ActionButton(t("打开系统设置", "System Settings")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }),
            (t("辅助功能", "Accessibility"), t("自动滚动长截图时使用。", "Used for automatic scrolling capture."), ActionButton(t("打开系统设置", "System Settings")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) })
        ], to: base)
        if matches(t("外观界面 默认圆角大小 背景图片 纯色 背景色 四边间距 输出预览 工具栏下方展示提示条", "Appearance Default corner radius Background image Solid color Padding Output preview Toolbar hints")) {
            let appearance = ScreenshotAppearanceView(values: values, english: host.context["language"] == "en") { [weak self] changes in
                guard let self else { return }
                try host.runtime.patchSettings(id, changes: changes)
            }
            add(appearance, to: pluginGroup(t("外观界面", "Appearance")))
        }
        let directory = OutputDirectory.image.resolve(values["saveDirectory"])
        if matches(t("应用数据 保存位置 背景副本", "App data Save location Background copy") + directory.path) {
            add(rowGroup([
                (t("保存位置", "Save location"), directory.path, ActionButton(t("选择目录", "Choose folder")) { [weak self] in
                    let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true; panel.directoryURL = directory
                    if panel.runModal() == .OK, let url = panel.url { self?.saveToolSetting(id, key: "saveDirectory", value: url.path) }
                }),
                (t("背景副本位置", "Background copy location"), ScreenshotBackgroundStore().directory.path, label(t("删除原图不影响使用", "Independent of the original"), size: 11, secondary: true))
            ]), to: pluginGroup(t("应用数据", "App data")))
        }
    }
}

private final class CompositionPreview: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        Style.canvas.setFill(); bounds.fill()
        for y in stride(from: 0, to: Int(bounds.height), by: 12) {
            for x in stride(from: 0, to: Int(bounds.width), by: 12) where (x / 12 + y / 12) % 2 == 0 {
                Style.line.setFill(); CGRect(x: x, y: y, width: 12, height: 12).fill()
            }
        }
        guard let image else { return }
        let area = bounds.insetBy(dx: 18, dy: 18), scale = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        NSImage(cgImage: image, size: size).draw(in: CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}

final class ScreenshotAppearanceView: NSView {
    private var values: [String: String]
    private let english: Bool
    private let save: ([String: String]) throws -> Void
    private let store: ScreenshotBackgroundStore
    private var background: CGImage?
    private var sliders: [String: NSSlider] = [:]
    private var pixelLabels: [String: NSTextField] = [:]
    private let preview = CompositionPreview()
    private let info = label("", size: 11, secondary: true)
    private let errorLabel = label("", size: 11)
    private let backgroundLabel = label("", size: 12, secondary: true)
    private var remove: ActionButton!
    private var backgroundMode: NSSegmentedControl!
    private var imageControls: NSStackView!
    private let colorWell = NSColorWell()
    private let layoutHint = label("", size: 11, secondary: true)
    private weak var hintToggleControl: Toggle?
    private let columns = NSStackView()
    private var horizontal: [NSLayoutConstraint] = [], vertical: [NSLayoutConstraint] = []
    private var compact: Bool?
    private let sample: CGImage
    private func t(_ zh: String, _ en: String) -> String { english ? en : zh }

    init(values: [String: String], english: Bool, store: ScreenshotBackgroundStore = ScreenshotBackgroundStore(), save: @escaping ([String: String]) throws -> Void) {
        self.values = values; self.english = english; self.save = save; self.store = store
        sample = Self.sampleImage(english: english)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let settings = ScreenshotSettings(values)
        if let file = settings.backgroundFile { background = try? store.load(file) }
        func sliderRow(_ key: String, _ value: Int, _ title: String, maximum: Int) -> NSStackView {
            let slider = NSSlider(value: Double(value), minValue: 0, maxValue: Double(max(maximum, value)), target: self, action: #selector(slide(_:)))
            slider.isContinuous = true; slider.identifier = .init("screenshot." + key); slider.setAccessibilityLabel(title)
            slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let pixels = label("\(value) px", size: 11, secondary: true)
            pixels.alignment = .left; pixels.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            pixels.widthAnchor.constraint(equalToConstant: 44).isActive = true
            sliders[key] = slider; pixelLabels[key] = pixels
            return stack([slider, pixels], vertical: false, spacing: 8)
        }
        let radiusRow = sliderRow("cornerRadius", settings.cornerRadius, t("默认圆角大小", "Default corner radius"), maximum: 200)
        let radiusBox = card([label(t("默认圆角大小", "Default corner radius"), weight: .semibold), radiusRow,
                              label(t("0 为直角；无背景时圆角外透明。", "0 keeps square corners. Without a background, corners are transparent."), size: 11, secondary: true)])
        remove = ActionButton(t("移除", "Remove")) { [weak self] in self?.replaceBackground(nil) }
        let choose = ActionButton(t("选择图片…", "Choose image…")) { [weak self] in
            let panel = NSOpenPanel(); panel.allowedContentTypes = [.png, .jpeg]; panel.canChooseDirectories = false
            guard panel.runModal() == .OK, let url = panel.url else { return }; self?.replaceBackground(url)
        }
        backgroundMode = NSSegmentedControl(labels: [t("背景图片", "Image"), t("纯色", "Solid color")], trackingMode: .selectOne,
                                            target: self, action: #selector(changeBackgroundMode))
        backgroundMode.setAccessibilityLabel(t("背景类型", "Background type"))
        backgroundMode.identifier = .init("screenshot.backgroundMode")
        colorWell.target = self; colorWell.action = #selector(changeBackgroundColor)
        colorWell.setAccessibilityLabel(t("背景色", "Background color"))
        colorWell.identifier = .init("screenshot.backgroundColor")
        let imageHint = label(t("至少 1920 × 1080 px。导入后保留独立副本。", "At least 1920 × 1080 px. An independent copy is kept."), size: 11, secondary: true)
        imageControls = stack([backgroundLabel, stack([choose, remove], vertical: false, spacing: 8), imageHint], spacing: 10)
        imageHint.widthAnchor.constraint(equalTo: imageControls.widthAnchor).isActive = true
        let backgroundBox = card([label(t("合成背景", "Composition background"), weight: .semibold), backgroundMode, imageControls, colorWell,
                                  label(t("长截图不合成背景。", "Scrolling captures skip the background."), size: 11, secondary: true)])
        let padKeys = [("paddingTop", settings.top, t("上", "Top")), ("paddingBottom", settings.bottom, t("下", "Bottom")),
                       ("paddingLeft", settings.left, t("左", "Left")), ("paddingRight", settings.right, t("右", "Right"))]
        let padRows = padKeys.map { key, value, title in
            let side = label(title, size: 12); side.widthAnchor.constraint(equalToConstant: 42).isActive = true
            return stack([side, sliderRow(key, value, title + t("间距", " padding"), maximum: 500)], vertical: false, spacing: 8)
        }
        let paddingBox = card([label(t("四边间距", "Padding"), weight: .semibold)] + padRows + [label(t("四边独立设置，单位为输出图片像素。", "Set each side in output-image pixels."), size: 11, secondary: true)])
        let hintToggle = Toggle(settings.showToolbarHint) { [weak self] enabled in
            guard let self else { return }
            do {
                try save(["showToolbarHint": String(enabled)])
                self.values["showToolbarHint"] = String(enabled); errorLabel.stringValue = ""
            } catch {
                hintToggleControl?.state = ScreenshotSettings(self.values).showToolbarHint ? .on : .off
                errorLabel.stringValue = error.localizedDescription
            }
        }
        hintToggleControl = hintToggle
        hintToggle.identifier = .init("screenshot.showToolbarHint")
        hintToggle.setAccessibilityLabel(t("工具栏下方展示提示条", "Show hints below toolbar"))
        let hintBox = card([stack([label(t("工具栏下方展示提示条", "Show hints below toolbar"), size: 12), NSView(), hintToggle], vertical: false, spacing: 8)])
        let controls = stack([hintBox, radiusBox, backgroundBox, paddingBox], spacing: 12)
        [hintBox, radiusBox, backgroundBox, paddingBox].forEach { $0.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true }
        preview.heightAnchor.constraint(equalToConstant: 260).isActive = true
        errorLabel.textColor = Style.adaptive(0xB64B3C, 0xF4A494)
        let result = stack([label(t("输出预览 · 示例截图", "Output preview · Sample capture"), size: 12, weight: .semibold), preview, info, layoutHint, errorLabel], spacing: 12)
        result.arrangedSubviews.forEach { $0.widthAnchor.constraint(equalTo: result.widthAnchor).isActive = true }
        columns.orientation = .horizontal; columns.alignment = .top; columns.spacing = 20
        columns.addArrangedSubview(controls); columns.addArrangedSubview(result); fill(columns, in: self)
        horizontal = [controls.widthAnchor.constraint(equalTo: columns.widthAnchor, multiplier: 0.5, constant: -10), result.widthAnchor.constraint(equalTo: columns.widthAnchor, multiplier: 0.5, constant: -10)]
        vertical = [controls.widthAnchor.constraint(equalTo: columns.widthAnchor), result.widthAnchor.constraint(equalTo: columns.widthAnchor)]
        updatePreview()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        let next = bounds.width < 540
        if next != compact {
            compact = next; NSLayoutConstraint.deactivate(next ? horizontal : vertical)
            columns.orientation = next ? .vertical : .horizontal; columns.alignment = next ? .leading : .top
            columns.updateConstraintsForSubtreeIfNeeded()
            NSLayoutConstraint.activate(next ? vertical : horizontal)
        }
        super.layout()
    }
    private func card(_ views: [NSView]) -> NSView {
        let surface = Surface(Style.surface, border: Style.line, radius: 9), content = stack(views, spacing: 10)
        fill(content, in: surface, inset: 14); views.forEach { $0.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        return surface
    }
    @objc private func slide(_ sender: NSSlider) {
        guard let key = sliders.first(where: { $0.value === sender })?.key else { return }
        let value = Int(sender.doubleValue.rounded()), changes = [key: String(Int(sender.doubleValue.rounded()))]
        let candidate = values.merging(changes) { _, new in new }
        do {
            _ = try ScreenshotLayout(width: sample.width, height: sample.height, background: background.map { CGSize(width: $0.width, height: $0.height) }, settings: ScreenshotSettings(candidate))
            try save(changes); values = candidate; sender.doubleValue = Double(value)
            pixelLabels[key]?.stringValue = "\(value) px"; updatePreview()
        } catch {
            sender.doubleValue = Double(Int(values[key] ?? "") ?? (key == "cornerRadius" ? 0 : 64))
            errorLabel.stringValue = message(error)
        }
    }
    @objc private func changeBackgroundMode() {
        let color = backgroundMode.selectedSegment == 1
        let changes = ["backgroundMode": color ? "color" : "image"]
        do {
            try save(changes)
            values.merge(changes) { _, new in new }
            background = ScreenshotSettings(values).backgroundFile.flatMap { try? store.load($0) }
            updatePreview()
        } catch {
            updatePreview(); errorLabel.stringValue = message(error)
        }
    }
    @objc private func changeBackgroundColor() {
        guard let color = colorWell.color.usingColorSpace(.sRGB) else { updatePreview(); return }
        let hex = [color.redComponent, color.greenComponent, color.blueComponent]
            .map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
        do {
            try save(["backgroundColor": hex])
            values["backgroundColor"] = hex
            updatePreview()
        } catch {
            updatePreview(); errorLabel.stringValue = message(error)
        }
    }
    private func replaceBackground(_ source: URL?) {
        do {
            try store.replace(with: source, previous: ScreenshotSettings(values).backgroundFile) { asset in
                let changes = ["backgroundFile": asset?.file ?? "", "backgroundName": asset?.name ?? ""]
                let candidate = values.merging(changes) { _, new in new }
                _ = try ScreenshotLayout(width: sample.width, height: sample.height, background: asset.map { CGSize(width: $0.width, height: $0.height) }, settings: ScreenshotSettings(candidate))
                try save(changes); values = candidate
            }
            background = try ScreenshotSettings(values).backgroundFile.map { try store.load($0) }; updatePreview()
        } catch {
            _ = presentReminder(title: t("无法设置背景图片", "Unable to set background"), message: message(error), primary: t("返回设置", "Back to settings"))
        }
    }
    private func message(_ error: Error) -> String { (error as? ScreenshotCompositionError)?.message(english: english) ?? error.localizedDescription }
    private func updatePreview() {
        let settings = ScreenshotSettings(values), rgb = settings.background?.rgb
        backgroundMode.selectedSegment = rgb == nil ? 0 : 1
        imageControls.isHidden = rgb != nil
        if rgb == nil, colorWell.isActive { colorWell.deactivate() }
        colorWell.isHidden = rgb == nil
        if let rgb { colorWell.color = Style.color(rgb) }
        sliders.filter { $0.key != "cornerRadius" }.forEach { $0.value.isEnabled = settings.background != nil }
        remove.isEnabled = settings.backgroundFile != nil
        backgroundLabel.stringValue = settings.backgroundFile == nil ? t("未指定背景图片", "No background image") : (values["backgroundName"] ?? t("背景图片", "Background image"))
        layoutHint.stringValue = rgb == nil
            ? t("画布 = 原尺寸截图 + 四边间距。背景图等比缩放并居中裁切。", "Canvas = full-size capture + padding. The background scales to fill and is cropped centrally.")
            : t("画布 = 原尺寸截图 + 四边间距。", "Canvas = full-size capture + padding.")
        if let background { backgroundLabel.stringValue += "\n\(background.width) × \(background.height) px" }
        do {
            preview.image = try ScreenshotComposition.render(sample, settings: settings, background: background, maximumPreviewDimension: 1200)
            let layout = try ScreenshotLayout(width: sample.width, height: sample.height, background: background.map { CGSize(width: $0.width, height: $0.height) }, settings: settings)
            info.stringValue = t("合成尺寸", "Output size") + "  \(layout.width) × \(layout.height) px\n" + t("截图缩放", "Capture scale") + String(format: "  %.1f%%", layout.scale * 100)
            errorLabel.stringValue = ""
        } catch { preview.image = nil; info.stringValue = ""; errorLabel.stringValue = message(error) }
    }
    private static func sampleImage(english: Bool) -> CGImage {
        let context = CGContext(data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let rect = CGRect(x: 0, y: 0, width: 1280, height: 720)
        NSColor.white.setFill(); rect.fill()
        Style.color(0xF3F5F8).setFill(); CGRect(x: 0, y: 658, width: 1280, height: 62).fill()
        let title = english ? "Make space for your best work." : "为你最好的作品，留出空间。"
        (title as NSString).draw(at: CGPoint(x: 90, y: 480), withAttributes: [.font: NSFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: Style.color(0x202938)])
        ((english ? "Capture an idea, add context, and share it clearly." : "捕捉一个想法，补充一点背景，再清晰地分享。") as NSString).draw(at: CGPoint(x: 90, y: 390), withAttributes: [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: Style.color(0x637185)])
        Style.color(0xEDF3FF).setFill(); CGRect(x: 90, y: 190, width: 1100, height: 120).fill()
        ((english ? "Sample capture · 1280 × 720 px" : "示例截图 · 1280 × 720 px") as NSString).draw(at: CGPoint(x: 120, y: 238), withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: Style.color(0x425676)])
        return context.makeImage()!
    }
}
