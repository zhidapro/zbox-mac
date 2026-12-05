import XCTest
import AVFoundation
@testable import RecorderCore

final class RecorderTests: XCTestCase {
    func testPauseRetainsTheDelayedMicrophoneTail() throws {
        var output: [Float] = []
        let timeline = AudioTimeline(mixing: true) { output += $0 }
        timeline.begin(at: 100)
        try timeline.append([Float](repeating: 0.4, count: 9600), at: 100)
        try timeline.advance(to: 100.1)
        try timeline.pause()
        // Captured before pause, delivered after the system-audio callback.
        try timeline.append([Float](repeating: 0.6, count: 9600), at: 100)
        try timeline.finish()
        XCTAssertEqual(output.count, 9600)
        XCTAssertTrue(output.allSatisfy { abs($0 - 0.5) < 0.0001 })
    }

    func testBufferStraddlingStartKeepsItsRecordedPortion() throws {
        var output: [Float] = []
        let timeline = AudioTimeline(mixing: false) { output += $0 }
        timeline.begin(at: 100)
        try timeline.append([Float](repeating: 0.7, count: 1920), at: 99.99)
        try timeline.advance(to: 100.01)
        try timeline.finish()
        XCTAssertEqual(output.count, 960)
        XCTAssertTrue(output.allSatisfy { abs($0 - 0.7) < 0.0001 })
    }

    func testExcessivelyDelayedSourceIsNotSilentlyDiscarded() throws {
        let timeline = AudioTimeline(mixing: true) { _ in }
        timeline.begin(at: 100)
        try timeline.advance(to: 101.5)
        XCTAssertThrowsError(try timeline.append([Float](repeating: 0.6, count: 960), at: 100.1))
    }

    func testTimestampMixAndPauseRemoveWallTime() throws {
        var output: [Float] = []
        let timeline = AudioTimeline(mixing: true) { output += $0 }
        try timeline.append([Float](repeating: 0.4, count: 9600), at: 100)
        try timeline.append([Float](repeating: 0.6, count: 9600), at: 100)
        try timeline.pause()
        XCTAssertEqual(timeline.duration, 0.1, accuracy: 1.0 / 48_000)
        try timeline.append([Float](repeating: 1, count: 9600), at: 101)
        XCTAssertEqual(timeline.duration, 0.1, accuracy: 1.0 / 48_000)
        timeline.resume(at: 120)
        try timeline.append([Float](repeating: 1, count: 9600), at: 119) // stale queued buffer
        try timeline.append([Float](repeating: 0.2, count: 9600), at: 120)
        try timeline.append([Float](repeating: 0.4, count: 9600), at: 120)
        try timeline.finish()
        XCTAssertEqual(timeline.frames, 9600)
        XCTAssertTrue(output.prefix(9600).allSatisfy { abs($0 - 0.5) < 0.0001 })
        XCTAssertTrue(output.suffix(9600).allSatisfy { abs($0 - 0.3) < 0.0001 })
    }
    func testTwoSourceArrivalOrderAndBoundedBuffer() throws {
        var frames = 0
        let timeline = AudioTimeline(mixing: true) { data in
            frames += data.count / 2
            XCTAssertTrue(data.allSatisfy { abs($0 - 0.5) < 0.0001 })
        }
        let samples = [Float](repeating: 0.5, count: 960)
        for i in 0..<1000 {
            try timeline.append(samples, at: 10 + Double(i) / 100)
            try timeline.append(samples, at: 10 + Double(i) / 100)
            XCTAssertLessThanOrEqual(timeline.bufferedFrames, 48_960)
        }
        try timeline.finish()
        XCTAssertEqual(frames, 480_000)
    }
    func testMissingSourceDoesNotBlockAndGapIsRejected() throws {
        var output: [Float] = []
        let timeline = AudioTimeline(mixing: true) { output += $0 }
        try timeline.append([Float](repeating: 0.8, count: 115_200), at: 100)
        XCTAssertGreaterThan(timeline.frames, 0)
        XCTAssertThrowsError(try timeline.append([0.1, 0.1], at: 200))
        try timeline.finish()
        XCTAssertTrue(output.allSatisfy { abs($0 - 0.4) < 0.0001 })
    }
    func testClipsNonfiniteAndOutOfRangeSamples() throws {
        var output: [Float] = []
        let timeline = AudioTimeline(mixing: false) { output += $0 }
        try timeline.append([2, -2, .infinity, .nan], at: 1)
        try timeline.finish()
        XCTAssertEqual(output, [1, -1, 0, 0])
    }
    func testSilenceKeepsTimeAndPauseSkipsSilence() throws {
        var output: [Float] = []
        let timeline = AudioTimeline(mixing: false) { output += $0 }
        timeline.begin(at: 10)
        try timeline.advance(to: 11)
        try timeline.pause()
        XCTAssertEqual(timeline.duration, 1, accuracy: 1.0 / 48_000)
        timeline.resume(at: 20)
        try timeline.advance(to: 20.5)
        try timeline.finish()
        XCTAssertEqual(timeline.frames, 72_000)
        XCTAssertTrue(output.allSatisfy { $0 == 0 })
    }
    func testSettingsFallbacks() {
        let defaults = RecorderSettings(["source": "invalid", "format": "mp3", "saveDirectory": "../tmp"])
        XCTAssertEqual(defaults.source, "both"); XCTAssertEqual(defaults.format, "m4a")
        XCTAssertEqual(defaults.directory.path, FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("zBox/audio").path)
        XCTAssertEqual(RecorderSettings(["saveDirectory": "/tmp/自定义录音"]).directory.path, "/tmp/自定义录音")
        XCTAssertEqual(RecorderSettings(["saveDirectory": "relative"]).directory, defaults.directory)
        XCTAssertFalse(defaults.confirmBeforeClosing)
        XCTAssertTrue(RecorderSettings(["confirmBeforeClosing": "true"]).confirmBeforeClosing)
        XCTAssertFalse(RecorderSettings(["confirmBeforeClosing": "false"]).confirmBeforeClosing)
        XCTAssertEqual(defaults.afterSave, "none")
        XCTAssertEqual(RecorderSettings(["afterSave": "invalid"]).afterSave, "none")
        for action in ["none", "finder", "reminder"] { XCTAssertEqual(RecorderSettings(["afterSave": action]).afterSave, action) }
    }
    func testEitherDelayedSourceIsMixedWithoutLosingSamples() throws {
        for (fastFrequency, slowFrequency, delay) in [(440.0, 880.0, 35), (880.0, 440.0, 80)] {
            var output: [Float] = []
            let timeline = AudioTimeline(mixing: true) { output += $0 }
            timeline.begin(at: 100)
            func tone(_ frequency: Double, frame: Int) -> [Float] {
                (frame..<(frame + 480)).flatMap { index in
                    let value = Float(sin(Double(index) * 2 * .pi * frequency / 48_000)) * 0.4
                    return [value, value]
                }
            }
            // Independently delivered sources can lag in either direction.
            for block in 0..<(100 + delay) {
                if block < 100 { try timeline.append(tone(fastFrequency, frame: block * 480), at: 100 + Double(block) / 100) }
                if block >= delay { try timeline.append(tone(slowFrequency, frame: (block - delay) * 480), at: 100 + Double(block - delay) / 100) }
                try timeline.advance(to: 100 + Double(block + 1) / 100)
                XCTAssertEqual(timeline.duration, Double(block + 1) / 100, accuracy: 0.0001)
                XCTAssertLessThanOrEqual(timeline.bufferedFrames, 48_960)
            }
            try timeline.finish()
            for frame in 0..<48_000 {
                let expected = Float(sin(Double(frame) * 2 * .pi * 440 / 48_000) + sin(Double(frame) * 2 * .pi * 880 / 48_000)) * 0.2
                if abs(output[frame * 2] - expected) > 0.0001 { XCTFail("A delayed source sample was discarded at frame \(frame)"); break }
            }
        }
    }
    func testExportsAndDoesNotOverwriteOrLoseRecoveryFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("pending.caf")
        do {
            let file = try AVAudioFile(forWriting: source, settings: AudioFiles.storageSettings)
            let buffer = AVAudioPCMBuffer(pcmFormat: AudioFiles.pcm, frameCapacity: 48_000)!
            buffer.frameLength = 48_000
            for i in 0..<48_000 {
                buffer.floatChannelData![0][i] = Float(sin(Double(i) / 48_000 * 440 * 2 * .pi) + sin(Double(i) / 48_000 * 880 * 2 * .pi)) * 0.2
                buffer.floatChannelData![1][i] = buffer.floatChannelData![0][i]
            }
            try file.write(from: buffer)
        }
        for format in ["wav", "m4a"] {
            let output = try AudioFiles.export(source, directory: root.appendingPathComponent("中文 path"), format: format)
            let audio = try AVAudioFile(forReading: output)
            XCTAssertEqual(audio.processingFormat.sampleRate, 48_000)
            XCTAssertEqual(audio.processingFormat.channelCount, 2)
            XCTAssertEqual(Double(audio.length), 48_000, accuracy: 2048)
            let decoded = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))!
            try audio.read(into: decoded)
            let count = Int(decoded.frameLength)
            for frequency in [440.0, 880.0] {
                var real = 0.0, imaginary = 0.0
                for i in 0..<count {
                    let phase = Double(i) * 2 * .pi * frequency / 48_000
                    real += Double(decoded.floatChannelData![0][i]) * cos(phase)
                    imaginary += Double(decoded.floatChannelData![0][i]) * sin(phase)
                }
                XCTAssertGreaterThan(2 * hypot(real, imaginary) / Double(count), 0.15, "Missing \(frequency) Hz in \(format)")
            }
            let other = try AudioFiles.export(source, directory: output.deletingLastPathComponent(), format: format)
            XCTAssertNotEqual(output, other); XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        }
        let blocked = root.appendingPathComponent("not-a-folder"); try Data([1]).write(to: blocked)
        XCTAssertThrowsError(try AudioFiles.export(source, directory: blocked, format: "wav"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }
}
