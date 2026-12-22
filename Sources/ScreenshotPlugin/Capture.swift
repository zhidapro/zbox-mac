import AppKit
import ScreenCaptureKit
import QuartzCore
import ToolboxCore
import ToolboxUI
import ScreenshotSupport

struct CapturedDisplay {
    let screen: NSScreen
    let image: CGImage
    let windows: [SCWindow]
}

enum CaptureBackend {
    static func content() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }
    static func displayFilter(_ screen: NSScreen, content: SCShareableContent) throws -> SCContentFilter {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw WireError.invalid }
        let excluded = content.applications.filter { $0.processID == getpid() }
        return SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
    }
    static func image(_ filter: SCContentFilter) async throws -> CGImage {
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        config.showsCursor = false; config.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
    static func orderedWindows(_ content: SCShareableContent) -> [SCWindow] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let order = info.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        let rank = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        return content.windows.filter {
            $0.windowLayer == 0 && $0.isOnScreen && $0.owningApplication?.processID != getpid()
                && $0.frame.width > 30 && $0.frame.height > 30
        }.sorted { (rank[$0.windowID] ?? Int.max) < (rank[$1.windowID] ?? Int.max) }
    }
    static func window(_ window: SCWindow) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        config.showsCursor = false; config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false; config.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class CaptureSession {
    private let tooltips = CaptureTooltips()
    var panels: [CapturePanel] = []
    var editors: [CaptureEditor] = []
    var pinOnSelection = false
    var english = false { didSet { editors.forEach { $0.english = english } } }
    var translationProvider = "youdao" { didSet { editors.forEach { $0.translationProvider = translationProvider } } }
    let effects = CaptureEffectsState(preferencesURL: ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"].map { URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("capture-preferences.json") })
    var onScrollStep: ((CGRect) -> Void)?
    var onHideHint: (() -> Void)?
    var onEffectsError: ((Error) -> Void)?
    var busy = false
    var onOutput: ((CGImage, String) -> Void)?
    var onCancel: (() -> Void)?
    var onResultClosed: ((String) -> Void)?
    var onReady: (() -> Void)?
    var onError: ((Error) -> Void)?
    var request: Message?
    private var generation = UUID()

    func begin(mode: String = "region") {
        guard !busy else { return }; busy = true
        effects.changed = { [weak self] in self?.editors.forEach { $0.refreshEffects() } }
        let current = UUID(); generation = current
        Task { @MainActor [self] in
            do {
                let screens = NSScreen.screens, content = try await CaptureBackend.content()
                let windows = CaptureBackend.orderedWindows(content)
                let displays = try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
                    for (index, screen) in screens.enumerated() {
                        let filter = try CaptureBackend.displayFilter(screen, content: content)
                        group.addTask { (index, try await CaptureBackend.image(filter)) }
                    }
                    var images: [(Int, CGImage)] = []
                    for try await image in group { images.append(image) }
                    return images.sorted { $0.0 < $1.0 }.map {
                        CapturedDisplay(screen: screens[$0.0], image: $0.1, windows: windows)
                    }
                }
                guard generation == current else { busy = false; return }
                for display in displays {
                    let panel = CapturePanel(contentRect: display.screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                    panel.level = .screenSaver; panel.isOpaque = true; panel.backgroundColor = .black
                    panel.hidesOnDeactivate = false
                    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                    panel.isReleasedWhenClosed = false; panel.acceptsMouseMovedEvents = true
                    let editor = CaptureEditor(display: display, effects: effects)
                    editor.onOutput = { [weak self] image, action in self?.onOutput?(image, action) }
                    editor.onCancel = { [weak self] in self?.cancel() }
                    editor.onResultClosed = { [weak self] action in self?.close(); self?.onResultClosed?(action) }
                    editor.onScrollStep = onScrollStep
                    editor.onHideHint = { [weak self] in self?.onHideHint?() }
                    editor.onEffectsError = { [weak self] in self?.onEffectsError?($0) }
                    editor.pinOnSelection = pinOnSelection
                    editor.english = english; editor.translationProvider = translationProvider
                    editor.setSessionVisible = { [weak self] in self?.setVisible($0) }
                    editor.mode = mode
                    if mode == "display" { editor.selection = editor.bounds }
                    panel.contentView = editor; panels.append(panel); editors.append(editor)
                    panel.orderFrontRegardless()
                    if display.screen.frame.contains(NSEvent.mouseLocation) {
                        panel.makeKey(); panel.makeFirstResponder(editor)
                        editor.updateHover(at: CGPoint(x: NSEvent.mouseLocation.x - display.screen.frame.minX,
                                                      y: NSEvent.mouseLocation.y - display.screen.frame.minY))
                    }
                    panel.displayIfNeeded()
                }
                NSApp.activate(ignoringOtherApps: true)
                tooltips.start()
                CATransaction.flush()
                busy = false
                onReady?()
            } catch { busy = false; onError?(error) }
        }
    }
    func setVisible(_ visible: Bool) {
        if visible { tooltips.start() } else { tooltips.stop() }
        for panel in panels { visible ? panel.orderFrontRegardless() : panel.orderOut(nil) }
        editors.forEach { $0.setCaptureVisible(visible) }
    }
    func cancel() { close(); onCancel?() }
    func close() {
        generation = UUID()
        tooltips.stop()
        editors.forEach { $0.closeAuxiliaryPanels() }
        panels.forEach { $0.orderOut(nil); $0.close() }
        panels.removeAll(); editors.removeAll()
    }
}
