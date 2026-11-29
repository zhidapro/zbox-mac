import AppKit
import AVFoundation
import Carbon
import ToolboxUI

/// Visible overlays are captured by ScreenCaptureKit; selection/control panels are excluded.
final class RecordingOverlays {
    var cameraSession: AVCaptureSession?
    var cameraWindow: NSPanel?
    var keyWindow: NSPanel?
    var keyMonitor: Any?
    var localMonitor: Any?
    var keyGeneration = 0
    func startCamera(_ device: AVCaptureDevice, in region: CGRect) throws {
        let session = AVCaptureSession(); session.sessionPreset = .medium
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw NSError(domain: "Recording", code: 1, userInfo: [NSLocalizedDescriptionKey: "摄像头当前不可用 / Camera unavailable"]) }
        session.addInput(input)
        let width = min(200, region.width * 0.3), height = min(150, region.height * 0.3)
        let panel = NSPanel(contentRect: CGRect(x: region.maxX - width - 8, y: region.minY + 8, width: width, height: height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false; panel.level = .floating; panel.isReleasedWhenClosed = false; panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSView(frame: CGRect(origin: .zero, size: panel.frame.size)); view.wantsLayer = true
        let preview = AVCaptureVideoPreviewLayer(session: session); preview.videoGravity = .resizeAspectFill; preview.frame = view.bounds
        view.layer?.addSublayer(preview); panel.contentView = view
        cameraSession = session; cameraWindow = panel
        session.startRunning(); panel.orderFrontRegardless()
    }
    func startKeys(in region: CGRect) {
        let panel = NSPanel(contentRect: CGRect(x: region.midX - min(150, region.width / 2), y: region.minY + 12, width: min(300, region.width), height: 44), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.level = .floating; panel.ignoresMouseEvents = true
        panel.backgroundColor = .clear; panel.isOpaque = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = Surface(NSColor.black.withAlphaComponent(0.75), radius: 10)
        let text = label("", size: 20, weight: .medium); text.textColor = .white; text.alignment = .center
        fill(text, in: surface, inset: 8); panel.contentView = surface; keyWindow = panel
        let show: (NSEvent) -> Void = { [weak self, weak panel, weak text] event in
            guard let self, !IsSecureEventInputEnabled() else { panel?.orderOut(nil); return }
            let flags = event.modifierFlags
            var value = flags.contains(.control) ? "⌃" : ""
            if flags.contains(.option) { value += "⌥" }; if flags.contains(.shift) { value += "⇧" }; if flags.contains(.command) { value += "⌘" }
            let names: [UInt16: String] = [36: "↵", 48: "⇥", 49: "Space", 51: "⌫", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑"]
            value += names[event.keyCode] ?? String((event.charactersIgnoringModifiers ?? "").prefix(12)).uppercased()
            text?.stringValue = value; panel?.orderFrontRegardless(); self.keyGeneration += 1
            let generation = self.keyGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self, weak panel] in if self?.keyGeneration == generation { panel?.orderOut(nil) } }
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: show)
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in show(event); return event }
    }
    func close() {
        cameraSession?.stopRunning(); cameraSession = nil
        cameraWindow?.close(); cameraWindow = nil; keyWindow?.close(); keyWindow = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }; keyMonitor = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }; localMonitor = nil
        keyGeneration += 1
    }
}
