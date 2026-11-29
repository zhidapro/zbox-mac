import AppKit
import Carbon
import ToolboxUI

final class Hotkeys {
    var handler: EventHandlerRef?
    var refs: [UInt32: EventHotKeyRef] = [:]
    var actions: [UInt32: () -> Void] = [:]
    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &key)
            Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue().actions[key.id]?()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    @discardableResult
    func bind(id: UInt32, code: UInt32, flags: NSEvent.ModifierFlags, action: @escaping () -> Void) -> Bool {
        let mask = flags.intersection([.command, .control, .option, .shift])
        var carbon: UInt32 = 0
        if mask.contains(.command) { carbon |= UInt32(cmdKey) }; if mask.contains(.control) { carbon |= UInt32(controlKey) }
        if mask.contains(.option) { carbon |= UInt32(optionKey) }; if mask.contains(.shift) { carbon |= UInt32(shiftKey) }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(code, carbon, EventHotKeyID(signature: 0x5A484441, id: id), GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        unbind(id); refs[id] = ref; actions[id] = action; return true
    }
    func unbind(_ id: UInt32) { if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }; actions[id] = nil }
    deinit { refs.values.forEach { UnregisterEventHotKey($0) }; if let handler { RemoveEventHandler(handler) } }
}

extension Binding {
    var displayTitle: String {
        guard let key = ShortcutField.keyNames[code] else { return display }
        let modifiers = NSEvent.ModifierFlags(rawValue: flags)
        let prefix = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { modifiers.contains($0.0) }.map { $0.1 }
        return (prefix + [key]).joined(separator: " ")
    }
}

final class ShortcutField: NSTextField {
    static let keyNames: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        49: "Space", 51: "⌫", 117: "⌦", 36: "↩", 76: "Enter", 48: "Tab", 53: "Esc",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "PgUp", 121: "PgDn", 114: "Help"
    ]
    var saved: ((UInt16, NSEvent.ModifierFlags, String) -> Bool)?
    var cleared: (() -> Void)?
    var captureChanged: ((Bool) -> Void)?
    var hasShortcut = true
    private(set) var capturing = false { didSet { captureChanged?(capturing) } }
    override var acceptsFirstResponder: Bool { true }
    init(_ value: String) {
        super.init(frame: .zero); stringValue = value; isEditable = false; isSelectable = false; isBezeled = false; drawsBackground = false
        focusRingType = .none; alignment = .center; widthAnchor.constraint(equalToConstant: 180).isActive = true
        heightAnchor.constraint(equalToConstant: 38).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        Style.surface.setFill(); outline.fill(); (capturing ? Style.blue : Style.line).setStroke(); outline.stroke()
        let keys = capturing ? ["请按组合键…"] : hasShortcut ? stringValue.split(separator: " ").map(String.init) : [stringValue]
        var x: CGFloat = 10
        for key in keys {
            let font = NSFont.systemFont(ofSize: 12, weight: .medium)
            let size = (key as NSString).size(withAttributes: [.font: font]); let width = size.width + 12
            let rect = CGRect(x: x, y: 7, width: width, height: 24)
            if capturing || hasShortcut {
                let chip = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
                Style.canvas.setFill(); chip.fill(); Style.line.setStroke(); chip.stroke()
            }
            (key as NSString).draw(at: CGPoint(x: x + 6, y: (bounds.height - size.height) / 2), withAttributes: [.font: font, .foregroundColor: Style.secondary]); x += width + 5
        }
        Assets.draw("edit", in: CGRect(x: bounds.width - 25, y: 11, width: 16, height: 16), color: Style.muted)
    }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); capturing = true; needsDisplay = true }
    override func resignFirstResponder() -> Bool { capturing = false; needsDisplay = true; return super.resignFirstResponder() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { window?.makeFirstResponder(nil); return }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty && [51, 117].contains(event.keyCode) {
            window?.makeFirstResponder(nil); cleared?(); return
        }

        guard Self.keyNames[event.keyCode]?.hasPrefix("F") == true || !flags.intersection([.command, .option, .control]).isEmpty else { return }
        let key = Self.keyNames[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? "\(event.keyCode)"
        if saved?(event.keyCode, flags, key) == true { window?.makeFirstResponder(nil) }
    }
}
