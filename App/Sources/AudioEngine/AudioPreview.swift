import AVFoundation
import ZMFCore

/// Plays the live mix and doubles as the playback clock.
@MainActor final class AudioPreview {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: AudioMixer.sampleRate, channels: 2)!
    private var feeder: Task<Void, Never>?
    private var startSample = 0
    private var wallStart = 0.0
    private var audible = false

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func start(mixer: AudioMixer?, comp: Composition, from seconds: Double) {
        stop()
        startSample = Int(seconds * AudioMixer.sampleRate)
        wallStart = CACurrentMediaTime()
        guard let mixer, !mixer.sources.isEmpty else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
        } catch { return } // Silent playback on the wall clock.
        let chunk = 12000, total = Int(comp.duration * AudioMixer.sampleRate), begin = startSample, player = player, format = format
        feeder = Task.detached(priority: .userInitiated) {
            var pos = begin, primed = false
            let gate = AsyncStream<Void>.makeStream()
            var queued = 0
            var it = gate.stream.makeAsyncIterator()
            while pos < total, !Task.isCancelled {
                let n = min(chunk, total - pos), m = mixer.render(comp, from: pos, count: n)
                guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { break }
                b.frameLength = AVAudioFrameCount(n)
                for i in 0..<n { b.floatChannelData![0][i] = m.left[i]; b.floatChannelData![1][i] = m.right[i] }
                if Task.isCancelled { break }
                player.scheduleBuffer(b, completionCallbackType: .dataConsumed) { _ in gate.continuation.yield() }
                queued += 1; pos += n
                if !primed, queued == 2 || pos >= total {
                    primed = true
                    await self.begin()
                }
                // Keep about a second queued.
                while queued >= 4, !Task.isCancelled { if await it.next() == nil { break }; queued -= 1 }
            }
        }
    }

    private func begin() {
        guard engine.isRunning, !(feeder?.isCancelled ?? true) else { return }
        player.play()
        audible = true
    }

    /// Current position in seconds of composition time.
    var time: Double {
        if audible, let n = player.lastRenderTime, let p = player.playerTime(forNodeTime: n), p.sampleTime >= 0 {
            return Double(startSample) / AudioMixer.sampleRate + Double(p.sampleTime) / p.sampleRate
        }
        // Hold at the start while the first buffers render.
        if feeder != nil, !audible, CACurrentMediaTime() - wallStart < 1 { return Double(startSample) / AudioMixer.sampleRate }
        return Double(startSample) / AudioMixer.sampleRate + CACurrentMediaTime() - wallStart
    }

    func stop() {
        feeder?.cancel(); feeder = nil; audible = false
        player.stop()
        if engine.isRunning { engine.pause() }
    }
}

/// Records voiceover to a 48 kHz mono WAV-quality file.
@MainActor @Observable final class VoiceRecorder {
    private var recorder: AVAudioRecorder?
    private var timer: Task<Void, Never>?
    private(set) var isRecording = false
    private(set) var elapsed = 0.0
    private(set) var level = 0.0

    static func requestPermission() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    func start() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try s.setActive(true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Voiceover-\(UUID().uuidString.prefix(6)).wav")
        let r = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
                                                         AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false])
        r.isMeteringEnabled = true
        guard r.record() else { throw MediaError.unsupported("Recording could not start. Check that no other app is using the microphone.") }
        recorder = r; isRecording = true; elapsed = 0
        timer = Task { [weak self] in
            while !Task.isCancelled, let self, let r = self.recorder {
                r.updateMeters()
                self.elapsed = r.currentTime
                self.level = min(1, max(0, Double(r.averagePower(forChannel: 0) + 50) / 50))
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
    }

    func stop() -> URL? {
        timer?.cancel(); timer = nil
        guard let r = recorder else { return nil }
        r.stop(); recorder = nil; isRecording = false; level = 0
        return r.url
    }
}
