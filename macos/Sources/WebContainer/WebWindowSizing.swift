import AppKit

enum WebWindowSizing {
    static func initialFrame(_ frame: CGRect, screen: CGRect, visible: CGRect, minimumHeight: CGFloat, fraction: CGFloat) -> CGRect {
        let width = min(frame.width, visible.width)
        let height = min(visible.height, max(minimumHeight, screen.height * fraction))
        return CGRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
    }
}
