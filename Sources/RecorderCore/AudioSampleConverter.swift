import AVFoundation

/// Streaming conversion preserves the timestamp of buffered resampler output.
/// Call on the same serial queue as AudioTimeline, including during pauses.
public final class AudioSampleConverter {
    public let inputFormat: AVAudioFormat
    private let converter: AVAudioConverter
    private var inputFrames = 0
    private var outputFrames = 0
    private var expectedInputTime: Double?

    public init(format: AVAudioFormat) throws {
        inputFormat = format
        guard let converter = AVAudioConverter(from: format, to: AudioFiles.pcm) else { throw RecorderFailure.invalidAudio }
        self.converter = converter
    }

    public func convert(_ input: AVAudioPCMBuffer, at time: Double) throws -> (samples: [Float], time: Double) {
        guard time.isFinite, input.format == inputFormat else { throw RecorderFailure.invalidAudio }
        if let expectedInputTime, abs(time - expectedInputTime) > 2 / inputFormat.sampleRate {
            converter.reset(); inputFrames = 0; outputFrames = 0
        }
        let bufferedSeconds = Double(inputFrames) / inputFormat.sampleRate - Double(outputFrames) / AudioFiles.pcm.sampleRate
        let outputTime = time - bufferedSeconds
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * AudioFiles.pcm.sampleRate / inputFormat.sampleRate)) + 512
        let output = AVAudioPCMBuffer(pcmFormat: AudioFiles.pcm, frameCapacity: capacity)!
        var supplied = false, error: NSError?
        let result = converter.convert(to: output, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true; status.pointee = .haveData; return input
        }
        if let error { throw error }
        guard result != .error else { throw RecorderFailure.invalidAudio }
        inputFrames += Int(input.frameLength)
        outputFrames += Int(output.frameLength)
        expectedInputTime = time + Double(input.frameLength) / inputFormat.sampleRate
        var stereo = [Float](repeating: 0, count: Int(output.frameLength) * 2)
        for i in 0..<Int(output.frameLength) {
            stereo[i * 2] = output.floatChannelData![0][i]
            stereo[i * 2 + 1] = output.floatChannelData![1][i]
        }
        return (stereo, outputTime)
    }
}
