import AppKit
import SwiftUI

/// Use the same system font cascade for Chinese, Latin and shortcuts in both the host and light apps.
public struct ZBoxTextStyle {
    public let font: NSFont
    public let color: NSColor
    public var swiftUIFont: SwiftUI.Font { SwiftUI.Font(font) }

    init(_ size: CGFloat, _ weight: NSFont.Weight = .regular, color: NSColor = Style.ink) {
        font = .systemFont(ofSize: size, weight: weight)
        self.color = color
    }

    public static let display = ZBoxTextStyle(28, .semibold)
    public static let pageTitle = ZBoxTextStyle(24, .semibold)
    public static let windowTitle = ZBoxTextStyle(20, .semibold)
    public static let sectionTitle = ZBoxTextStyle(17, .semibold)
    public static let headline = ZBoxTextStyle(15, .medium)
    public static let rowTitle = ZBoxTextStyle(14, .medium)
    public static let reading = ZBoxTextStyle(14)
    public static let subtitle = ZBoxTextStyle(14, color: Style.secondary)
    public static let body = ZBoxTextStyle(13)
    public static let detail = ZBoxTextStyle(13, color: Style.secondary)
    public static let control = ZBoxTextStyle(13, .medium)
    public static let tableHeader = ZBoxTextStyle(13, .medium, color: Style.secondary)
    public static let caption = ZBoxTextStyle(12, color: Style.secondary)
    public static let badge = ZBoxTextStyle(12, .medium)
}

public func label(_ text: String, _ style: ZBoxTextStyle) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: text)
    field.font = style.font
    field.textColor = style.color
    return field
}
