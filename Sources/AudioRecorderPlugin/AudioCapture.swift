@preconcurrency import AVFoundation
import ScreenCaptureKit
import RecorderCore

final class AudioCapture: NSObject, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "zbox.recorder.audio", qos: .userInitiated)
    private var stream: SCStream?
    private var session: AVCaptureSession?
    private var sessionObservers: [NSObjectProtocol] = []
    private var file: AVAudioFile?
    private var timeline: AudioTimeline?
    private var inputFrames: [String: Int] = [:]
    private var audioDiagnostics: [String: Double] = [:]
    var sourceFrames: [String: String] { queue.sync { inputFrames.mapValues(String.init).merging(audioDiagnostics.mapValues { String($0) }) { _, value in value } } }
    private var converters: [String: AudioSampleConverter] = [:]
    private var startedAt: Double?
    private var stopping = false
    private var captureError: Error?
    private var clock: DispatchSourceTimer?
    private var failureSent = false
    private var finalSeconds = 0.0
    private var meter: Float = 0
    private var lastInput = ProcessInfo.processInfo.systemUptime
    var onFailure: ((Error) -> Void)?
    let temporary: URL
    init(temporary: URL) { self.temporary = temporary }

    func start(_ settings: RecorderSettings) async throws {
        file = try AVAudioFile(forWriting: temporary, settings: AudioFiles.storageSettings)
        timeline = AudioTimeline(mixing: settings.source == "both") { [weak self] samples in
            guard let self, let file else { return }
            let buffer = AVAudioPCMBuffer(pcmFormat: AudioFiles.pcm, frameCapacity: AVAudioFrameCount(samples.count / 2))!
            buffer.frameLength = buffer.frameCapacity
            for frame in 0..<Int(buffer.frameLength) {
                buffer.floatChannelData![0][frame] = samples[frame * 2]
                buffer.floatChannelData![1][frame] = samples[frame * 2 + 1]
            }
            try file.write(from: buffer)
        }
        if settings.source == "mic" {
            guard let device = settings.microphone == "default" ? AVCaptureDevice.default(for: .audio) : AVCaptureDevice(uniqueID: settings.microphone) else { throw RecorderFailure.discontinuity }
            let session = AVCaptureSession(), input = try AVCaptureDeviceInput(device: device), output = AVCaptureAudioDataOutput()
            guard session.canAddInput(input), session.canAddOutput(output) else { throw RecorderFailure.invalidAudio }
            session.addInput(input); session.addOutput(output); output.setSampleBufferDelegate(self, queue: queue)
            self.session = session
            sessionObservers.append(NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error ?? RecorderFailure.discontinuity
                self?.queue.async { self?.fail(error) }
            })
            sessionObservers.append(NotificationCenter.default.addObserver(forName: AVCaptureSession.didStopRunningNotification, object: session, queue: nil) { [weak self] _ in
                self?.queue.async { if self?.stopping == false { self?.fail(RecorderFailure.discontinuity) } }
            })
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { session.startRunning(); continuation.resume() }
            }
            guard session.isRunning else { throw RecorderFailure.discontinuity }
        } else {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { throw RecorderFailure.discontinuity }
            let configuration = SCStreamConfiguration()
            configuration.width = 2; configuration.height = 2
            configuration.minimumFrameInterval = CMTime(seconds: 1, preferredTimescale: 600)
            configuration.capturesAudio = true; configuration.excludesCurrentProcessAudio = true
            configuration.sampleRate = 48_000; configuration.channelCount = 2
            configuration.captureMicrophone = settings.source == "both"
            if settings.source == "both", settings.microphone != "default" { configuration.microphoneCaptureDeviceID = settings.microphone }
            let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration, delegate: self)
            self.stream = stream
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            if settings.source == "both" { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
            try Task.checkCancellation()
            try await stream.startCapture()
        }
        queue.sync {
            let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            startedAt = now
            timeline?.begin(at: now)
            audioDiagnostics["startHostTime"] = now
            let clock = DispatchSource.makeTimerSource(queue: queue)
            clock.schedule(deadline: .now(), repeating: .milliseconds(20))
            clock.setEventHandler { [weak self] in
                guard let self, !self.failureSent else { return }
                do {
                    let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
                    try self.timeline?.advance(to: now)
                    if settings.source != "system", self.timeline?.paused == false,
                       now - (self.startedAt ?? now) > 3, self.inputFrames["mic"] == nil {
                        throw RecorderFailure.missingMicrophone
                    }
                } catch { self.fail(error) }
            }
            self.clock = clock; clock.resume()
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio || type == .microphone else { return }
        consume(sampleBuffer, source: type == .audio ? "system" : "mic", clock: stream.synchronizationClock)
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        consume(sampleBuffer, source: "mic", clock: session?.synchronizationClock)
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { queue.async { if !self.stopping { self.fail(error) } } }

    private func consume(_ sample: CMSampleBuffer, source: String, clock: CMClock?) {
        guard let timeline, startedAt != nil, !failureSent else { return }
        do {
            guard sample.isValid, let description = sample.formatDescription else { throw RecorderFailure.invalidAudio }
            let format = AVAudioFormat(cmAudioFormatDescription: description)
            let count = sample.numSamples
            guard count > 0, count < Int(format.sampleRate * 2) else { return }
            let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            input.frameLength = AVAudioFrameCount(count)
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: input.mutableAudioBufferList) == noErr else { throw RecorderFailure.invalidAudio }
            guard let clock else { throw RecorderFailure.discontinuity }
            let time = CMSyncConvertTime(sample.presentationTimeStamp, from: clock, to: CMClockGetHostTimeClock()).seconds
            if converters[source]?.inputFormat != format { converters[source] = try AudioSampleConverter(format: format) }
            guard let converter = converters[source] else { throw RecorderFailure.invalidAudio }
            let converted = try converter.convert(input, at: time)
            let stereo = converted.samples, length = stereo.count / 2
            guard length > 0 else { return }
            inputFrames[source, default: 0] += length
            let rms = sqrt(stereo.reduce(Float(0)) { $0 + $1 * $1 } / Float(stereo.count))
            audioDiagnostics[source + "MaxRMS"] = max(audioDiagnostics[source + "MaxRMS"] ?? 0, Double(rms))
            let lag = CMClockGetTime(CMClockGetHostTimeClock()).seconds - time
            audioDiagnostics[source + "MaxLag"] = max(audioDiagnostics[source + "MaxLag"] ?? -Double.infinity, lag)
            audioDiagnostics[source + "MinLag"] = min(audioDiagnostics[source + "MinLag"] ?? Double.infinity, lag)
            meter = timeline.paused ? 0 : min(1, rms * 4)
            lastInput = ProcessInfo.processInfo.systemUptime
            try timeline.append(stereo, at: converted.time)
        } catch { fail(error) }
    }
    private func fail(_ error: Error) {
        guard !failureSent else { return }; failureSent = true; captureError = error
        DispatchQueue.main.async { [weak self] in self?.onFailure?(error) }
    }
    func pause() throws {
        try queue.sync { try timeline?.pause(at: CMClockGetTime(CMClockGetHostTimeClock()).seconds); meter = 0 }
    }
    func resume() { queue.sync { timeline?.resume(at: CMClockGetTime(CMClockGetHostTimeClock()).seconds) } }
    var metrics: (seconds: Double, level: Float) { queue.sync { (timeline?.duration ?? finalSeconds, ProcessInfo.processInfo.systemUptime - lastInput < 0.5 ? meter : 0) } }
    func stop() async throws {
        let drain = queue.sync { () -> Double in
            stopping = true; clock?.cancel(); clock = nil
            do { try timeline?.pause(at: CMClockGetTime(CMClockGetHostTimeClock()).seconds) } catch { fail(error) }
            return startedAt != nil && !failureSent ? timeline?.holdbackSeconds ?? 0 : 0
        }
        // Keep capture callbacks alive through the holdback window. The timeline
        // clips at stop time, so draining cannot add recording or paused time.
        if drain > 0 {
            await withCheckedContinuation { continuation in
                queue.asyncAfter(deadline: .now() + drain) { continuation.resume() }
            }
        }
        var stopError: Error?
        if let stream { do { try await stream.stopCapture() } catch { stopError = error } }
        sessionObservers.forEach { NotificationCenter.default.removeObserver($0) }; sessionObservers.removeAll()
        if let session {
            await withCheckedContinuation { continuation in DispatchQueue.global().async { session.stopRunning(); continuation.resume() } }
        }
        try queue.sync {
            defer { file = nil; timeline = nil; converters.removeAll(); startedAt = nil; self.stream = nil; self.session = nil }
            finalSeconds = timeline?.duration ?? finalSeconds
            try timeline?.finish()
            if let captureError { throw captureError }
        }
        if let stopError { throw stopError }
    }
}
