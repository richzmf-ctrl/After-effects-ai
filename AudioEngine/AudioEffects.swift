import Foundation

/// Sound shaping for one layer. Rendered without stored state, so scrubbing,
/// playback and export hear the same thing.
public struct AudioEffects: Codable, Equatable, Sendable, Hashable {
    /// Shelf and bell gains in dB.
    public var bass = 0.0, mid = 0.0, treble = 0.0
    /// Hz; 0 turns the filter off.
    public var lowCut = 0.0, highCut = 0.0
    /// −1 left … 1 right.
    public var pan = 0.0
    /// Semitones.
    public var pitch = 0.0
    /// Undo the pitch change caused by a constant speed change.
    public var keepsPitch = false
    /// 0…1 wet amount, and the length of the room in seconds.
    public var reverb = 0.0, reverbSize = 0.9
    public init() {}
    public var isNeutral: Bool { self == AudioEffects() || (bass == 0 && mid == 0 && treble == 0 && lowCut == 0 && highCut == 0 && pan == 0 && pitch == 0 && !keepsPitch && reverb == 0) }

    func pitchRatio(speed: Double) -> Double {
        let r = pow(2, pitch / 12) / (keepsPitch && speed != 0 ? abs(speed) : 1)
        return min(max(r, 0.25), 4)
    }

    public static let presets: [(name: String, effects: AudioEffects)] = {
        func make(_ f: (inout AudioEffects) -> Void) -> AudioEffects { var a = AudioEffects(); f(&a); return a }
        return [("Bass boost", make { $0.bass = 8 }), ("Clear voice", make { $0.lowCut = 90; $0.mid = 3; $0.treble = 2 }), ("Slowed + reverb", make { $0.reverb = 0.45; $0.reverbSize = 1.6; $0.bass = 3; $0.treble = -2 }),
                ("Phone call", make { $0.lowCut = 400; $0.highCut = 3200; $0.mid = 5 }), ("Muffled", make { $0.highCut = 700; $0.bass = 2 }), ("Big hall", make { $0.reverb = 0.5; $0.reverbSize = 2 }),
                ("Deep voice", make { $0.pitch = -4 }), ("High voice", make { $0.pitch = 5 })]
    }()
}

/// Second-order filter, RBJ cookbook coefficients.
struct ToneFilter {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    enum Kind { case lowShelf, highShelf, peak, highPass, lowPass }

    init(_ k: Kind, frequency: Double, gain: Double = 0, q: Double = 0.707, sampleRate: Double) {
        let w = 2 * .pi * min(max(frequency, 10), sampleRate * 0.45) / sampleRate, c = cos(w), s = sin(w), al = s / (2 * q), a = pow(10, gain / 40)
        var a0 = 1.0
        switch k {
        case .lowPass: b0 = (1 - c) / 2; b1 = 1 - c; b2 = b0; a0 = 1 + al; a1 = -2 * c; a2 = 1 - al
        case .highPass: b0 = (1 + c) / 2; b1 = -(1 + c); b2 = b0; a0 = 1 + al; a1 = -2 * c; a2 = 1 - al
        case .peak: b0 = 1 + al * a; b1 = -2 * c; b2 = 1 - al * a; a0 = 1 + al / a; a1 = -2 * c; a2 = 1 - al / a
        case .lowShelf, .highShelf:
            let h: Double = k == .lowShelf ? 1 : -1, r = 2 * a.squareRoot() * al
            b0 = a * ((a + 1) - h * (a - 1) * c + r); b1 = h * 2 * a * ((a - 1) - h * (a + 1) * c); b2 = a * ((a + 1) - h * (a - 1) * c - r)
            a0 = (a + 1) + h * (a - 1) * c + r; a1 = h * -2 * ((a - 1) + h * (a + 1) * c); a2 = (a + 1) + h * (a - 1) * c - r
        }
        b0 /= a0; b1 /= a0; b2 /= a0; a1 /= a0; a2 /= a0
    }

    func run(_ x: inout [Float]) {
        var z1 = 0.0, z2 = 0.0
        for i in x.indices {
            let v = Double(x[i]), y = b0 * v + z1
            z1 = b1 * v - a1 * y + z2; z2 = b2 * v - a2 * y
            x[i] = Float(y)
        }
    }
}

extension AudioEffects {
    static let chunk = 4096, settle = 4096, grain = 2400

    /// A sparse decaying echo pattern, different per ear.
    func taps(_ sampleRate: Double) -> [(delay: Int, left: Float, right: Float)] {
        let size = min(max(reverbSize, 0.1), 2.5), n = 72
        var g = SplitMix(seed: 41)
        return (0..<n).map { i in
            let u = pow((Double(i) + g.unit()) / Double(n), 1.35), d = 0.012 + u * size
            let level = pow(10, -3 * d / (size * 1.05)) * 0.34
            return (Int(d * sampleRate), Float((g.unit() < 0.5 ? -1 : 1) * level), Float((g.unit() < 0.5 ? -1 : 1) * level))
        }
    }

    /// Adds the processed layer to `out`. `dry(start, count)` must return the same samples however it is split.
    func render(from start: Int, sampleRate: Double, speed: Double, into out: inout StereoBuffer, dry: (Int, Int) -> StereoBuffer) {
        let ratio = pitchRatio(speed: speed), shifting = abs(ratio - 1) > 1e-6, wet = Float(min(max(reverb, 0), 1))
        let taps = wet > 0 ? self.taps(sampleRate) : [], tail = taps.map(\.delay).max() ?? 0
        var filters: [ToneFilter] = []
        if lowCut > 0 { filters.append(ToneFilter(.highPass, frequency: lowCut, sampleRate: sampleRate)) }
        if highCut > 0 { filters.append(ToneFilter(.lowPass, frequency: highCut, sampleRate: sampleRate)) }
        if bass != 0 { filters.append(ToneFilter(.lowShelf, frequency: 140, gain: bass, sampleRate: sampleRate)) }
        if mid != 0 { filters.append(ToneFilter(.peak, frequency: 1400, gain: mid, q: 0.8, sampleRate: sampleRate)) }
        if treble != 0 { filters.append(ToneFilter(.highShelf, frequency: 6000, gain: treble, sampleRate: sampleRate)) }
        let settle = filters.isEmpty ? 0 : Self.settle, leftGain = Float(min(1, 1 - pan)), rightGain = Float(min(1, 1 + pan))
        // Whole chunks on absolute boundaries: any split of the timeline gives identical samples.
        var c = Int((Double(start) / Double(Self.chunk)).rounded(.down))
        while c * Self.chunk < start + out.count {
            defer { c += 1 }
            let from = c * Self.chunk, need = from - tail - settle, count = Self.chunk + tail + settle
            var x = shifting ? shifted(need, count, ratio, dry) : dry(need, count)
            if !x.left.contains(where: { $0 != 0 }), !x.right.contains(where: { $0 != 0 }) { continue }
            for f in filters { f.run(&x.left); f.run(&x.right) }
            let base = tail + settle
            for i in max(0, start - from)..<min(Self.chunk, start + out.count - from) {
                var l = x.left[base + i], r = x.right[base + i]
                if wet > 0 {
                    var wl: Float = 0, wr: Float = 0
                    for t in taps { wl += x.left[base + i - t.delay] * t.left; wr += x.right[base + i - t.delay] * t.right }
                    l = l * (1 - wet * 0.4) + wl * wet; r = r * (1 - wet * 0.4) + wr * wet
                }
                out.left[from + i - start] += l * leftGain; out.right[from + i - start] += r * rightGain
            }
        }
    }

    /// Two overlapping grains, each played at the new pitch from its natural position.
    private func shifted(_ start: Int, _ count: Int, _ ratio: Double, _ dry: (Int, Int) -> StereoBuffer) -> StereoBuffer {
        let n = Self.grain, hop = n / 2, reach = Int(Double(n) * max(1, ratio)) + 2
        let lo = start - n - 1, x = dry(lo, count + n + reach + 2)
        var out = StereoBuffer(count: count)
        for i in 0..<count {
            let t = start + i, g1 = Int((Double(t) / Double(hop)).rounded(.down))
            for g in (g1 - 1)...g1 {
                let k = t - g * hop, p = Double(g * hop) + Double(k) * ratio - Double(lo)
                // Centre the grain on its natural position so the shift doesn't drift off the picture.
                let q = p + Double(n) * (1 - ratio) / 2, j = Int(q)
                guard j >= 0, j + 1 < x.count else { continue }
                let w = Float(0.5 - 0.5 * cos(2 * .pi * Double(k) / Double(n))), f = Float(q - Double(j))
                out.left[i] += (x.left[j] + (x.left[j + 1] - x.left[j]) * f) * w
                out.right[i] += (x.right[j] + (x.right[j + 1] - x.right[j]) * f) * w
            }
        }
        return out
    }
}

extension AudioMixer {
    /// Loudness and bass of the finished mix for every frame, scaled so the loudest moment is 1.
    public func levels(_ comp: Composition) -> (audio: [Float], bass: [Float]) {
        let per = Self.sampleRate / comp.frameRate
        var audio: [Float] = [], low: [Float] = []
        var y1: Float = 0, y2: Float = 0
        let k = Float(1 - exp(-2 * .pi * 150 / Self.sampleRate))
        for f in 0..<comp.durationFrames {
            let a = Int(Double(f) * per), n = max(1, Int(Double(f + 1) * per) - a), b = render(comp, from: a, count: n)
            var e: Float = 0, eb: Float = 0
            for i in 0..<n {
                let m = (b.left[i] + b.right[i]) / 2
                y1 += (m - y1) * k; y2 += (y1 - y2) * k
                e += m * m; eb += y2 * y2
            }
            audio.append((e / Float(n)).squareRoot()); low.append((eb / Float(n)).squareRoot())
        }
        func normal(_ x: [Float]) -> [Float] {
            let p = x.max() ?? 0
            guard p > 1e-4 else { return x.map { _ in 0 } }
            // A quick rise and a slower fall reads as movement instead of flicker.
            var h: Float = 0
            return x.map { v in h = max(v / p, h * 0.82); return (h * 1000).rounded() / 1000 }
        }
        return (normal(audio), normal(low))
    }
}
