import AppKit
import AVFoundation
import ToolboxUI

/// Visible overlays are captured by ScreenCaptureKit; selection/control panels are excluded.
final class RecordingOverlays {
    var cameraSession: AVCaptureSession?
    var cameraWindow: NSPanel?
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
    func close() {
        cameraSession?.stopRunning(); cameraSession = nil
        cameraWindow?.close(); cameraWindow = nil
    }
}
