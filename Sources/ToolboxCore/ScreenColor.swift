import Foundation
import CoreGraphics

public struct ColorPickerSettings {
    public let format: String
    public let uppercase: Bool
    public let prefix: Bool
    public init(_ values: [String: String] = [:]) {
        format = ["hex", "rgb", "hsl"].contains(values["format"] ?? "") ? values["format"]! : "hex"
        uppercase = values["uppercase"] != "false"
        prefix = values["prefix"] != "false"
    }
}

/// Eight-bit sRGB components; capture backends convert to sRGB before constructing this value.
public struct ScreenColor: Equatable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8
    public init(red: UInt8, green: UInt8, blue: UInt8) { self.red = red; self.green = green; self.blue = blue }
    public var hex: String { String(format: "#%02X%02X%02X", Int(red), Int(green), Int(blue)) }
    public var rgb: String { "rgb(\(red), \(green), \(blue))" }
    public var hsl: String {
        let r = Double(red) / 255, g = Double(green) / 255, b = Double(blue) / 255
        let high = max(r, g, b), low = min(r, g, b), delta = high - low, light = (high + low) / 2
        var hue = 0.0
        if delta > 0 {
            if high == r { hue = (g - b) / delta }
            else if high == g { hue = (b - r) / delta + 2 }
            else { hue = (r - g) / delta + 4 }
            hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
        }
        let saturation = delta == 0 ? 0 : delta / (1 - abs(2 * light - 1))
        return "hsl(\(Int(hue.rounded()) % 360), \(Int((saturation * 100).rounded()))%, \(Int((light * 100).rounded()))%)"
    }
    public func text(_ settings: ColorPickerSettings) -> String {
        if settings.format == "rgb" { return rgb }
        if settings.format == "hsl" { return hsl }
        let value = settings.prefix ? hex : String(hex.dropFirst())
        return settings.uppercase ? value : value.lowercased()
    }
    /// Display-local AppKit points -> image pixels. Clamp edges without sampling an adjacent display.
    public static func pixel(at point: CGPoint, points: CGSize, pixels: CGSize) -> CGPoint {
        guard points.width > 0, points.height > 0, pixels.width > 0, pixels.height > 0 else { return .zero }
        return CGPoint(x: max(0, min(pixels.width - 1, floor(point.x * pixels.width / points.width))),
                       y: max(0, min(pixels.height - 1, floor((points.height - point.y) * pixels.height / points.height))))
    }
}
