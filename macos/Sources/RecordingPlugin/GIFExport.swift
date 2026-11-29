import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Stream decoded frames into ImageIO, without retaining the entire recording in memory.
func exportRecordingGIF(from source: URL, to destination: URL, fps: Int) async throws {
    let asset = AVURLAsset(url: source)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw NSError(domain: "Recording", code: 2) }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? NSError(domain: "Recording", code: 3) }
    // Count first so the GIF destination has an exact frame count (variable frame rate is allowed).
    var count = 0
    while let sample = output.copyNextSampleBuffer() { count += CMSampleBufferGetNumSamples(sample) }
    guard reader.status == .completed, count > 0 else { throw reader.error ?? NSError(domain: "Recording", code: 4) }
    let second = try AVAssetReader(asset: asset)
    let frames = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    second.add(frames)
    guard second.startReading(), let gif = CGImageDestinationCreateWithURL(destination as CFURL, UTType.gif.identifier as CFString, count, nil) else { throw NSError(domain: "Recording", code: 5) }
    CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let context = CIContext()
    var pending = frames.copyNextSampleBuffer()
    while let sample = pending {
        pending = frames.copyNextSampleBuffer()
        let delay = pending.map { CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp($0) - CMSampleBufferGetPresentationTimeStamp(sample)) } ?? (1 / Double(fps))
        try autoreleasepool {
            guard let pixel = CMSampleBufferGetImageBuffer(sample), let image = context.createCGImage(CIImage(cvPixelBuffer: pixel), from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pixel), height: CVPixelBufferGetHeight(pixel))) else { throw NSError(domain: "Recording", code: 6) }
            CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: max(0.01, delay)]] as CFDictionary)
        }
    }
    guard second.status == .completed, CGImageDestinationFinalize(gif) else { throw second.error ?? NSError(domain: "Recording", code: 7) }
}
