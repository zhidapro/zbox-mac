import Foundation
import ToolboxCore

public struct RecorderSettings {
    public let source: String
    public let format: String
    public let microphone: String
    public let directory: URL
    public let confirmBeforeClosing: Bool
    public let afterSave: String
    public init(_ values: [String: String] = [:]) {
        source = ["mic", "system", "both"].contains(values["source"] ?? "") ? values["source"]! : "both"
        format = values["format"] == "wav" ? "wav" : "m4a"
        microphone = values["microphone"] ?? "default"
        directory = OutputDirectory.audio.resolve(values["saveDirectory"])
        confirmBeforeClosing = values["confirmBeforeClosing"] != "false"
        afterSave = ["none", "finder", "reminder"].contains(values["afterSave"] ?? "") ? values["afterSave"]! : "none"
    }
}

public enum RecorderFailure: Error, LocalizedError {
    case invalidAudio, discontinuity, noAudio, lateAudio, missingMicrophone
    public var errorDescription: String? {
        switch self {
        case .invalidAudio: return "Invalid audio format / 音频格式无效"
        case .discontinuity: return "Audio capture was interrupted / 音频采集已中断"
        case .noAudio: return "No audio was captured / 尚未采集到音频"
        case .lateAudio: return "Audio arrived too late to remain synchronized / 音频到达过晚，无法保持同步，录音已中断"
        case .missingMicrophone: return "No microphone audio buffers were received / 未收到麦克风音频，请检查输入设备"
        }
    }
}

/// A bounded, timestamp-aligned PCM accumulator. Call only on the audio queue.
/// Keep capture-time segments across pause/resume so delayed callbacks can still
/// fill their original positions, while paused audio never enters the file.
public final class AudioTimeline {
    public static let rate = 48_000
    private struct Segment {
        let start: Double
        let elapsed: Double
        var base: Int { Int((elapsed * Double(AudioTimeline.rate)).rounded()) }
        var stop: Double?
    }
    private let gain: Float
    public let holdbackSeconds: Double
    private let sink: ([Float]) throws -> Void
    private var blocks: [Int: [Float]] = [:]
    private var segments: [Segment] = []
    private var clockDriven = false
    private var end = 0
    private var cursor = 0
    public private(set) var paused = false
    public private(set) var frames = 0
    public var duration: Double { Double(end) / Double(Self.rate) }
    public var bufferedFrames: Int { blocks.count * 480 }
    public init(mixing: Bool, sink: @escaping ([Float]) throws -> Void) {
        gain = mixing ? 0.5 : 1
        holdbackSeconds = mixing ? 1 : 0.15
        self.sink = sink
    }

    private func frameOffset(_ seconds: Double) throws -> Int {
        let value = seconds * Double(Self.rate)
        guard value.isFinite, abs(value) < Double(Int.max / 4) else { throw RecorderFailure.discontinuity }
        return Int(value.rounded())
    }
    public func append(_ stereo: [Float], at time: Double) throws {
        guard time.isFinite, stereo.count % 2 == 0, stereo.count <= Self.rate * 4 else { throw RecorderFailure.invalidAudio }
        if segments.isEmpty { segments = [Segment(start: time, elapsed: 0)] }
        let count = stereo.count / 2
        for segment in segments {
            let start = try frameOffset(segment.elapsed + (time - segment.start))
            let first = max(0, segment.base - start)
            let last = try segment.stop.map { min(count, try frameOffset(segment.elapsed + ($0 - segment.start)) - start) } ?? count
            guard first < last else { continue }
            guard start + first >= cursor else { throw RecorderFailure.lateAudio }
            guard start + last <= end + Self.rate * 2 else { throw RecorderFailure.discontinuity }
            for frame in first..<last {
                let position = start + frame
                let key = position / 480, index = (position % 480) * 2
                if blocks[key] == nil { blocks[key] = [Float](repeating: 0, count: 960) }
                blocks[key]![index] += stereo[frame * 2] * gain
                blocks[key]![index + 1] += stereo[frame * 2 + 1] * gain
            }
            if !clockDriven { end = max(end, start + last) }
        }
        try flush(until: max(cursor, end - Int(holdbackSeconds * Double(Self.rate))))
    }
    private func flush(until limit: Int) throws {
        while cursor < limit {
            let key = cursor / 480, offset = cursor % 480, count = min(480 - offset, limit - cursor)
            let block = blocks[key] ?? [Float](repeating: 0, count: 960)
            let samples = block[(offset * 2)..<((offset + count) * 2)].map { min(1, max(-1, $0.isFinite ? $0 : 0)) }
            try sink(samples)
            cursor += count; frames += count
            if cursor % 480 == 0 { blocks[key] = nil }
        }
        // Retain one closed segment to diagnose late audio, plus uncommitted ones.
        while segments.count > 1, segments[1].base < cursor { segments.removeFirst() }
    }
    public func begin(at time: Double) {
        segments = [Segment(start: time, elapsed: 0)]
        clockDriven = true
    }
    public func advance(to time: Double) throws {
        guard !paused, let segment = segments.last else { return }
        let position = try frameOffset(segment.elapsed + max(0, time - segment.start))
        guard position <= end + Self.rate * 2 else { throw RecorderFailure.discontinuity }
        end = max(end, position)
        try flush(until: max(cursor, end - Int(holdbackSeconds * Double(Self.rate))))
    }
    public func pause(at time: Double? = nil) throws {
        guard !paused, let segment = segments.last else { return }
        if let time { try advance(to: time) }
        // Retain fractional frames between segments; round only the total time.
        segments[segments.count - 1].stop = time ?? (segment.start + Double(end) / Double(Self.rate) - segment.elapsed)
        for key in blocks.keys where key * 480 >= end { blocks[key] = nil }
        if end % 480 != 0, blocks[end / 480] != nil {
            for index in ((end % 480) * 2)..<960 { blocks[end / 480]![index] = 0 }
        }
        paused = true
        // Do not flush here: the other source may still be delivering this tail.
    }
    public func resume(at time: Double) {
        guard paused, let segment = segments.last, let stop = segment.stop else { return }
        segments.append(Segment(start: time, elapsed: segment.elapsed + (stop - segment.start)))
        paused = false
    }
    public func finish() throws { try flush(until: end); blocks.removeAll(); paused = true }
}
