import AppKit
import ToolboxUI

final class LevelView: NSView {
    var levels = [CGFloat](repeating: 0, count: 64)
    func update(_ level: Float, recording: Bool) {
        if recording { levels.removeFirst(); levels.append(CGFloat(level)); needsDisplay = true }
    }
    override func draw(_ dirtyRect: NSRect) {
        Style.line.setStroke()
        let baseline = NSBezierPath(); baseline.move(to: CGPoint(x: 0, y: bounds.midY)); baseline.line(to: CGPoint(x: bounds.width, y: bounds.midY)); baseline.stroke()
        Style.accent.setFill()
        for (i, level) in levels.enumerated() {
            let height = max(3, min(1, level) * (bounds.height - 8))
            NSBezierPath(roundedRect: CGRect(x: CGFloat(i) * bounds.width / 64, y: (bounds.height - height) / 2, width: 3, height: height), xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}
final class TransportButton: NSButton {
    var primary = false
    var invoke: (() -> Void)?
    init(_ title: String, primary: Bool = false) {
        super.init(frame: .zero); self.title = title; self.primary = primary
        target = self; action = #selector(pressed); isBordered = false; setButtonType(.momentaryPushIn)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func pressed() { invoke?() }
    override var acceptsFirstResponder: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
        (primary ? Style.accent.withAlphaComponent(isEnabled ? 1 : 0.35) : Style.canvas).setFill(); circle.fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: isEnabled ? (primary ? Style.primaryInk : Style.ink) : Style.muted]
        let size = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attributes)
        if window?.firstResponder === self { Style.accent.setStroke(); circle.lineWidth = 2; circle.stroke() }
    }
}
final class RecorderView: NSView {
    let time = label("00:00.00", size: 62), subtitle = label("", size: 12, secondary: true)
    let wave = LevelView(), sourceLabel = label("", size: 11, secondary: true)
    let source = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: nil, action: nil)
    let device = label("", size: 11, secondary: true)
    let start = TransportButton("●", primary: true), pause = TransportButton("Ⅱ"), stop = TransportButton("■")
    let startLabel = label("", size: 11, secondary: true), pauseLabel = label("", size: 11, secondary: true), stopLabel = label("", size: 11, secondary: true)
    let meter = label("−60 dB", size: 9, secondary: true), meterEnd = label("0 dB", size: 9, secondary: true)
    var sourceChanged: ((String) -> Void)?
    var retrySave: (() -> Void)?
    lazy var retry = ActionButton("") { [weak self] in self?.retrySave?() }
    override init(frame: NSRect) {
        super.init(frame: frame)
        [time, subtitle, wave, sourceLabel, source, device, start, pause, stop, startLabel, pauseLabel, stopLabel, meter, meterEnd, retry].forEach(addSubview)
        time.font = .monospacedDigitSystemFont(ofSize: 62, weight: .regular)
        [time, subtitle].forEach { $0.isEditable = false; $0.isSelectable = false; $0.focusRingType = .none }
        [time, subtitle, device, startLabel, pauseLabel, stopLabel].forEach { $0.alignment = .center }
        source.segmentCount = 3; source.target = self; source.action = #selector(selectSource)
        source.setAccessibilityIdentifier("recorder.source")
        start.setAccessibilityIdentifier("recorder.start"); pause.setAccessibilityIdentifier("recorder.pause-toggle"); stop.setAccessibilityIdentifier("recorder.stop")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    @objc private func selectSource() { sourceChanged?(["mic", "system", "both"][source.selectedSegment]) }
    override func draw(_ dirtyRect: NSRect) { Style.surface.setFill(); bounds.fill() }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true; subviews.forEach { $0.needsDisplay = true } }
    override func layout() {
        super.layout()
        let width = bounds.width, inner = width - 56
        time.frame = CGRect(x: 20, y: 48, width: width - 40, height: 80)
        subtitle.frame = CGRect(x: 28, y: 130, width: inner, height: 38)
        wave.frame = CGRect(x: 28, y: 166, width: inner, height: 56)
        meter.frame = CGRect(x: 28, y: 228, width: 50, height: 16)
        meterEnd.frame = CGRect(x: width - 58, y: 228, width: 30, height: 16)
        sourceLabel.frame = CGRect(x: 28, y: 254, width: inner, height: 20)
        source.frame = CGRect(x: 28, y: 278, width: inner, height: 32)
        for i in 0..<3 { source.setWidth((inner - 8) / 3, forSegment: i) }
        device.frame = CGRect(x: 28, y: 314, width: inner, height: 30)
        for (i, control) in [start, pause, stop].enumerated() {
            let x = width / 2 + CGFloat(i - 1) * 110 - 30
            control.frame = CGRect(x: x, y: 350, width: 60, height: 60)
            [startLabel, pauseLabel, stopLabel][i].frame = CGRect(x: x - 23, y: 412, width: 106, height: 36)
        }
        retry.frame = CGRect(x: 28, y: 450, width: min(inner, retry.intrinsicContentSize.width), height: 32)
    }
}
