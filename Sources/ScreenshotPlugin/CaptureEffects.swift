import AppKit
import ToolboxCore
import ScreenshotSupport
import ToolboxUI

/// Persisted capture output choices shared by the editors in one capture.
final class CaptureEffectsState {
    var settings = ScreenshotSettings()
    private(set) var radiusOverride: Int?
    private(set) var composeBackground = false
    private var previewBackground: CGImage?
    private let preferencesURL: URL?
    private struct Preference: Codable { var composeBackground: Bool; var backgroundFile: String?; var backgroundColor: UInt32?; var radius: Int?; var lastSaveDirectory: String? }
    private var rememberedBackground: ScreenshotBackground?
    private(set) var lastSaveDirectory: String?
    var changed: (() -> Void)?

    init(preferencesURL: URL? = nil) {
        self.preferencesURL = preferencesURL
        if let preferencesURL, let data = try? Data(contentsOf: preferencesURL),
           let value = try? JSONDecoder().decode(Preference.self, from: data) {
            composeBackground = value.composeBackground
            rememberedBackground = value.backgroundColor.map(ScreenshotBackground.color) ?? value.backgroundFile.map(ScreenshotBackground.image)
            radiusOverride = value.radius.map { max(0, $0) }
            lastSaveDirectory = value.lastSaveDirectory
        }
    }
    var effectiveSettings: ScreenshotSettings {
        var result = settings
        result.cornerRadius = radiusOverride ?? settings.cornerRadius
        if !composeBackground { result.background = nil }
        return result
    }
    func setBackground(_ enabled: Bool, store: ScreenshotBackgroundStore = ScreenshotBackgroundStore()) throws {
        let selected = enabled ? settings.background : nil
        if enabled, selected == nil { throw CaptureEffectsError.missingBackground }
        let image = try selected?.file.map { try store.load($0) }
        try save(radius: radiusOverride, background: selected, directory: lastSaveDirectory)
        previewBackground = image
        composeBackground = enabled; rememberedBackground = selected; changed?()
    }
    func backgroundForPreview() throws -> CGImage? {
        guard let file = effectiveSettings.backgroundFile else { return nil }
        if let previewBackground { return previewBackground }
        let image = try ScreenshotBackgroundStore().load(file)
        previewBackground = image
        return image
    }
    func updateSettings(_ settings: ScreenshotSettings) throws {
        self.settings = settings
        defer { changed?() }
        if composeBackground, settings.background == nil || settings.background != rememberedBackground {
            // A removed background must never stay effective, even if saving the preference fails.
            composeBackground = false
            rememberedBackground = nil
            previewBackground = nil
            try save(radius: radiusOverride, background: nil, directory: lastSaveDirectory)
        }
    }
    func setRadius(_ value: Int?) throws {
        try save(radius: value, background: rememberedBackground, directory: lastSaveDirectory)
        radiusOverride = value; changed?()
    }
    func preferredSaveDirectory(fallback: String?) throws -> URL {
        var isDirectory: ObjCBool = false
        if let lastSaveDirectory, lastSaveDirectory.hasPrefix("/"),
           FileManager.default.fileExists(atPath: lastSaveDirectory, isDirectory: &isDirectory), isDirectory.boolValue {
            return OutputDirectory.image.resolve(lastSaveDirectory)
        }
        return try OutputDirectory.image.prepare(fallback)
    }
    func rememberSavedFile(_ file: URL) throws {
        let directory = file.deletingLastPathComponent().path
        try save(radius: radiusOverride, background: rememberedBackground, directory: directory)
        lastSaveDirectory = directory
    }
    private func save(radius: Int?, background: ScreenshotBackground?, directory: String?) throws {
        guard let preferencesURL else { return }
        try FileManager.default.createDirectory(at: preferencesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Preference(composeBackground: background != nil, backgroundFile: background?.file, backgroundColor: background?.rgb, radius: radius, lastSaveDirectory: directory)).write(to: preferencesURL, options: .atomic)
    }
}

enum CaptureEffectsError: Error { case missingBackground }

final class CaptureEffectsBar: NSStackView {
    private let state: CaptureEffectsState
    private let radiusLabel = label("圆角", .badge)
    private let radius = label("0 px", .caption)
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 200, target: nil, action: nil)
    private let backgroundLabel = label("背景", .badge)
    private let background = NSSwitch()
    private var restore: ActionButton!
    var english = false { didSet { refresh() } }
    var onError: ((Error) -> Void)?

    init(state: CaptureEffectsState) {
        self.state = state
        super.init(frame: .zero)
        orientation = .horizontal; alignment = .centerY; spacing = 8
        edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        addSubview(Surface(Style.surface, border: Style.line, radius: 9), positioned: .below, relativeTo: nil)
        slider.target = self; slider.action = #selector(slide); slider.isContinuous = true
        slider.widthAnchor.constraint(equalToConstant: 132).isActive = true
        slider.identifier = .init("capture.radius-slider")
        radius.identifier = .init("capture.radius-value"); radius.alignment = .left
        radius.font = .monospacedDigitSystemFont(ofSize: ZBoxTextStyle.caption.font.pointSize, weight: .regular)
        radius.setContentHuggingPriority(.required, for: .horizontal)
        restore = ActionButton("使用默认", symbol: "refresh") { [weak self] in self?.setRadius(nil) }
        restore.iconOnly = true; restore.tone = .ghost; restore.identifier = .init("capture.radius-default")
        let divider = Surface(Style.line)
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true; divider.heightAnchor.constraint(equalToConstant: 22).isActive = true
        background.target = self; background.action = #selector(toggleBackground)
        background.identifier = .init("capture.background")
        [radiusLabel, slider, radius, restore, divider, backgroundLabel, background].forEach(addArrangedSubview)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() { super.layout(); subviews.first(where: { $0 is Surface })?.frame = bounds }
    func refresh() {
        radiusLabel.stringValue = english ? "Radius" : "圆角"
        backgroundLabel.stringValue = english ? "Background" : "背景"
        let value = state.effectiveSettings.cornerRadius
        radius.stringValue = "\(value) px"
        slider.toolTip = english ? "Remember this radius for future captures. Use default to follow light app settings." : "记住此圆角，下次截图复用；使用默认则跟随轻应用设置。"
        slider.setAccessibilityLabel(english ? "Capture corner radius" : "截图圆角大小")
        slider.maxValue = max(slider.maxValue, Double(value)); slider.doubleValue = Double(value)
        restore.title = english ? "Use default" : "使用默认"; restore.toolTip = restore.title
        restore.setAccessibilityLabel(restore.title); restore.isEnabled = state.radiusOverride != nil
        background.setAccessibilityLabel(english ? "Compose background" : "合成背景")
        background.toolTip = english ? "Remembered for future captures. Choose an image or a solid color in light app settings." : "记住上次开关状态；可在轻应用设置中选择背景图片或纯色。"
        background.state = state.composeBackground ? .on : .off
        needsLayout = true; superview?.needsLayout = true
    }
    @objc private func slide() { setRadius(Int(slider.doubleValue.rounded())) }
    private func setRadius(_ value: Int?) {
        do { try state.setRadius(value) } catch { onError?(error) }
        refresh()
    }
    @objc private func toggleBackground() {
        do { try state.setBackground(background.state == .on) }
        catch { background.state = state.composeBackground ? .on : .off; onError?(error) }
        refresh()
    }
}
