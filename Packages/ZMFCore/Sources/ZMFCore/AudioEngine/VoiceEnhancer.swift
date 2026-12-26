import Foundation

struct Biquad {
    var b0, b1, b2, a1, a2: Float
    var z1: Float = 0, z2: Float = 0

    static func highPass(_ f: Double, _ sr: Double, q: Double = 0.707) -> Biquad {
        let w = 2 * Double.pi * f / sr, c = cos(w), al = sin(w) / (2 * q), a0 = 1 + al
        return Biquad(b0: Float((1 + c) / 2 / a0), b1: Float(-(1 + c) / a0), b2: Float((1 + c) / 2 / a0), a1: Float(-2 * c / a0), a2: Float((1 - al) / a0))
    }
    static func peaking(_ f: Double, _ sr: Double, gain db: Double, q: Double) -> Biquad {
        let A = pow(10, db / 40), w = 2 * Double.pi * f / sr, c = cos(w), al = sin(w) / (2 * q), a0 = 1 + al / A
        return Biquad(b0: Float((1 + al * A) / a0), b1: Float(-2 * c / a0), b2: Float((1 - al * A) / a0), a1: Float(-2 * c / a0), a2: Float((1 - al / A) / a0))
    }
    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// Offline voiceover clean-up: rumble filter, noise gate, presence EQ,
/// compression and level matching. Returns new audio; input is untouched.
public struct VoiceEnhancer: Sendable {
    public var highPass = 80.0
    public var gate = true
    public var presenceDB = 3.0
    public var compressorThresholdDB = -20.0
    public var compressorRatio = 3.0
    public var targetPeakDB = -1.0
    public init() {}

    public func process(_ input: [Float], sampleRate sr: Double) -> [Float] {
        guard !input.isEmpty else { return [] }
        var hp = Biquad.highPass(highPass, sr), eq = Biquad.peaking(4000, sr, gain: presenceDB, q: 0.9)
        var y = input.map { hp.process($0) }

        if gate {
            // Room tone is taken from the quietest tenth of 20 ms windows.
            let w = max(1, Int(sr * 0.02))
            var levels: [Double] = []
            for i in stride(from: 0, to: y.count, by: w) {
                let s = y[i..<min(y.count, i + w)]
                levels.append(Double((s.reduce(0) { $0 + $1 * $1 } / Float(s.count)).squareRoot()))
            }
            let floor = percentile(levels, 0.1), loud = percentile(levels, 0.95)
            if loud > floor * 4 {
                let open = Float(min(floor * 2.5, loud * 0.3))
                var env: Float = 0, g: Float = 0
                let hold = Int(sr * 0.12)
                var held = 0
                for i in y.indices {
                    env = max(abs(y[i]), env * 0.9995)
                    if env > open * 1.4 { held = hold } else { held = max(0, held - 1) }
                    g += ((held > 0 ? 1 : 0.08) - g) * (held > 0 ? 0.01 : 0.0008)
                    y[i] *= g
                }
            }
        }
        let thr = Float(pow(10, compressorThresholdDB / 20)), slope = Float(1 - 1 / compressorRatio)
        let atk = Float(1 - exp(-1 / (sr * 0.005))), rel = Float(1 - exp(-1 / (sr * 0.12)))
        var env: Float = 0
        for i in y.indices {
            let x = eq.process(y[i]), a = abs(x)
            env += (a - env) * (a > env ? atk : rel)
            y[i] = env > thr ? x * pow(thr / env, slope) : x
        }
        let peak = y.lazy.map(abs).max() ?? 0
        guard peak > 1e-5 else { return y }
        let g = min(Float(pow(10, targetPeakDB / 20)) / peak, 16)
        return y.map { $0 * g }
    }
}
