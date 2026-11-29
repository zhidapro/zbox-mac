import XCTest
import AVFoundation
@testable import RecorderCore

final class AudioSynchronizationTests: XCTestCase {
    func testRepeatedFractionalFramePausesDoNotAccumulateRoundingError() throws {
        let timeline = AudioTimeline(mixing: true) { _ in }
        timeline.begin(at: 100)
        for index in 0..<1000 {
            let start = 100 + Double(index) * 0.03
            if index > 0 { timeline.resume(at: start) }
            try timeline.pause(at: start + 0.0100125)
        }
        try timeline.finish()
        XCTAssertEqual(timeline.frames, 480_600)
    }

    func testDelayedBufferSpanningPauseAndResumeOnlyMixesActiveTime() throws {
        var output: [Float] = []
        let timeline = AudioTimeline(mixing: true) { output += $0 }
        timeline.begin(at: 100)
        try timeline.append([Float](repeating: 0.4, count: 5760), at: 100)
        try timeline.pause(at: 100.025)
        timeline.resume(at: 100.03)
        try timeline.append([Float](repeating: 0.4, count: 2880), at: 100.03)
        try timeline.pause(at: 100.06)
        // This single delayed microphone block straddles both pause boundaries.
        try timeline.append([Float](repeating: 0.6, count: 5760), at: 100)
        try timeline.finish()
        XCTAssertEqual(timeline.frames, 2640)
        XCTAssertEqual(output.count, 5280)
        XCTAssertTrue(output.allSatisfy { abs($0 - 0.5) < 0.0001 })
    }

    func testStopUsesExactClockBoundaryInsteadOfLastTimerTickOrBufferEnd() throws {
        var output: [Float] = []
        let timeline = AudioTimeline(mixing: true) { output += $0 }
        timeline.begin(at: 100)
        try timeline.advance(to: 100.1)
        try timeline.append([Float](repeating: 0.4, count: 19_200), at: 100)
        XCTAssertEqual(timeline.duration, 0.1, accuracy: 1.0 / 48_000)
        try timeline.pause(at: 100.123456)
        try timeline.append([Float](repeating: 0.6, count: 19_200), at: 100)
        try timeline.advance(to: 101.5) // Drain time must not extend the recording.
        try timeline.finish()
        XCTAssertEqual(timeline.frames, 5926)
        XCTAssertTrue(output.allSatisfy { abs($0 - 0.5) < 0.0001 })
    }

    func testMultipleRapidPausesKeepBothDelayedSources() throws {
        var output: [Float] = []
        let timeline = AudioTimeline(mixing: true) { output += $0 }
        timeline.begin(at: 100)
        for index in 0..<10 {
            let start = 100 + Double(index) * 0.02
            if index > 0 { timeline.resume(at: start) }
            try timeline.pause(at: start + 0.01)
        }
        try timeline.append([Float](repeating: 0.2, count: 19_200), at: 100)
        try timeline.append([Float](repeating: 0.8, count: 19_200), at: 100)
        try timeline.finish()
        XCTAssertEqual(timeline.frames, 4800)
        XCTAssertTrue(output.allSatisfy { abs($0 - 0.5) < 0.0001 })
    }

    func testResampledMonoAndStereoRemainContinuousAndAligned() throws {
        for rate in [16_000.0, 44_100.0, 48_000.0, 96_000.0] {
            for channels: AVAudioChannelCount in [1, 2] {
                let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
                let converter = try AudioSampleConverter(format: format)
                var previousEnd: Double?
                for block in 0..<100 {
                    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
                    buffer.frameLength = 1024
                    for channel in 0..<Int(channels) {
                        for i in 0..<1024 { buffer.floatChannelData![channel][i] = channel == 0 ? 0.25 : 0.75 }
                    }
                    let converted = try converter.convert(buffer, at: 100 + Double(block * 1024) / rate)
                    if let previousEnd { XCTAssertEqual(converted.time, previousEnd, accuracy: 1e-8, "\(rate) Hz resampler gap") }
                    previousEnd = converted.time + Double(converted.samples.count / 2) / 48_000
                    if block > 0 {
                        XCTAssertEqual(converted.samples[0], 0.25, accuracy: 0.001)
                        XCTAssertEqual(converted.samples[1], channels == 1 ? 0.25 : 0.75, accuracy: 0.001)
                    }
                }
            }
        }
    }

    func testResamplerDiscontinuityStartsAtNewTimestamp() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let converter = try AudioSampleConverter(format: format)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 441)!
        buffer.frameLength = 441
        _ = try converter.convert(buffer, at: 100)
        XCTAssertEqual(try converter.convert(buffer, at: 120).time, 120, accuracy: 1e-8)
    }

    func testRealResamplersMixDelayedTonesThroughPauseAndExport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("mix.caf")
        var output: [Float] = []
        let timeline = AudioTimeline(mixing: true) { output += $0 }
        let micFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let systemFormat = AudioFiles.pcm
        let mic = try AudioSampleConverter(format: micFormat), system = try AudioSampleConverter(format: systemFormat)
        func append(_ converter: AudioSampleConverter, block: Int, frequency: Double) throws {
            let format = converter.inputFormat
            let count = Int(format.sampleRate / 100)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = buffer.frameCapacity
            for i in 0..<count {
                let value = Float(sin(Double(block * count + i) * 2 * .pi * frequency / format.sampleRate)) * 0.4
                for channel in 0..<Int(format.channelCount) { buffer.floatChannelData![channel][i] = value }
            }
            let converted = try converter.convert(buffer, at: 100 + Double(block) / 100)
            try timeline.append(converted.samples, at: converted.time)
        }
        timeline.begin(at: 100)
        for block in 0..<250 {
            if block == 81 { try timeline.pause(at: 100.805) }
            if block == 111 { timeline.resume(at: 101.1075) }
            if block == 201 { try timeline.pause(at: 102.003) }
            // Buffers are delivered after their last captured sample.
            if block > 0 { try append(system, block: block - 1, frequency: 440) }
            if block >= 35 { try append(mic, block: block - 35, frequency: 880) }
            try timeline.advance(to: 100 + Double(block) / 100)
        }
        try timeline.finish()
        XCTAssertEqual(timeline.frames, 81_624)
        // Check phase against capture time, including the join after the pause.
        var maximumError: Float = 0
        for frame in 100..<timeline.frames {
            let captureFrame = frame < 38_640 ? frame : frame + 14_520
            let time = Double(captureFrame) / 48_000
            let expected = Float(sin(time * 2 * .pi * 440) + sin(time * 2 * .pi * 880)) * 0.2
            maximumError = max(maximumError, abs(output[frame * 2] - expected))
        }
        XCTAssertLessThan(maximumError, 0.001)
        do {
            let file = try AVAudioFile(forWriting: source, settings: AudioFiles.storageSettings)
            let buffer = AVAudioPCMBuffer(pcmFormat: AudioFiles.pcm, frameCapacity: AVAudioFrameCount(timeline.frames))!
            buffer.frameLength = buffer.frameCapacity
            for i in 0..<timeline.frames {
                buffer.floatChannelData![0][i] = output[i * 2]
                buffer.floatChannelData![1][i] = output[i * 2 + 1]
            }
            try file.write(from: buffer)
        }
        for format in ["wav", "m4a"] {
            let url = try AudioFiles.export(source, directory: root, format: format)
            let file = try AVAudioFile(forReading: url)
            XCTAssertEqual(Double(file.length) / file.processingFormat.sampleRate, timeline.duration, accuracy: 1.0 / 48_000)
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2400)!
            // Both frequencies must survive in the final 50 ms, after stop/drain.
            file.framePosition = file.length - 2400
            try file.read(into: buffer)
            for frequency in [440.0, 880.0] {
                var real = 0.0, imaginary = 0.0
                for i in 0..<Int(buffer.frameLength) {
                    let phase = Double(i) * 2 * .pi * frequency / 48_000
                    real += Double(buffer.floatChannelData![0][i]) * cos(phase)
                    imaginary += Double(buffer.floatChannelData![0][i]) * sin(phase)
                }
                XCTAssertGreaterThan(2 * hypot(real, imaginary) / Double(buffer.frameLength), 0.15)
            }
        }
    }

    func testThirtyMinuteTimelineDoesNotAccumulateClockDrift() throws {
        var frames = 0, markers = 0
        let timeline = AudioTimeline(mixing: true) { samples in
            for index in stride(from: 0, to: samples.count, by: 2) where samples[index] != 0 {
                XCTAssertEqual((frames + index / 2) % 48_000, 24_000)
                XCTAssertEqual(samples[index], 0.5, accuracy: 0.0001)
                markers += 1
            }
            frames += samples.count / 2
        }
        let origin = 123_456.789
        timeline.begin(at: origin)
        for second in 0..<1800 {
            let now = origin + Double(second)
            try timeline.advance(to: now + 0.8)
            try timeline.append([0.4, 0.4], at: now + 0.5)
            try timeline.append([0.6, 0.6], at: now + 0.5)
            try timeline.advance(to: now + 1)
            XCTAssertLessThanOrEqual(timeline.bufferedFrames, 48_960)
        }
        try timeline.pause(at: origin + 1800)
        try timeline.finish()
        XCTAssertEqual(frames, 86_400_000)
        XCTAssertEqual(markers, 1800)
        XCTAssertEqual(timeline.duration, 1800)
    }
}
