import AppKit
import ToolboxCore

public extension NSWindow {
    /// Only consume a drag. Leave the mouse-up queued so AppKit can handle a normal click.
    func handleTitlebarDrag(_ event: NSEvent, in region: NSRect) -> Bool {
        guard event.type == .leftMouseDown, isMovable, !styleMask.contains(.fullScreen),
              region.contains(event.locationInWindow),
              nextEvent(matching: [.leftMouseDragged, .leftMouseUp],
                        until: .distantFuture, inMode: .eventTracking, dequeue: false)?.type == .leftMouseDragged else { return false }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            performDrag(with: event)
        } else {
            // A drag delivered directly to the app has no WindowServer mouse tracking session.
            let anchor = event.locationInWindow
            while let drag = nextEvent(matching: [.leftMouseDragged, .leftMouseUp],
                                       until: .distantFuture, inMode: .eventTracking, dequeue: true),
                  drag.type == .leftMouseDragged {
                let point = convertPoint(toScreen: drag.locationInWindow)
                setFrameOrigin(NSPoint(x: point.x - anchor.x, y: point.y - anchor.y))
            }
        }
        return true
    }
}

public final class LightAppWindow: NSWindow {
    public override func sendEvent(_ event: NSEvent) {
        if let chrome = contentView as? LightAppWindowChrome,
           handleTitlebarDrag(event, in: chrome.header.convert(chrome.header.bounds, to: nil)) { return }
        super.sendEvent(event)
    }
}

/// Shared by native light apps and the Web container. Business views stay below the header.
public final class LightAppWindowChrome: Surface {
    public static let titlebarHeight: CGFloat = 44
    public static let buttonSize = NSSize(width: 32, height: 30)
    public let settingsButton: ActionButton
    public let folderButton: ActionButton?
    let header = LightAppTitlebar(Style.adaptive(0xF5F6F8, 0x25303D, clearSky: 0xFFFFFF, minimal: (0xFFFFFF, 0x2F2F2F)))
    private let caption = label("", size: 12, weight: .medium)
    private let businessView: NSView

    public static func settingsButton(english: Bool, action: @escaping () -> Void) -> ActionButton {
        let button = iconButton("settings", action: action)
        button.setAccessibilityIdentifier("light-app.settings")
        updateSettingsLabel(button, english: english)
        return button
    }

    private static func iconButton(_ glyph: String, action: @escaping () -> Void) -> ActionButton {
        let button = ActionButton("", symbol: glyph, action: action)
        button.iconOnly = true; button.glyphSize = 16
        button.widthAnchor.constraint(equalToConstant: buttonSize.width).isActive = true
        button.heightAnchor.constraint(equalToConstant: buttonSize.height).isActive = true
        return button
    }

    public static func updateSettingsLabel(_ button: ActionButton, english: Bool) {
        button.toolTip = english ? "Open this app’s settings" : "打开当前轻应用设置"
        button.setAccessibilityLabel(button.toolTip)
    }

    @discardableResult
    public static func install(in window: LightAppWindow, content: NSView, english: Bool,
                               settings: @escaping () -> Void, folder: (() -> Void)? = nil) -> LightAppWindowChrome {
        if !(window.contentView is LightAppWindowChrome) {
            let size = window.contentLayoutRect.size, minimum = window.minSize
            let previousInset = window.frame.height - size.height
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
            window.setContentSize(NSSize(width: size.width, height: size.height + titlebarHeight))
            window.minSize = NSSize(width: minimum.width, height: minimum.height + titlebarHeight - previousInset)
        }
        let chrome = LightAppWindowChrome(content: content, english: english, settings: settings, folder: folder)
        chrome.frame = CGRect(origin: .zero, size: window.contentRect(forFrameRect: window.frame).size)
        window.contentView = chrome
        chrome.update(english: english)
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        return chrome
    }

    private init(content: NSView, english: Bool, settings: @escaping () -> Void, folder: (() -> Void)?) {
        businessView = content
        settingsButton = Self.settingsButton(english: english, action: settings)
        folderButton = folder.map { Self.iconButton("folder", action: $0) }
        super.init(Style.canvas)
        autoresizingMask = [.width, .height]
        header.setAccessibilityIdentifier("light-app.titlebar")
        caption.alignment = .center; caption.maximumNumberOfLines = 1
        caption.lineBreakMode = .byTruncatingTail
        let actions = stack([folderButton, settingsButton].compactMap { $0 }, vertical: false, spacing: 8)
        addSubview(header); addSubview(content)
        header.autoresizingMask = [.width, .minYMargin]
        content.autoresizingMask = [.width, .height]
        content.translatesAutoresizingMaskIntoConstraints = true
        for view in [caption, actions] { view.translatesAutoresizingMaskIntoConstraints = false; header.addSubview(view) }
        let separator = Surface(Style.line); separator.translatesAutoresizingMaskIntoConstraints = false; header.addSubview(separator)
        NSLayoutConstraint.activate([
            caption.centerXAnchor.constraint(equalTo: header.centerXAnchor), caption.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            caption.widthAnchor.constraint(lessThanOrEqualTo: header.widthAnchor, multiplier: 0.5),
            caption.trailingAnchor.constraint(lessThanOrEqualTo: actions.leadingAnchor, constant: -12),
            actions.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -12), actions.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            separator.leadingAnchor.constraint(equalTo: header.leadingAnchor), separator.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: header.bottomAnchor), separator.heightAnchor.constraint(equalToConstant: 1)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override func layout() {
        super.layout()
        header.frame = CGRect(x: 0, y: bounds.height - Self.titlebarHeight, width: bounds.width, height: Self.titlebarHeight)
        businessView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - Self.titlebarHeight))
    }

    public func update(english: Bool) {
        caption.stringValue = window?.title ?? ""
        Self.updateSettingsLabel(settingsButton, english: english)
        folderButton?.toolTip = english ? "Open recordings folder" : "打开录音目录"
        folderButton?.setAccessibilityLabel(folderButton?.toolTip)
    }

    /// Only the inherited development channel can inspect or exercise window chrome.
    public static func handleTest(_ request: Message, channel: Channel) -> Bool {
        guard request.action == "window.chrome.test", ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1" else { return false }
        func find(_ view: NSView, _ identifiers: [String]) -> NSButton? {
            if let button = view as? NSButton, identifiers.contains(button.accessibilityIdentifier()) { return button }
            return view.subviews.lazy.compactMap { find($0, identifiers) }.first
        }
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView.flatMap { find($0, ["light-app.settings", "recorder.settings"]) } != nil }),
              let root = window.contentView, let settings = find(root, ["light-app.settings", "recorder.settings"]) else {
            channel.send(Message("error", id: request.id, ["code": "window_not_found"])); return true
        }
        root.superview?.layoutSubtreeIfNeeded()
        let frame = settings.convert(settings.bounds, to: root)
        var values = ["window": String(window.windowNumber), "title": window.title, "width": String(Double(root.bounds.width)),
                      "height": String(Double(root.bounds.height)), "titlebarHeight": String(Double((root as? LightAppWindowChrome)?.header.frame.height ?? 0)),
                      "buttonWidth": String(Double(frame.width)), "buttonHeight": String(Double(frame.height)),
                      "buttonX": String(Double(frame.minX)), "buttonY": String(Double(frame.minY)),
                      "text": settings.title, "tooltip": settings.toolTip ?? "", "level": String(window.level.rawValue)]
        if let folder = find(root, ["recorder.open-folder"]) {
            let folderFrame = folder.convert(folder.bounds, to: root)
            values["folderGap"] = String(Double(frame.minX - folderFrame.maxX))
            values["folderY"] = String(Double(folderFrame.minY))
        }
        if let path = request.values["export"], let view = root.superview,
           let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        if request.values["click"] == "settings" { settings.performClick(nil) }
        channel.send(Message("window.chrome", id: request.id, values)); return true
    }
}

final class LightAppTitlebar: Surface {
    override var mouseDownCanMoveWindow: Bool { true }
    override func layout() { super.layout(); centerWindowButtons() }
    override func setFrameOrigin(_ origin: NSPoint) { super.setFrameOrigin(origin); centerWindowButtons() }
    private func centerWindowButtons() {
        guard let window, !window.styleMask.contains(.fullScreen),
              let titlebar = window.standardWindowButton(.closeButton)?.superview, let parent = titlebar.superview else { return }
        let frame = convert(bounds, to: parent)
        titlebar.setFrameOrigin(NSPoint(x: titlebar.frame.minX, y: frame.minY))
        titlebar.setFrameSize(NSSize(width: titlebar.frame.width, height: frame.height))
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(type) else { continue }
            let center = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: titlebar)
            button.setFrameOrigin(NSPoint(x: button.frame.minX, y: center.y - button.frame.height / 2))
        }
    }
}
