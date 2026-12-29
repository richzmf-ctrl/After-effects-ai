import Foundation

public struct StereoBuffer: Equatable, Sendable {
    public var left: [Float]
    public var right: [Float]
    public init(left: [Float], right: [Float]) { self.left = left; self.right = right }
    public init(count: Int) { left = [Float](repeating: 0, count: count); right = left }
    public var count: Int { left.count }
}

/// Random access decoded audio at the mixer's sample rate.
public protocol PCMSource: Sendable {
    var frameCount: Int { get }
    /// Out-of-range positions must be returned as silence.
    func read(from start: Int, count: Int) -> StereoBuffer
}

public struct MemoryPCMSource: PCMSource {
    let buffer: StereoBuffer
    public init(_ b: StereoBuffer) { buffer = b }
    public var frameCount: Int { buffer.count }
    public func read(from start: Int, count: Int) -> StereoBuffer {
        var out = StereoBuffer(count: count)
        let a = max(0, start), b = min(buffer.count, start + count)
        if a < b { for i in a..<b { out.left[i - start] = buffer.left[i]; out.right[i - start] = buffer.right[i] } }
        return out
    }
}

/// Smoothed 0…1 speaking envelope sampled at `rate` Hz of source time.
public struct VoiceActivity: Sendable, Equatable {
    public static let rate = 50.0
    public var envelope: [Float]

    public init(source: PCMSource, sampleRate: Double) {
        let n = Int(sampleRate / Self.rate)
        var level: [Float] = []
        var i = 0
        while i < source.frameCount {
            let b = source.read(from: i, count: n)
            var e: Float = 0
            for k in 0..<n { let m = (b.left[k] + b.right[k]) / 2; e += m * m }
            level.append((e / Float(n)).squareRoot())
            i += n
        }
        let peak = level.max() ?? 0
        var active = level.map { peak > 0.005 && $0 > max(peak * 0.1, 0.004) }
        // Bridge pauses between words, then lead in slightly before speech.
        let bridge = Int(0.35 * Self.rate), lead = Int(0.12 * Self.rate)
        var last: Int?
        for i in active.indices where active[i] {
            if let l = last, i - l > 1, i - l <= bridge { for k in l..<i { active[k] = true } }
            last = i
        }
        let raw = active
        for i in raw.indices where raw[i] { for k in max(0, i - lead)..<i { active[k] = true } }
        var y: Float = 0
        envelope = active.map { on in
            y += ((on ? 1 : 0) - y) * (on ? 0.25 : 0.06)
            return y
        }
    }

    func value(at seconds: Double) -> Float {
        let i = Int(seconds * Self.rate)
        return i >= 0 && i < envelope.count ? envelope[i] : 0
    }
}

/// Deterministic, stateless mixdown: any range can be rendered on its own and
/// adjacent ranges join sample-exactly, so preview and export share it.
public struct AudioMixer: Sendable {
    public static let sampleRate = 48_000.0
    static let block = 64
    public var project: Project
    public var sources: [UUID: PCMSource]
    public var voice: [UUID: VoiceActivity]
    /// Gain applied to ducked layers while someone is speaking.
    public var duckGain: Float = 0.25

    public init(project: Project, sources: [UUID: PCMSource], voice: [UUID: VoiceActivity]? = nil) {
        self.project = project
        self.sources = sources
        self.voice = voice ?? [:]
        if voice == nil {
            for l in project.compositions.flatMap(\.layers) where l.isVoiceover {
                if let id = l.content.assetID, let s = sources[id], self.voice[id] == nil {
                    self.voice[id] = VoiceActivity(source: s, sampleRate: Self.sampleRate)
                }
            }
        }
    }

    public func render(_ comp: Composition, from start: Int, count: Int) -> StereoBuffer {
        var out = StereoBuffer(count: count)
        mix(comp, timeOffset: 0, rate: 1, gain: 1, start: start, into: &out, depth: 0)
        for i in 0..<count { out.left[i] = Self.softClip(out.left[i]); out.right[i] = Self.softClip(out.right[i]) }
        return out
    }

    /// Transparent below 0.8, asymptotic to 1.
    static func softClip(_ x: Float) -> Float {
        let a = abs(x)
        guard a > 0.8 else { return x }
        return (x < 0 ? -1 : 1) * (0.8 + 0.2 * tanh((a - 0.8) / 0.2))
    }

    private func mix(_ comp: Composition, timeOffset: Double, rate: Double, gain: Float, start: Int, into out: inout StereoBuffer, depth: Int) {
        guard depth < 8 else { return }
        let sr = Self.sampleRate, anySolo = comp.layers.contains { $0.isSolo }
        for layer in comp.layers where !layer.isMuted && layer.isVisible && (!anySolo || layer.isSolo) {
            if case .composition(let id) = layer.content, let nested = project.composition(id), nested.id != comp.id {
                // Nested audio follows the holder's constant speed and trim.
                guard layer.timeRemap == nil else { continue }
                let nestedStart = Double(layer.startFrame) / comp.frameRate
                var tmp = StereoBuffer(count: out.count)
                mix(nested, timeOffset: layer.sourceStart + (timeOffset - nestedStart) * layer.speed, rate: rate * layer.speed,
                    gain: gain, start: start, into: &tmp, depth: depth + 1)
                for i in 0..<out.count {
                    let f = ((Double(start + i) / sr) * rate + timeOffset) * comp.frameRate
                    guard layer.contains(f) else { continue }
                    let g = envelope(layer, comp, f)
                    out.left[i] += tmp.left[i] * g; out.right[i] += tmp.right[i] * g
                }
                continue
            }
            guard let id = layer.content.assetID, let src = sources[id] else { continue }
            if let fx = layer.audioEffects, !fx.isNeutral {
                fx.render(from: start, sampleRate: sr, speed: (layer.timeRemap == nil ? layer.speed : 1) * rate, into: &out) { s, n in
                    var b = StereoBuffer(count: n)
                    play(layer, src, comp, timeOffset: timeOffset, rate: rate, gain: gain, start: s, into: &b)
                    return b
                }
            } else {
                play(layer, src, comp, timeOffset: timeOffset, rate: rate, gain: gain, start: start, into: &out)
            }
        }
    }

    private func play(_ layer: Layer, _ src: PCMSource, _ comp: Composition, timeOffset: Double, rate: Double, gain: Float, start: Int, into out: inout StereoBuffer) {
        let sr = Self.sampleRate
        var i = 0
        while i < out.count {
            // Blocks sit on absolute boundaries so splits don't change results.
            let abs0 = start + i, n = min(Self.block - ((abs0 % Self.block) + Self.block) % Self.block, out.count - i)
            defer { i += n }
            func frame(_ s: Double) -> Double { (s / sr * rate + timeOffset) * comp.frameRate }
            let b0 = Double(abs0 - ((abs0 % Self.block) + Self.block) % Self.block), b1 = b0 + Double(Self.block)
            let f0 = frame(b0), f1 = frame(b1)
            guard f1 > Double(layer.startFrame), f0 < Double(layer.endFrame) else { continue }
            let g0 = envelope(layer, comp, f0) * gain, g1 = envelope(layer, comp, f1) * gain
            if g0 == 0 && g1 == 0 { continue }
            let s0 = layer.sourceTime(atCompFrame: f0, frameRate: comp.frameRate) * sr
            let s1 = layer.sourceTime(atCompFrame: f1, frameRate: comp.frameRate) * sr
            let lo = Int(min(s0, s1).rounded(.down)) - 1, hi = Int(max(s0, s1).rounded(.up)) + 2
            // A freeze has nothing to play; absurd rates would only alias.
            guard s0 != s1, hi - lo < Self.block * 40 else { continue }
            let pcm = src.read(from: lo, count: hi - lo + 1)
            let startSample = Double(layer.startFrame), endSample = Double(layer.endFrame)
            for k in 0..<n {
                let u = (Double(abs0 + k) - b0) / Double(Self.block)
                let f = f0 + (f1 - f0) * u
                guard f >= startSample, f < endSample else { continue }
                let p = s0 + (s1 - s0) * u - Double(lo), j = Int(p), t = Float(p - Double(j))
                let g = g0 + (g1 - g0) * Float(u)
                out.left[i + k] += (pcm.left[j] + (pcm.left[j + 1] - pcm.left[j]) * t) * g
                out.right[i + k] += (pcm.right[j] + (pcm.right[j + 1] - pcm.right[j]) * t) * g
            }
        }
    }

    /// Volume automation × fades × ducking.
    func envelope(_ l: Layer, _ comp: Composition, _ frame: Double) -> Float {
        let local = frame - Double(l.startFrame)
        var g = Float(max(0, l.volume.value(at: local)) / 100)
        if l.fadeInFrames > 0 { g *= Float(min(max(local / Double(l.fadeInFrames), 0), 1)) }
        if l.fadeOutFrames > 0 { g *= Float(min(max((Double(l.endFrame) - frame) / Double(l.fadeOutFrames), 0), 1)) }
        if l.ducksUnderVoice {
            var a: Float = 0
            for v in comp.layers where v.isVoiceover && !v.isMuted && v.contains(frame) {
                if let id = v.content.assetID, let act = voice[id] {
                    a = max(a, act.value(at: v.sourceTime(atCompFrame: frame, frameRate: comp.frameRate)))
                }
            }
            g *= 1 - a * (1 - duckGain)
        }
        return g
    }
}

public enum Waveform {
    /// Peak magnitude per bucket.
    public static func peaks(_ s: PCMSource, buckets: Int) -> [Float] {
        guard buckets > 0, s.frameCount > 0 else { return [] }
        return (0..<buckets).map { b in
            let a = s.frameCount * b / buckets, z = max(a + 1, s.frameCount * (b + 1) / buckets)
            // Reading a slice of each bucket is enough to draw long files.
            let buf = s.read(from: a, count: min(z - a, 2048))
            return max(buf.left.lazy.map(abs).max() ?? 0, buf.right.lazy.map(abs).max() ?? 0)
        }
    }
}
