import AppKit
import ApplicationServices
import ToolboxCore
import ToolboxUI

/// Owns only the green-button entry point; geometry and history stay in WindowArranger.
final class LayoutHover {
    weak var app: DesktopActions?
    private var timer: Timer?
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var anchor: NSPanel?
    private lazy var popover = NSPopover()
    private var target: AXUIElement?
    private var button: AXUIElement?
    private var targetFrame = CGRect.zero
    private var entered: TimeInterval = 0
    private var outside: TimeInterval?
    private var suppressedUntil: TimeInterval = 0
    private var dismissedButtonFrame: CGRect?
    private var lastPoint: CGPoint?
    private var lastHitCheck: TimeInterval = 0
    private var session = UUID()
    private var usageOpen = false
    private var rows: [LayoutMenuButton] = []
    private(set) var enabled = false
    var visible: Bool { popover.isShown }
    var targetPID: pid_t { var pid: pid_t = 0; if let target { AXUIElementGetPid(target, &pid) }; return pid }

    init(app: DesktopActions) { self.app = app }
    deinit { stop() }

    func start() {
        guard !enabled, app?.hoverPermitted == true else { return }
        enabled = true
        session = UUID()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification),
                               (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier == getpid() { return }
                self?.dismiss()
            }))
        }
    }
    // Mouse and Escape dismissal only need events while the pointer is over a green button or menu.
    private func monitorDismissal() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in self?.handle(event) }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let escape = self?.visible == true && event.type == .keyDown && event.keyCode == 53
            self?.handle(event); return escape ? nil : event
        }) { monitors.append(monitor) }
    }
    func stop() {
        guard enabled else { return }
        enabled = false; timer?.invalidate(); timer = nil
        dismissedButtonFrame = nil
        dismiss()
        observers.forEach { $0.0.removeObserver($0.1) }; observers.removeAll()
    }
    func dismiss() {
        monitors.forEach(NSEvent.removeMonitor); monitors.removeAll()
        if usageOpen { app?.hoverUsage(open: false); usageOpen = false }
        if anchor != nil { popover.close() }
        rows.removeAll(); anchor?.close(); anchor = nil
        target = nil; button = nil; outside = nil; lastPoint = nil
    }
    private func handle(_ event: NSEvent) {
        guard target != nil else { return }
        if [.leftMouseDown, .rightMouseDown].contains(event.type), anchor?.frame.contains(NSEvent.mouseLocation) == true { return }
        if event.type == .keyDown || event.type == .scrollWheel || !menuContains(NSEvent.mouseLocation) {
            dismissedButtonFrame = anchor?.frame
            suppressedUntil = ProcessInfo.processInfo.systemUptime + 0.5; dismiss()
        }
    }
    private func menuContains(_ point: CGPoint) -> Bool {
        visible && popover.contentViewController?.view.window?.frame.contains(point) == true
    }
    private func cocoa(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY, width: rect.width, height: rect.height)
    }
    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        guard app?.hoverPermitted == true else { stop(); return }
        guard now >= suppressedUntil, !NSEvent.modifierFlags.contains(.command) else { dismiss(); return }
        let point = NSEvent.mouseLocation
        if let dismissedButtonFrame {
            guard !dismissedButtonFrame.contains(point) else { return }
            self.dismissedButtonFrame = nil
        }
        if let target, let button, let anchor {
            guard let rect = AXAccess.rect(button), let frame = AXAccess.rect(target),
                  WindowLayout.close(frame, targetFrame), cocoa(rect) == anchor.frame,
                  (AXAccess.value(target, kAXMinimizedAttribute) as? Bool) != true,
                  (AXAccess.value(target, "AXFullScreen") as? Bool) != true else { dismiss(); return }
            if anchor.frame.insetBy(dx: -2, dy: -2).contains(point) || menuContains(point) {
                outside = nil
                if !visible, now - entered >= 0.18 { showMenu() }
            } else {
                if outside == nil { outside = now }
                // Grace period lets the pointer cross from the button to the popover.
                if now - outside! > 0.35 { dismiss() }
            }
            return
        }
        guard NSEvent.pressedMouseButtons == 0, point != lastPoint || now - lastHitCheck > 0.5 else { return }
        lastPoint = point; lastHitCheck = now
        let system = AXUIElementCreateSystemWide(); AXUIElementSetMessagingTimeout(system, 0.1)
        var hit: AXUIElement?
        let quartz = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
        guard AXUIElementCopyElementAtPosition(system, Float(quartz.x), Float(quartz.y), &hit) == .success, let hit,
              (AXAccess.value(hit, kAXRoleAttribute) as? String) == kAXButtonRole,
              (AXAccess.value(hit, kAXEnabledAttribute) as? Bool) != false else { return }
        let subrole = AXAccess.value(hit, kAXSubroleAttribute) as? String
        guard subrole == kAXFullScreenButtonSubrole || subrole == kAXZoomButtonSubrole else { return }
        var window = AXAccess.element(hit, kAXWindowAttribute)
        var ancestor: AXUIElement? = hit
        for _ in 0..<12 where window == nil {
            ancestor = ancestor.flatMap { AXAccess.element($0, kAXParentAttribute) }
            if let ancestor, (AXAccess.value(ancestor, kAXRoleAttribute) as? String) == kAXWindowRole { window = ancestor }
        }
        guard let window, let rect = AXAccess.rect(hit), let frame = AXAccess.rect(window),
              rect.width > 0, rect.height > 0, rect.contains(quartz),
              (AXAccess.value(window, "AXFullScreen") as? Bool) != true else { return }
        var pid: pid_t = 0; AXUIElementGetPid(window, &pid)
        guard pid != getpid() else { return }
        target = window; button = hit; targetFrame = frame; entered = now
        // Cover only the hit button while hovering, so AppKit's native hover menu does
        // not appear behind ours. Never change global/private macOS preferences.
        let panel = NSPanel(contentRect: cocoa(rect), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = NSColor.white.withAlphaComponent(0.001); panel.hasShadow = false
        panel.acceptsMouseMovedEvents = true
        panel.level = .popUpMenu; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = GreenButtonAnchor(frame: panel.contentView!.bounds)
        view.forward = { [weak self] event in
            guard let self else { return }
            suppressedUntil = ProcessInfo.processInfo.systemUptime + 0.6
            dismissedButtonFrame = anchor?.frame
            let right = event.type == .rightMouseUp
            let point = event.cgEvent?.location ?? quartz
            let flags = event.cgEvent?.flags ?? []
            let count = event.clickCount
            dismiss()
            // A copied NSEvent retains our anchor's WindowServer target. Create a
            // fresh click after mouse-up and removal, preserving modifiers/count.
            let current = session
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                // A drag off the button or a newly overlapping window must never
                // turn the user's release into a click on an unrelated control.
                var next: AXUIElement?
                guard let self, enabled, session == current, app?.hoverPermitted == true,
                      app?.accessibilityGranted == true, rect.contains(point),
                      AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &next) == .success,
                      let next, CFEqual(hit, next), AXAccess.rect(hit) == rect else { return }
                for type in right ? [CGEventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
                    let click = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: right ? .right : .left)
                    click?.flags = flags; click?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
                    click?.post(tap: .cghidEventTap)
                }
            }
        }
        panel.contentView = view; anchor = panel; panel.orderFrontRegardless()
        monitorDismissal()
        // Re-hit-test the stationary pointer against the new anchor so the original
        // button receives mouse-exit and cancels its pending native hover menu.
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: quartz, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    private func showMenu() {
        guard let app, let target, let anchor, let view = anchor.contentView else { return }
        let groups = [["left", "right", "top", "bottom"], ["topLeft", "topRight", "bottomLeft", "bottomRight"], ["maximize", "center", "restore"], ["previous", "next"]]
        let body = stack([], spacing: 2)
        for (index, group) in groups.enumerated() {
            if index > 0 {
                let line = NSBox(); line.boxType = .separator; body.addArrangedSubview(line)
                line.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -12).isActive = true
                body.setCustomSpacing(6, after: line)
                if body.arrangedSubviews.count > 1 { body.setCustomSpacing(6, after: body.arrangedSubviews[body.arrangedSubviews.count - 2]) }
            }
            for action in group {
                let row = LayoutMenuButton(action: action, title: DesktopPanel.title(action, translate: app.t), invoke: { [weak self] in self?.perform(action) })
                rows.append(row)
                if action == "previous" || action == "next" { row.isEnabled = NSScreen.screens.count > 1 }
                if action == "restore" { row.isEnabled = app.arranger.histories.contains { CFEqual($0.window, target) && WindowLayout.close($0.last, targetFrame) } }
                body.addArrangedSubview(row); row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
            }
        }
        let controller = NSViewController(); controller.view = NSView(frame: CGRect(x: 0, y: 0, width: 220, height: 426))
        fill(body, in: controller.view, inset: 8)
        controller.preferredContentSize = CGSize(width: 220, height: body.fittingSize.height + 16)
        popover.contentViewController = controller; popover.contentSize = controller.preferredContentSize
        popover.behavior = .applicationDefined; popover.animates = false
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        usageOpen = true; app.hoverUsage(open: true)
    }
    private func perform(_ action: String) {
        guard let app, let target else { return }
        suppressedUntil = ProcessInfo.processInfo.systemUptime + 0.5; dismiss()
        let current = session
        app.arrange { [weak self, weak app] in
            guard let self, let app else { return }
            let permitted = {
                self.enabled && self.session == current && app.hoverPermitted && app.accessibilityGranted
            }
            do {
                guard try await app.arranger.perform(action, window: target, permitted: permitted) != nil, permitted() else { return }
                var pid: pid_t = 0; AXUIElementGetPid(target, &pid)
                NSRunningApplication(processIdentifier: pid)?.activate(options: [])
                AXUIElementPerformAction(target, kAXRaiseAction as CFString)
            } catch is CancellationError { return }
            catch {
                _ = presentReminder(title: app.t("无法排列窗口", "Cannot arrange window"), message: error.localizedDescription, primary: app.t("知道了", "OK"))
            }
        }
    }
    func inspectForTesting() throws -> [String: String] {
        guard ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1" else { throw WireError.invalid }
        var values = ["enabled": String(enabled), "visible": String(visible), "trusted": String(app?.accessibilityGranted == true), "targetPID": String(targetPID)]
        if let target { values["targetTitle"] = AXAccess.value(target, kAXTitleAttribute) as? String ?? "" }
        if let view = popover.contentViewController?.view, visible {
            if let window = view.window { values["windowNumber"] = String(window.windowNumber) }
            for row in rows {
                let r = row.window!.convertToScreen(row.convert(row.bounds, to: nil))
                values[row.layout] = "\(r.midX),\((NSScreen.screens.first?.frame.maxY ?? 0) - r.midY)"
                values[row.layout + ".enabled"] = String(row.isEnabled)
            }
        }
        return values
    }
}

private final class GreenButtonAnchor: NSView {
    var forward: ((NSEvent) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { forward?(event) }
    override func rightMouseUp(with event: NSEvent) { forward?(event) }
}

private final class LayoutMenuButton: NSButton {
    let layout: String
    let invoke: () -> Void
    private var hovering = false
    init(action: String, title: String, invoke: @escaping () -> Void) {
        layout = action; self.invoke = invoke; super.init(frame: .zero)
        self.title = title; isBordered = false; target = self; self.action = #selector(selectLayout)
        font = .systemFont(ofSize: 13); setAccessibilityLabel(title)
        heightAnchor.constraint(equalToConstant: 27).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func selectLayout() { invoke() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let selected = isEnabled && (hovering || isHighlighted)
        if selected { NSColor.selectedContentBackgroundColor.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill() }
        let ink: NSColor = !isEnabled ? .disabledControlTextColor : selected ? .white : .labelColor
        let icon = CGRect(x: 9, y: (bounds.height - 14) / 2, width: 22, height: 14)
        ink.withAlphaComponent(0.18).setFill(); NSBezierPath(roundedRect: icon, xRadius: 3, yRadius: 3).fill()
        ink.setFill()
        if layout == "center" {
            NSBezierPath(roundedRect: icon.insetBy(dx: 7, dy: 3), xRadius: 1, yRadius: 1).fill()
        } else if ["previous", "next", "restore"].contains(layout) {
            let glyph = ["previous": "←", "next": "→", "restore": "↩"][layout]! as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: ink]
            let size = glyph.size(withAttributes: attributes)
            glyph.draw(at: CGPoint(x: icon.midX - size.width / 2, y: icon.midY - size.height / 2), withAttributes: attributes)
        } else {
            // Geometry uses top-left coordinates; NSButton drawing is flipped too.
            let r = WindowLayout.frame(layout, current: icon, work: icon)
            NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
        }
        (title as NSString).draw(at: CGPoint(x: 41, y: (bounds.height - 16) / 2), withAttributes: [.font: font!, .foregroundColor: ink])
    }
}
