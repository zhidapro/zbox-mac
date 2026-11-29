import Foundation
import CoreGraphics

/// Shared by host settings and the independent recording process.
public struct RecordingSettings {
    public let saveDirectory: URL
    public let microphone: String
    public let camera: String
    public let quality: String
    public let fps: Int
    public let format: String
    public let countdown: Int
    public let durationMinutes: Double
    public let systemAudio: Bool
    public let clicks: Bool
    public let cursor: Bool
    public let keys: Bool
    public let confirmBeforeClosing: Bool
    public init(_ values: [String: String] = [:]) {
        microphone = values["microphone"] ?? "none"; camera = values["camera"] ?? "none"
        quality = ["standard", "high", "ultra"].contains(values["quality"] ?? "") ? values["quality"]! : "high"
        let rate = Int(values["fps"] ?? "") ?? 25
        fps = stride(from: 5, through: 60, by: 5).contains(rate) ? rate : 25
        format = ["mp4", "mov", "gif"].contains(values["format"] ?? "") ? values["format"]! : "mp4"
        saveDirectory = (format == "gif" ? OutputDirectory.image : .video).resolve(values["saveDirectory"])
        let delay = Int(values["countdown"] ?? "") ?? 3
        countdown = [0, 3, 5, 10].contains(delay) ? delay : 3
        let minutes = Double(values["durationMinutes"] ?? "") ?? 0
        durationMinutes = minutes.isFinite && minutes >= 0 && minutes <= 1440 ? minutes : 0
        systemAudio = values["systemAudio"] == "true"
        clicks = values["clicks"] != "false"; cursor = values["cursor"] != "false"
        keys = values["keys"] == "true"; confirmBeforeClosing = values["confirmBeforeClosing"] != "false"
    }
    public func outputSize(points: CGSize, scale: CGFloat) -> CGSize {
        let native = CGSize(width: points.width * scale, height: points.height * scale)
        let limit: CGFloat = quality == "standard" ? 1280 : quality == "high" ? 1920 : 3840
        let factor = min(1, limit / max(1, max(native.width, native.height)))
        return CGSize(width: max(2, floor(native.width * factor / 2) * 2), height: max(2, floor(native.height * factor / 2) * 2))
    }
    public static func sourceRect(_ local: CGRect, screenHeight: CGFloat) -> CGRect {
        CGRect(x: local.minX, y: screenHeight - local.maxY, width: local.width, height: local.height)
    }
}
