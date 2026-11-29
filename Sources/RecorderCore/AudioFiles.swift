import Foundation
import AVFoundation

public enum AudioFiles {
    public static let pcm = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    public static var storageSettings: [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
         AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false]
    }
    public static func export(_ source: URL, directory: URL, format: String) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = DateFormatter(); stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let name = "录音-" + stamp.string(from: Date()) + "-" + UUID().uuidString.prefix(8)
        let target = directory.appendingPathComponent(name).appendingPathExtension(format)
        let temporary = directory.appendingPathComponent("." + name + ".partial").appendingPathExtension(format)
        do {
            let input = try AVAudioFile(forReading: source)
            guard input.length > 0 else { throw RecorderFailure.noAudio }
            let settings: [String: Any] = format == "wav"
                ? [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
                : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000]
            // Scope closes the encoder/container before committing the final filename.
            do {
                let output = try AVAudioFile(forWriting: temporary, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 4096)!
                while input.framePosition < input.length {
                    try input.read(into: buffer)
                    guard buffer.frameLength > 0 else { break }
                    try output.write(from: buffer)
                }
            }
            try manager.moveItem(at: temporary, to: target)
            return target
        } catch {
            try? manager.removeItem(at: temporary)
            throw error // The recoverable CAF is never deleted here.
        }
    }
}
