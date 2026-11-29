import AppKit
import ToolboxUI

private enum CalendarToolbar {
    static func draw(_ frame: NSRect, in view: NSView, title: String, font: NSFont,
                     highlighted: Bool, enabled: Bool = true, accent: Bool = false, menu: Bool = false) {
        let rect = frame.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 11, yRadius: 11)
        (accent ? Style.soft : highlighted ? Style.adaptive(0xE8EFF8, 0x364559, minimal: (0xF1F1F1, 0x383838)) : Style.adaptive(0xFFFFFF, 0x293647, minimal: (0xFFFFFF, 0x2F2F2F))).setFill()
        path.fill()
        (accent ? Style.blue.withAlphaComponent(0.2) : Style.adaptive(0xDEE6F0, 0x415065, minimal: (0xDEDEDE, 0x424242))).setStroke()
        path.lineWidth = 1; path.stroke()
        if view.window?.firstResponder === view {
            Style.blue.setStroke(); path.lineWidth = 2; path.stroke()
        }
        let color = (accent ? Style.blue : Style.ink).withAlphaComponent(enabled ? 1 : 0.3)
        if title == "‹" || title == "›" {
            let direction: CGFloat = title == "‹" ? -1 : 1
            let arrow = NSBezierPath()
            arrow.move(to: CGPoint(x: rect.midX - direction * 2, y: rect.midY - 4))
            arrow.line(to: CGPoint(x: rect.midX + direction * 2, y: rect.midY))
            arrow.line(to: CGPoint(x: rect.midX - direction * 2, y: rect.midY + 4))
            arrow.lineWidth = 1.8; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
            color.setStroke(); arrow.stroke()
        } else {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = menu ? .left : .center; paragraph.lineBreakMode = .byTruncatingTail
            let label = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
            label.draw(in: NSRect(x: rect.minX + 14, y: rect.midY - label.size().height / 2,
                                 width: rect.width - (menu ? 40 : 28), height: label.size().height))
        }
        if menu {
            let arrow = NSBezierPath(), x = rect.maxX - 18, y = rect.midY
            arrow.move(to: CGPoint(x: x - 3.5, y: y - 1.5)); arrow.line(to: CGPoint(x: x, y: y + 2))
            arrow.line(to: CGPoint(x: x + 3.5, y: y - 1.5))
            arrow.lineWidth = 1.5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
            Style.secondary.setStroke(); arrow.stroke()
        }
    }
}

final class CalendarMenu: NSPopUpButton {
    init() {
        super.init(frame: .zero, pullsDown: false)
        cell = CalendarMenuCell(textCell: "", pullsDown: false)
        focusRingType = .none
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
}

private final class CalendarMenuCell: NSPopUpButtonCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        CalendarToolbar.draw(cellFrame, in: controlView, title: title, font: font ?? .systemFont(ofSize: 15),
                             highlighted: isHighlighted, enabled: isEnabled, menu: true)
    }
}

final class CalendarToolbarButton: NSButton {
    var accent = false
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        CalendarToolbar.draw(bounds, in: self, title: title, font: .systemFont(ofSize: 15, weight: .medium),
                             highlighted: isHighlighted, enabled: isEnabled, accent: accent)
    }
}
