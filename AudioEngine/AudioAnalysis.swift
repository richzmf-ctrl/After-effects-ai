import Foundation

public struct AudioEvent: Codable, Equatable, Sendable {
    public var time: Double
    /// 0…1 relative to the strongest event in the file.
    public var strength: Double
    public init(time: Double, strength: Double) { self.time = time; self.strength = strength }
}

public struct TimeSpan: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    public init(start: Double, end: Double) { self.start = start; self.end = end }
}

public struct AudioBlueprint: Codable, Equatable, Sendable {
    public var duration = 0.0
    /// 0 when no steady pulse was found.
    public var bpm = 0.0
    public var bpmConfidence = 0.0
    public var beats: [Double] = []
    public var onsets: [AudioEvent] = []
    public var bassHits: [AudioEvent] = []
    public var drops: [AudioEvent] = []
    public var quietSections: [TimeSpan] = []
    public var fadeIn = 0.0
    public var fadeOut = 0.0
    public init() {}
}

public enum AudioAnalyzer {
    static let size = 1024, hop = 256

    /// Mono samples; ~22 kHz is plenty.
    public static func analyze(_ x: [Float], sampleRate: Double) -> AudioBlueprint {
        var out = AudioBlueprint()
        out.duration = Double(x.count) / sampleRate
        guard x.count > size * 4 else { return out }

        let fft = FFT(size)
        let window = (0..<size).map { 0.5 - 0.5 * cos(2 * Float.pi * Float($0) / Float(size)) }
        let frames = (x.count - size) / hop + 1
        let frameRate = sampleRate / Double(hop)
        let bassBins = max(2, Int(150 * Double(size) / sampleRate))
        var flux = [Double](repeating: 0, count: frames), bass = flux, rms = flux, low = flux
        var prev = [Float](repeating: 0, count: size / 2 + 1)
        var buf = [Float](repeating: 0, count: size)
        for f in 0..<frames {
            let o = f * hop
            var e: Float = 0
            for i in 0..<size { let v = x[o + i]; buf[i] = v * window[i]; e += v * v }
            rms[f] = Double((e / Float(size)).squareRoot())
            let raw = fft.magnitudes(buf), mag = raw.map { log1p($0 * 10) }
            low[f] = Double(raw[1...bassBins].reduce(0, +))
            var s: Float = 0, b: Float = 0
            for k in 1..<mag.count {
                let d = max(0, mag[k] - prev[k])
                s += d
                if k <= bassBins { b += d }
            }
            if f > 0 { flux[f] = Double(s); bass[f] = Double(b) }
            prev = mag
        }

        // A window reports a transient as soon as its tail reaches it.
        let latency = Double(size) * 0.75 / sampleRate
        func time(_ f: Int) -> Double { Double(f) / frameRate + latency }

        let peak = rms.max() ?? 0
        guard peak > 1e-4 else { out.quietSections = [TimeSpan(start: 0, end: out.duration)]; return out }

        out.onsets = peaks(flux, rate: frameRate, minGap: 0.06).map { AudioEvent(time: time($0.0), strength: $0.1) }
        out.bassHits = peaks(bass, rate: frameRate, minGap: 0.12).map { AudioEvent(time: time($0.0), strength: $0.1) }

        let env = detrended(flux, rate: frameRate)
        let (period, confidence) = tempo(env, rate: frameRate)
        if period > 0, confidence > 0.1, out.onsets.count >= 4 {
            let beats = trackBeats(env, period: period)
            out.beats = beats.map(time).filter { $0 >= 0 && $0 <= out.duration }
            if beats.count > 2 {
                // A line through all beat times is finer than the lag grid.
                let n = Double(beats.count), mx = (n - 1) / 2, my = Double(beats.reduce(0, +)) / n
                var sxy = 0.0, sxx = 0.0
                for (i, b) in beats.enumerated() { sxy += (Double(i) - mx) * (Double(b) - my); sxx += (Double(i) - mx) * (Double(i) - mx) }
                out.bpm = 60 * frameRate * sxx / sxy
            } else { out.bpm = 60 * frameRate / period }
            out.bpmConfidence = min(1, confidence)
        }
        out.quietSections = quiet(rms, rate: frameRate, peak: peak)
        (out.fadeIn, out.fadeOut) = fades(rms, rate: frameRate)
        out.drops = drops(rms, low, rate: frameRate, beats: out.beats, time: time)
        return out
    }

    static func detrended(_ v: [Double], rate: Double) -> [Double] {
        let w = max(1, Int(rate * 0.4))
        let m = movingAverage(v, radius: w)
        let d = zip(v, m).map { max(0, $0 - $1) }
        let sd = (d.reduce(0) { $0 + $1 * $1 } / Double(max(1, d.count))).squareRoot()
        return sd > 0 ? d.map { $0 / sd } : d
    }

    static func peaks(_ v: [Double], rate: Double, minGap: Double) -> [(Int, Double)] {
        let base = movingAverage(v, radius: max(1, Int(rate * 0.3)))
        guard let top = v.max(), top > 1e-6 else { return [] }
        var out: [(Int, Double)] = []
        let gap = max(1, Int(minGap * rate))
        for i in 1..<max(1, v.count - 1) where v[i] >= v[i - 1] && v[i] > v[i + 1] && v[i] > base[i] * 1.6 && v[i] > top * 0.12 {
            if let l = out.last, i - l.0 < gap { if v[i] / top > l.1 { out[out.count - 1] = (i, v[i] / top) } } else { out.append((i, v[i] / top)) }
        }
        return out
    }

    /// Autocorrelation weighted towards moderate tempi. Period in envelope frames.
    static func tempo(_ e: [Double], rate: Double) -> (Double, Double) {
        let lo = Int(rate * 60 / 210), hi = min(Int(rate * 60 / 55), e.count / 3)
        guard lo > 1, hi > lo else { return (0, 0) }
        let zero = e.reduce(0) { $0 + $1 * $1 } / Double(e.count)
        guard zero > 0 else { return (0, 0) }
        func ac(_ lag: Int) -> Double {
            var s = 0.0
            for i in lag..<e.count { s += e[i] * e[i - lag] }
            return s / Double(e.count - lag) / zero
        }
        var best = 0.0, bestLag = 0, values: [Int: Double] = [:]
        for lag in (lo - 1)...(hi + 1) { values[lag] = ac(lag) }
        let mean = values.values.reduce(0, +) / Double(values.count)
        for lag in lo...hi {
            let bpm = 60 * rate / Double(lag), o = log2(bpm / 125) / 0.9
            // Smear by a frame so off-grid periods are not split between lags.
            let s = (values[lag]! + 0.5 * (values[lag - 1]! + values[lag + 1]!)) * exp(-0.5 * o * o)
            if s > best { best = s; bestLag = lag }
        }
        guard bestLag > 0 else { return (0, 0) }
        let l = values[bestLag - 1]!, c = values[bestLag]!, r = values[bestLag + 1]!
        let den = l - 2 * c + r
        let shift = abs(den) > 1e-9 ? min(max(0.5 * (l - r) / den, -0.5), 0.5) : 0
        return (Double(bestLag) + shift, max(0, c - mean))
    }

    /// Dynamic-programming beat tracker (Ellis 2007).
    static func trackBeats(_ e: [Double], period: Double) -> [Int] {
        let n = e.count, tight = 100.0
        var score = e, back = [Int](repeating: -1, count: n)
        let lo = Int(period * 0.5), hi = Int(period * 2)
        guard lo > 0 else { return [] }
        let cost = (lo...hi).map { -tight * pow(log(Double($0) / period), 2) }
        for i in 0..<n {
            var best = -Double.infinity, at = -1
            for (k, c) in cost.enumerated() {
                let j = i - lo - k
                if j < 0 { break }
                if score[j] + c > best { best = score[j] + c; at = j }
            }
            if at >= 0, best > 0 { score[i] += best; back[i] = at }
        }
        // Start from the best end point within the last period.
        let tail = max(0, n - Int(period * 1.2))
        guard var i = (tail..<n).max(by: { score[$0] < score[$1] }) else { return [] }
        var out: [Int] = []
        while i >= 0 { out.append(i); i = back[i] }
        out.reverse()
        // Beats extrapolated into leading or trailing silence are not beats.
        let floor = 0.05 * (e.max() ?? 0), w = Int(period * 0.15)
        func supported(_ b: Int) -> Bool { (max(0, b - w)...min(n - 1, b + w)).contains { e[$0] > floor } }
        while let f = out.first, !supported(f) { out.removeFirst() }
        while let l = out.last, !supported(l) { out.removeLast() }
        return out
    }

    static func quiet(_ rms: [Double], rate: Double, peak: Double) -> [TimeSpan] {
        let s = movingAverage(rms, radius: Int(rate * 0.1)), limit = max(peak * 0.06, 1e-3)
        var out: [TimeSpan] = [], start: Int?
        for i in 0...s.count {
            let q = i < s.count && s[i] < limit
            if q, start == nil { start = i }
            if !q, let a = start {
                if Double(i - a) / rate >= 0.35 { out.append(TimeSpan(start: Double(a) / rate, end: Double(i) / rate)) }
                start = nil
            }
        }
        return out
    }

    /// Time for the smoothed level to climb to (or fall from) its usual level.
    static func fades(_ rms: [Double], rate: Double) -> (Double, Double) {
        let s = movingAverage(rms, radius: Int(rate * 0.15)), body = s.sorted()[s.count / 2] * 0.8
        guard body > 0 else { return (0, 0) }
        func ramp(_ v: [Double]) -> Double {
            guard let i = v.firstIndex(where: { $0 >= body }), v[0] < body * 0.35 else { return 0 }
            let t = Double(i) / rate
            guard t >= 0.3, t < Double(v.count) / rate * 0.5 else { return 0 }
            // Require a ramp, not silence followed by a hard start.
            let mid = v[i / 2]
            return mid > body * 0.12 && mid < body * 0.95 ? t : 0
        }
        return (ramp(s), ramp(s.reversed()))
    }

    static func drops(_ rms: [Double], _ bass: [Double], rate: Double, beats: [Double], time: (Int) -> Double) -> [AudioEvent] {
        let w = Int(rate * 1.5)
        guard rms.count > 3 * w else { return [] }
        var cum = [0.0]
        for i in rms.indices { cum.append(cum[i] + rms[i] * rms[i]) }
        var gain = [Double](repeating: 0, count: rms.count)
        let body = (cum.last! / Double(rms.count)).squareRoot()
        for i in w..<(rms.count - w) {
            let a = ((cum[i] - cum[i - w]) / Double(w)).squareRoot(), b = ((cum[i + w] - cum[i]) / Double(w)).squareRoot()
            if b > body * 0.9 { gain[i] = b / max(a, body * 0.05) }
        }
        // Speech or strings can be as loud as the song that follows; then the bass gives the drop away.
        let v = Int(rate * 3)
        if rms.count > 3 * v {
            var sum = [0.0]
            for x in bass { sum.append(sum.last! + x) }
            let usual = sum.last! / Double(bass.count)
            for i in v..<(rms.count - v) {
                let a = (sum[i] - sum[i - v]) / Double(v), b = (sum[i + v] - sum[i]) / Double(v)
                if b > usual * 0.9 { gain[i] = max(gain[i], 1 + (b / max(a, usual * 0.05) - 1) * 0.55) }
            }
        }
        var out: [AudioEvent] = []
        var g = gain
        while out.count < 6, let i = g.indices.max(by: { g[$0] < g[$1] }), g[i] > 1.6 {
            var t = time(i)
            if let b = beats.min(by: { abs($0 - t) < abs($1 - t) }), abs(b - t) < 0.35 { t = b }
            out.append(AudioEvent(time: t, strength: min(1, (g[i] - 1) / 3)))
            for j in max(0, i - 2 * w)..<min(g.count, i + 2 * w) { g[j] = 0 }
        }
        return out.sorted { $0.time < $1.time }
    }
}

func movingAverage(_ v: [Double], radius: Int) -> [Double] {
    guard radius > 0, !v.isEmpty else { return v }
    var cum = [0.0]
    cum.reserveCapacity(v.count + 1)
    for x in v { cum.append(cum.last! + x) }
    return v.indices.map { i in
        let a = max(0, i - radius), b = min(v.count, i + radius + 1)
        return (cum[b] - cum[a]) / Double(b - a)
    }
}

func median(_ v: [Double]) -> Double {
    guard !v.isEmpty else { return 0 }
    let s = v.sorted()
    return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
}

func percentile(_ v: [Double], _ p: Double) -> Double {
    guard !v.isEmpty else { return 0 }
    return v.sorted()[min(v.count - 1, max(0, Int(p * Double(v.count - 1) + 0.5)))]
}
