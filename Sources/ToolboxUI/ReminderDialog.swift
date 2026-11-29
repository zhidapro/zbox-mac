import AppKit

private final class ReminderPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { NSApp.stopModal(withCode: .cancel) }
}
private var activeReminders = Set<String>()

public func centerDialog(_ dialog: NSWindow, relativeTo window: NSWindow? = nil) {
    let candidates = [window, NSApp.mainWindow].compactMap { $0 } + (NSApp.orderedWindows + NSApp.windows).filter { $0.canBecomeMain }
    guard let parent = candidates.first(where: { $0 !== dialog && $0.isVisible && !$0.isMiniaturized }) else {
        dialog.center(); return
    }
    dialog.setFrameOrigin(NSPoint(x: parent.frame.midX - dialog.frame.width / 2,
                                 y: parent.frame.maxY - parent.frame.height / 3 - dialog.frame.height / 2))
}

public func presentReminder(title: String, message: String, primary: String, secondary: String? = nil, accessory: NSView? = nil) -> Bool {
    let key = title + "\n" + message
    guard activeReminders.insert(key).inserted else { return false }
    defer { activeReminders.remove(key) }
    let panel = ReminderPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
    panel.title = title; panel.isReleasedWhenClosed = false; panel.backgroundColor = Style.surface
    panel.level = .screenSaver
    let heading = label(title, size: 17, weight: .semibold), body = label(message, secondary: true)
    let keep = ActionButton(primary, primary: true) { NSApp.stopModal(withCode: .cancel) }
    var buttons = [keep]
    if let secondary { buttons.insert(ActionButton(secondary) { NSApp.stopModal(withCode: .OK) }, at: 0) }
    let width = ceil(max(112, buttons.map { $0.intrinsicContentSize.width }.max() ?? 112))
    buttons.forEach { $0.widthAnchor.constraint(equalToConstant: width).isActive = true; $0.heightAnchor.constraint(equalToConstant: 32).isActive = true }
    let actions = stack([NSView()] + buttons, vertical: false, spacing: 10)
    let content = stack([heading, body] + (accessory.map { [$0] } ?? []) + [actions], spacing: 8); content.setCustomSpacing(20, after: accessory ?? body)
    accessory?.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
    fill(content, in: panel.contentView!, inset: 24)
    for text in [heading, body] {
        text.preferredMaxLayoutWidth = 352; text.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        text.setContentCompressionResistancePriority(.required, for: .vertical)
    }
    actions.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
    panel.defaultButtonCell = keep.cell as? NSButtonCell
    panel.setContentSize(CGSize(width: 400, height: content.fittingSize.height + 48)); centerDialog(panel)
    NSApp.activate(ignoringOtherApps: true)
    // AppKit recenters an unseen window when starting its modal session.
    panel.makeKeyAndOrderFront(nil)
    defer { panel.orderOut(nil) }
    return NSApp.runModal(for: panel) == .OK
}
