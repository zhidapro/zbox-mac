import AppKit
import ImageIO
import UniformTypeIdentifiers
import ToolboxCore

public enum Style {
    public static private(set) var skin = "classic"
    public static var clearSky: Bool {
        skin == "clear-sky" && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .darkAqua
    }
    public static var colorIcons: Bool {
        ["clear-sky", "warm-workbench", "rose-white", "lavender"].contains(skin) && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .darkAqua
    }
    public static func setSkin(_ value: String?) { skin = ["clear-sky", "warm-workbench", "rose-white", "lavender", "minimal"].contains(value ?? "") ? value! : "classic" }
    public static func color(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    public static func adaptive(_ light: UInt32, _ dark: UInt32, clearSky: UInt32? = nil, warm: UInt32? = nil, rose: UInt32? = nil, lavender: UInt32? = nil, minimal: (UInt32, UInt32)? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            if skin == "minimal", let minimal { return color(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? minimal.1 : minimal.0) }
            return color(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : (skin == "lavender" ? lavender ?? light : skin == "rose-white" ? rose ?? light : skin == "warm-workbench" ? warm ?? light : skin == "clear-sky" ? clearSky ?? light : light)) }
    }
    public static let blue = adaptive(0x3B7BF8, 0x3B7BF8, minimal: (0x212121, 0xECECEC))
    public static let primaryInk = adaptive(0xFFFFFF, 0xFFFFFF, minimal: (0xFFFFFF, 0x212121))
    public static let accentPressed = adaptive(0x2C6EEB, 0x2C6EEB, warm: 0x927658, rose: 0x8D1034, lavender: 0x5420D5, minimal: (0x424242, 0xD4D4D4))
    public static let accent = adaptive(0x3B7BF8, 0x3B7BF8, warm: 0x927658, rose: 0xA8103D, lavender: 0x6828FF, minimal: (0x212121, 0xECECEC))
    public static let link = adaptive(0x225BC3, 0x93B6FF, warm: 0x806346, rose: 0xA11038, lavender: 0x6022ED, minimal: (0x343434, 0xECECEC))
    public static let ink = adaptive(0x202938, 0xE4EAF3, clearSky: 0x243047, warm: 0x393831, rose: 0x171923, lavender: 0x2B104B, minimal: (0x212121, 0xECECEC))
    public static let secondary = adaptive(0x596679, 0xA9B5C6, clearSky: 0x667085, warm: 0x736D63, rose: 0x817A7D, lavender: 0x8274A5, minimal: (0x626262, 0xB4B4B4))
    public static let muted = adaptive(0x768194, 0x8998AD, warm: 0x827C72, rose: 0x8B8185, lavender: 0x8D80AE, minimal: (0x707070, 0xA0A0A0))
    public static let line = adaptive(0xE7EBF1, 0x303D50, warm: 0xE2DED4, rose: 0xE8DFE1, lavender: 0xE4DDF6, minimal: (0xDEDEDE, 0x424242))
    public static let surface = adaptive(0xFFFFFF, 0x1E2733, warm: 0xFAF9F6, rose: 0xFFFFFF, lavender: 0xFFFFFF, minimal: (0xFFFFFF, 0x2F2F2F))
    public static let canvas = adaptive(0xF7F9FC, 0x1E2733, clearSky: 0xF7F8FA, warm: 0xF6F4EF, rose: 0xF8F5F5, lavender: 0xF4F1FF, minimal: (0xFFFFFF, 0x212121))
    public static let sidebar = adaptive(0xF7F8FA, 0x18212E, clearSky: 0xEDF2F9, warm: 0xEBE8E0, rose: 0xF0E7E8, lavender: 0xECE8FF, minimal: (0xF9F9F9, 0x171717))
    public static let workspace = adaptive(0xFFFFFF, 0x1E2733, clearSky: 0xF7F8FA, warm: 0xF6F4EF, rose: 0xF8F5F5, lavender: 0xF4F1FF, minimal: (0xFFFFFF, 0x212121))
    public static let card = adaptive(0xF7F9FC, 0x1E2733, clearSky: 0xFFFFFF, warm: 0xFAF9F6, rose: 0xFFFFFF, lavender: 0xFFFFFF, minimal: (0xFFFFFF, 0x2F2F2F))
    public static let teal = adaptive(0x3B7BF8, 0x3B7BF8, clearSky: 0x279D98, warm: 0x279D98, lavender: 0x00A7AE, minimal: (0x525252, 0xC4C4C4))
    public static let violet = adaptive(0x3B7BF8, 0x93B6FF, clearSky: 0x8065C7, warm: 0x8065C7, lavender: 0x8A3EFF, minimal: (0x525252, 0xC4C4C4))
    public static let amber = adaptive(0x3B7BF8, 0x93B6FF, clearSky: 0xCE9340, warm: 0xCE9340, lavender: 0xFF873B, minimal: (0x525252, 0xC4C4C4))
    public static let soft = adaptive(0xEDF3FF, 0x283B60, warm: 0xEDE9DF, rose: 0xF9ECEF, lavender: 0xF1EBFF, minimal: (0xF1F1F1, 0x383838))
    public static let selection = adaptive(0xE7EEFC, 0x283B60, warm: 0xE6DFD3, rose: 0xECD4DA, lavender: 0xE0D5FF, minimal: (0xE8E8E8, 0x424242))
    public static let success = adaptive(0x217652, 0x8ED1AC)
    public static let successSoft = adaptive(0xEAF6EF, 0x243D35)
    public static func toolAccent(_ name: String) -> NSColor {
        let hex: UInt32
        switch name {
        case "pin-display", "clipboard", "diff", "colorpicker": hex = 0x279D98
        case "switch", "layout", "json", "translator": hex = 0x8065C7
        case "recording", "recorder", "calendar", "reply": hex = 0xCE9340
        default: hex = 0x3B7BF8
        }
        let lavender: UInt32
        switch name {
        case "recording", "recorder": lavender = 0xFF873B
        case "daily-reminder", "pin-display": lavender = 0x00A7AE
        case "clipboard", "colorpicker": lavender = 0x00A7CE
        case "capture", "pin": lavender = 0x315BFF
        default: lavender = 0x8A3EFF
        }
        return adaptive(0x3B7BF8, 0x93B6FF, clearSky: hex, warm: hex, rose: ["recording", "recorder"].contains(name) ? 0xD83C20 : 0xAD0D43, lavender: lavender, minimal: (0x343434, 0xECECEC))
    }
}

/// The same vector glyphs used by the reviewed prototypes; no system-symbol substitutions.
public enum Assets {
    private static var cache: [String: NSImage] = [:]
    private static var appearanceObserver: NSKeyValueObservation?
    private static var applicationManifest: Manifest?
    private static var applicationRoot: URL?
    public static func themedImage(normal: NSImage, clearSky: NSImage?, rose: NSImage? = nil, lavender: NSImage? = nil, minimal: NSImage? = nil, minimalDark: NSImage? = nil) -> NSImage {
        guard clearSky != nil || rose != nil || lavender != nil || minimal != nil else { return normal }
        let image = NSImage(size: normal.size, flipped: false) { bounds in
            if Style.skin == "minimal", let selected = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? minimalDark ?? minimal : minimal { selected.draw(in: bounds); return true }
            (Style.colorIcons ? (Style.skin == "lavender" ? lavender ?? normal : Style.skin == "rose-white" ? rose ?? normal : clearSky ?? normal) : normal).draw(in: bounds)
            return true
        }
        image.cacheMode = .never
        return image
    }
    public static func packageImage(_ manifest: Manifest, root: URL, hovered: Bool = false) -> NSImage? {
        func read(_ path: String?) -> NSImage? {
            guard let path else { return nil }
            let base = root.resolvingSymlinksInPath().standardizedFileURL
            let file = base.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
            guard file.path.hasPrefix(base.path + "/") else { return nil }
            return NSImage(contentsOf: file)
        }
        guard let normal = read(manifest.iconPath(skin: "classic", dark: false, hovered: hovered)) else { return nil }
        return themedImage(normal: normal, clearSky: read(manifest.iconPath(skin: "clear-sky", dark: false, hovered: hovered)), rose: read(manifest.iconPath(skin: "rose-white", dark: false, hovered: hovered)), lavender: read(manifest.iconPath(skin: "lavender", dark: false, hovered: hovered)), minimal: read(manifest.iconPath(skin: "minimal", dark: false, hovered: hovered)), minimalDark: read(manifest.iconPath(skin: "minimal", dark: true, hovered: hovered)))
    }
    public static var lightAppIcon: NSImage? {
        guard let root = applicationRoot, let manifest = applicationManifest,
              let path = manifest.iconPath(skin: Style.skin, dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua) else { return NSApp.applicationIconImage }
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let file = base.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
        guard file.path.hasPrefix(base.path + "/") else { return nil }
        return NSImage(contentsOf: file)
    }
    public static func configureApplicationIcon(root: URL) {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("manifest.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return }
        applicationRoot = root; applicationManifest = manifest
        refreshAppearance()
    }
    public static func observeAppearance() {
        guard appearanceObserver == nil else { return }
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.new]) { _, _ in refreshAppearance() }
        configureApplicationIcon(root: Bundle.main.bundleURL.deletingLastPathComponent())
    }
    public static func refreshAppearance() {
        if applicationRoot != nil, let applicationIcon = lightAppIcon {
            // AppKit snapshots Dock artwork, so draw a fresh resolved image each time.
            let resolved = NSImage(size: applicationIcon.size)
            resolved.lockFocus(); applicationIcon.draw(in: CGRect(origin: .zero, size: resolved.size)); resolved.unlockFocus()
            NSApp.applicationIconImage = resolved
        }
        func invalidate(_ view: NSView) { view.needsDisplay = true; view.subviews.forEach(invalidate) }
        NSApp.windows.forEach { if let root = $0.contentView { invalidate(root) } }
    }
    public static func image(_ path: String) -> NSImage? {
        if let image = cache[path] { return image }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("VisualIdentity/" + path),
              let image = NSImage(contentsOf: url) else { return nil }
        cache[path] = image; return image
    }
    public static func toolImage(_ name: String, hovered: Bool = false) -> NSImage? {
        let filename = name + (hovered ? "-hover" : "") + "-120.png"
        guard let original = image("tools/" + filename) else { return nil }
        return themedImage(normal: original, clearSky: image("tools/clear-sky/" + filename), rose: image("tools/rose-white/" + filename), lavender: image("tools/lavender/" + filename), minimal: image("tools/minimal/" + filename), minimalDark: image("tools/minimal-dark/" + filename))
    }
    public static func draw(_ name: String, in rect: CGRect, color: NSColor = Style.secondary) {
        guard let source = image("ui/\(name).svg") else { return }
        let tinted = NSImage(size: rect.size, flipped: false) { bounds in
            source.draw(in: bounds)
            color.setFill(); bounds.fill(using: .sourceIn); return true
        }
        tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    public static func brand(size: CGFloat) -> NSImageView {
        let view = NSImageView()
        if let normal = image("brand/logo-128.png") {
            let themed = themedImage(normal: normal, clearSky: nil, rose: image("brand/rose-white-128.png"), lavender: image("brand/lavender-128.png"), minimal: image("brand/minimal-128.png"), minimalDark: image("brand/minimal-dark-128.png"))
            let warm = image("brand/warm-white-128.png")
            view.image = NSImage(size: normal.size, flipped: false) { bounds in
                (Style.colorIcons && Style.skin == "warm-workbench" ? warm ?? themed : themed).draw(in: bounds); return true
            }
            view.image?.cacheMode = .never
        }
        view.widthAnchor.constraint(equalToConstant: size).isActive = true
        view.heightAnchor.constraint(equalToConstant: size).isActive = true
        return view
    }
}

public final class IconView: NSView {
    let name: String
    let color: NSColor
    public init(_ name: String, size: CGFloat = 20, color: NSColor = Style.secondary) {
        self.name = name; self.color = color; super.init(frame: .zero)
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public override func draw(_ dirtyRect: NSRect) { Assets.draw(name, in: bounds, color: color) }
}

open class Surface: NSView {
    public var color: NSColor
    public var border: NSColor?
    public var radius: CGFloat
    public init(_ color: NSColor = Style.surface, border: NSColor? = nil, radius: CGFloat = 0) {
        self.color = color; self.border = border; self.radius = radius; super.init(frame: .zero)
    }
    required public init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    open override func draw(_ dirtyRect: NSRect) {
        color.setFill(); NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        if let border {
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            border.setStroke(); outline.lineWidth = 1; outline.stroke()
        }
    }
    public override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}

private final class ToolIconView: Surface {
    var name = ""
    var neutral = false
    override func draw(_ dirtyRect: NSRect) {
        if !neutral, Style.skin == "minimal", let image = Assets.toolImage(name) { image.draw(in: bounds); return }
        if !neutral, Style.colorIcons, let image = Assets.image("tools/\(["rose-white", "lavender"].contains(Style.skin) ? Style.skin : "clear-sky")/\(name)-120.png") {
            image.draw(in: bounds)
        } else {
            super.draw(dirtyRect)
            let size = bounds.width * 0.58
            Assets.draw(name, in: CGRect(x: (bounds.width - size) / 2, y: (bounds.height - size) / 2, width: size, height: size), color: neutral ? Style.secondary : Style.toolAccent(name))
        }
    }
}

public func toolIcon(_ name: String, size: CGFloat = 36, neutral: Bool = false) -> NSView {
    let accent = Style.toolAccent(name)
    let background = NSColor(name: nil) { appearance in
        if Style.skin == "clear-sky", appearance.bestMatch(from: [.darkAqua, .aqua]) != .darkAqua { return accent.withAlphaComponent(0.08) }
        return Style.soft
    }
    let view = ToolIconView(neutral ? Style.canvas : background, border: neutral ? Style.line : Style.adaptive(0xDDE7FB, 0x344B73, clearSky: 0xE7EBF1, rose: 0xF9ECEF, lavender: 0xF1EBFF), radius: 9)
    view.name = name; view.neutral = neutral
    view.widthAnchor.constraint(equalToConstant: size).isActive = true; view.heightAnchor.constraint(equalToConstant: size).isActive = true
    return view
}

public final class ActionButton: NSButton {
    public enum Tone { case standard, primary, text, ghost, navigation, category, chip }
    public var tone: Tone = .standard { didSet { needsDisplay = true; invalidateIntrinsicContentSize() } }
    public var selected = false { didSet { needsDisplay = true } }
    public var backgroundTint: NSColor? { didSet { needsDisplay = true } }
    public var glyph: String?
    public var glyphTint: NSColor?
    public var backgroundInset: CGFloat = 0 { didSet { needsDisplay = true } }
    public var glyphSize: CGFloat = 18
    public var iconOnly = false
    private var hovering = false
    private let invoke: () -> Void
    public init(_ title: String, symbol: String? = nil, primary: Bool = false, action: @escaping () -> Void) {
        invoke = action; glyph = symbol; tone = primary ? .primary : .standard
        super.init(frame: .zero)
        self.title = title; target = self; self.action = #selector(performAction)
        isBordered = false; font = .systemFont(ofSize: 13, weight: .medium); focusRingType = .none
        setAccessibilityLabel(title); setButtonType(.momentaryPushIn)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func performAction() { invoke() }
    public override var intrinsicContentSize: NSSize {
        let text = (title as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 13)]).width
        return NSSize(width: iconOnly ? 34 : text + (glyph == nil ? 0 : 25) + (tone == .text ? 0 : 28), height: tone == .text ? 28 : 36)
    }
    public override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    public override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    public override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    public override func draw(_ dirtyRect: NSRect) {
        let active = selected
        let nav = tone == .navigation || tone == .category || tone == .chip
        let solidSelection = tone == .navigation && active && Style.clearSky
        let foreground: NSColor = !isEnabled ? Style.muted : tone == .primary ? Style.primaryInk : solidSelection ? .white : (tone == .text || nav && active) ? Style.link : nav || tone == .ghost ? Style.secondary : Style.ink
        let inset = backgroundInset + 0.5
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: 7, yRadius: 7)
        if let backgroundTint {
            backgroundTint.setFill(); path.fill()
            if selected { (Style.skin == "lavender" && Style.colorIcons ? Style.accent : Style.blue).setStroke(); path.lineWidth = 1.5; path.stroke() }
        }
        else if tone == .primary { (isHighlighted ? Style.accentPressed : Style.accent).setFill(); path.fill() }
        else if nav && active { (solidSelection ? Style.blue : tone == .navigation ? Style.selection : Style.soft).setFill(); path.fill() }
        else if tone == .standard || hovering || isHighlighted { (hovering || isHighlighted ? Style.canvas : Style.surface).setFill(); path.fill() }
        if tone == .standard || window?.firstResponder === self { Style.line.setStroke(); path.stroke() }
        let font = self.font ?? .systemFont(ofSize: 13, weight: .medium)
        let textSize = (title as NSString).size(withAttributes: [.font: font])
        let total = iconOnly ? glyphSize : textSize.width + (glyph == nil ? 0 : 25)
        let left = !iconOnly && (nav || alignment == .left) ? 12 : (bounds.width - total) / 2
        if let glyph { Assets.draw(glyph, in: CGRect(x: left, y: (bounds.height - glyphSize) / 2, width: glyphSize, height: glyphSize), color: glyphTint ?? foreground) }
        if tone == .category {
            let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: foreground, .paragraphStyle: paragraph]
            let textLeft: CGFloat = glyph == nil ? 12 : 37
            let width = max(1, bounds.width - textLeft - 12)
            let height = ceil((title as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: attributes).height)
            (title as NSString).draw(in: CGRect(x: textLeft, y: (bounds.height - height) / 2, width: width, height: height), withAttributes: attributes)
        } else if !iconOnly { (title as NSString).draw(at: CGPoint(x: left + (glyph == nil ? 0 : 25), y: (bounds.height - textSize.height) / 2), withAttributes: [.font: font, .foregroundColor: foreground]) }
    }
}

public func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
    let view = NSTextField(wrappingLabelWithString: text)
    let face = weight == .regular ? "Regular" : weight == .medium ? "Medium" : "Semibold"
    view.font = NSFont(name: "PingFangSC-" + face, size: size) ?? .systemFont(ofSize: size, weight: weight)
    view.textColor = secondary ? Style.secondary : Style.ink
    return view
}
public func stack(_ views: [NSView], vertical: Bool = true, spacing: CGFloat = 16) -> NSStackView {
    let view = NSStackView(views: views)
    view.orientation = vertical ? .vertical : .horizontal
    view.alignment = vertical ? .leading : .centerY; view.spacing = spacing
    return view
}
public func fill(_ child: NSView, in parent: NSView, inset: CGFloat = 0) {
    child.translatesAutoresizingMaskIntoConstraints = false; parent.addSubview(child)
    NSLayoutConstraint.activate([
        child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset),
        child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
        child.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
        child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset)
    ])
}
public func showError(_ text: String) {
    _ = presentReminder(title: "暂时无法完成", message: text, primary: "返回")
}
public func applyContext(_ values: [String: String]) {
    Style.setSkin(values["skin"])
    switch values["theme"] {
    case "light": NSApp.appearance = NSAppearance(named: .aqua)
    case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
    default: NSApp.appearance = nil
    }
    // A skin can change without changing Aqua/Dark Aqua. Redraw in place so
    // editors, selection, scrolling and unsaved business state are preserved.
    Assets.observeAppearance()
    Assets.refreshAppearance()
}
public func imageFromFile(_ url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
}
public func writePNG(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw WireError.invalid }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw WireError.invalid }
}
public func pngData(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest) ? data as Data : nil
}

public enum LightAppWindows {
    public static func handle(_ message: Message, reply: (Message, String, [String: String]) -> Void) -> Bool {
        guard message.action == "windows.list" || message.action == "windows.focus" else { return false }
        let windows = NSApp.windows.filter {
            ($0.isVisible || $0.isMiniaturized) && $0.canBecomeKey && $0.level.rawValue <= NSWindow.Level.floating.rawValue
        }
        if message.action == "windows.list" {
            let rows = windows.map { ["id": String($0.windowNumber), "title": $0.title] }
            let data = (try? JSONEncoder().encode(rows)) ?? Data("[]".utf8)
            reply(message, "windows", ["windows": String(decoding: data, as: UTF8.self)])
        } else if let number = message.values["id"].flatMap(Int.init), let window = windows.first(where: { $0.windowNumber == number }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            reply(message, "window.focused", [:])
        } else { reply(message, "error", ["code": "window_unavailable"]) }
        return true
    }
}

/// Plugins are launched only with inherited pipes; EOF closes every owned window.
public final class PluginConnection {
    public let channel = Channel()
    public var receive: ((Message) -> Void)?
    public var inspect: (() -> [String: String])?
    public init() {}
    public func start() {
        signal(SIGPIPE, SIG_IGN)
        channel.read(onMessage: { [weak self] message in
            if let self, LightAppWindowChrome.handleTest(message, channel: self.channel) { return }
            if message.action == "window.placement.test", ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let self {
                WindowPlacement.test(message, connection: self); return
            }
            if let self, LightAppWindows.handle(message, reply: self.reply) { return }
            if message.action == "inspect" {
                self?.reply(message, "metrics", processMetrics().merging(self?.inspect?() ?? [:]) { _, new in new }); return
            }
            self?.receive?(message)
        }, onEnd: { NSApp.terminate(nil) })
        channel.send(Message("ready", processMetrics()))
    }
    public func reply(_ request: Message, _ action: String = "ok", _ values: [String: String] = [:]) {
        channel.send(Message(action, id: request.id, values))
    }
}

private final class UniformSearchCell: NSSearchFieldCell {
    override func searchButtonRect(forBounds rect: NSRect) -> NSRect { super.searchButtonRect(forBounds: rect.insetBy(dx: 7, dy: 0)) }
    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        var text = super.searchTextRect(forBounds: rect.insetBy(dx: 7, dy: 0))
        let font = font ?? .systemFont(ofSize: 13)
        text.size.height = ceil(font.ascender - font.descender + font.leading)
        text.origin.y = rect.midY - text.height / 2
        return text
    }
    override func drawInterior(withFrame rect: NSRect, in view: NSView) {
        guard stringValue.isEmpty, (view as? NSTextField)?.currentEditor() == nil else { super.drawInterior(withFrame: rect, in: view); return }
        searchButtonCell?.draw(withFrame: searchButtonRect(forBounds: rect), in: view)
        let text = NSAttributedString(string: placeholderString ?? "", attributes: [.font: font ?? .systemFont(ofSize: 13), .foregroundColor: NSColor.placeholderTextColor])
        var frame = searchTextRect(forBounds: rect); frame.size.height = text.size().height; frame.origin.y = rect.midY - frame.height / 2
        text.draw(in: frame)
    }
    override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
        super.select(withFrame: searchTextRect(forBounds: rect), in: view, editor: editor, delegate: delegate, start: start, length: length)
    }
    override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: searchTextRect(forBounds: rect), in: view, editor: editor, delegate: delegate, event: event)
    }
}

public final class SearchField: NSSearchField {
    public override init(frame: NSRect) {
        super.init(frame: frame); cell = UniformSearchCell(textCell: "")
        isEditable = true; isSelectable = true; cell?.usesSingleLineMode = true; cell?.isScrollable = true
        isBezeled = false; isBordered = false; drawsBackground = false; focusRingType = .none
    }
    required init?(coder: NSCoder) { fatalError() }
    public override func draw(_ dirtyRect: NSRect) {
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        Style.surface.setFill(); border.fill(); Style.line.setStroke(); border.stroke()
        cell?.drawInterior(withFrame: bounds, in: self)
    }
}
