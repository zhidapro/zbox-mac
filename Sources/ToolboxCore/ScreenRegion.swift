import CoreGraphics
import Foundation

/// One selected rectangle in AppKit screen coordinates, never an arbitrary event.
public enum ScreenRegion {
    public static func encode(_ rect: CGRect) -> [String: String] {
        ["x": String(Double(rect.minX)), "y": String(Double(rect.minY)),
         "width": String(Double(rect.width)), "height": String(Double(rect.height))]
    }

    public static func decode(_ values: [String: String], displays: [CGRect]) -> CGRect? {
        guard values.count == 4, let x = Double(values["x"] ?? ""), let y = Double(values["y"] ?? ""),
              let w = Double(values["width"] ?? ""), let h = Double(values["height"] ?? ""),
              [x, y, w, h].allSatisfy(\.isFinite), w >= 2, h >= 2 else { return nil }
        let region = CGRect(x: x, y: y, width: w, height: h)
        return displays.contains(where: { $0.contains(region) }) ? region : nil
    }
}
