import AVFoundation
import Foundation

/// Keep the completed recording until a smaller, full-resolution export is safely committed.
func optimizeRecording(at source: URL) async {
    let candidate = source.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(source.pathExtension)")
    defer { try? FileManager.default.removeItem(at: candidate) }
    do {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHEVCHighestQuality) else { return }
        let fileType: AVFileType = source.pathExtension == "mov" ? .mov : .mp4
        guard session.supportedFileTypes.contains(fileType) else { return }
        session.shouldOptimizeForNetworkUse = true
        try await session.export(to: candidate, as: fileType)
        try Task.checkCancellation()
        let originalSize = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let compactSize = try candidate.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard compactSize > 0, compactSize < originalSize else { return }
        let compact = AVURLAsset(url: candidate)
        guard let before = try await asset.loadTracks(withMediaType: .video).first,
              let after = try await compact.loadTracks(withMediaType: .video).first,
              try await before.load(.naturalSize) == after.load(.naturalSize),
              try await before.load(.preferredTransform) == after.load(.preferredTransform),
              abs(try await asset.load(.duration).seconds - compact.load(.duration).seconds) < 0.1,
              try await asset.loadTracks(withMediaType: .audio).count == compact.loadTracks(withMediaType: .audio).count else { return }
        try Task.checkCancellation()
        _ = try FileManager.default.replaceItemAt(source, withItemAt: candidate)
    } catch {
        // Compression is optional. An unsupported encoder, cancellation or full disk must not lose the recording.
    }
}
