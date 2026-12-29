import Foundation

/// Turns dense per-frame measurements into a few editable eased keyframes.
public enum CurveFitting {
    private static let candidates: [SegmentCurve] = {
        var out: [SegmentCurve] = [.linear]
        for x1 in stride(from: 0.0, through: 1.0, by: 0.2) {
            for x2 in stride(from: 0.0, through: 1.0, by: 0.2) { out.append(.bezier(x1: x1, y1: 0, x2: x2, y2: 1)) }
        }
        return out
    }()

    /// Fits within `tolerance` (in value units), using at most `maxKeys` keys.
    public static func fit(_ samples: [Double], tolerance: Double, maxKeys: Int = 24) -> AnimatedValue {
        guard let first = samples.first, samples.count > 1 else { return AnimatedValue(samples.first ?? 0) }
        if samples.allSatisfy({ abs($0 - first) <= tolerance }) {
            return AnimatedValue(samples.reduce(0, +) / Double(samples.count))
        }
        struct Segment { var a: Int, b: Int, curve: SegmentCurve, error: Double, split: Int }
        func solve(_ a: Int, _ b: Int) -> Segment {
            let va = samples[a], delta = samples[b] - va, n = Double(b - a)
            var best = Segment(a: a, b: b, curve: .linear, error: .infinity, split: (a + b) / 2)
            // A flat segment gains nothing from easing.
            for c in abs(delta) < 1e-9 ? [.linear] : candidates {
                var worst = 0.0, at = (a + b) / 2
                if b - a > 1 {
                    for i in (a + 1)..<b {
                        let e = abs(va + delta * c.progress(Double(i - a) / n) - samples[i])
                        if e > worst { worst = e; at = i; if worst >= best.error { break } }
                    }
                }
                if worst < best.error { best = Segment(a: a, b: b, curve: c, error: worst, split: at) }
            }
            return best
        }
        var segments = [solve(0, samples.count - 1)]
        while segments.count + 1 < maxKeys,
              let i = segments.indices.max(by: { segments[$0].error < segments[$1].error }),
              segments[i].error > tolerance, segments[i].b - segments[i].a > 1 {
            let s = segments[i]
            segments.replaceSubrange(i...i, with: [solve(s.a, s.split), solve(s.split, s.b)])
        }
        // Splitting at the worst sample over-segments; fold neighbours back
        // together wherever fewer keys do the job.
        var merged = true
        while merged {
            merged = false
            for i in segments.indices.dropLast() {
                let one = solve(segments[i].a, segments[i + 1].b)
                if one.error <= tolerance { segments.replaceSubrange(i...(i + 1), with: [one]); merged = true; break }
            }
            if merged { continue }
            for i in segments.indices.dropLast(2) {
                let a = segments[i].a, z = segments[i + 2].b, step = max(1, (z - a) / 48)
                for s in stride(from: a + 1, to: z, by: step) {
                    let l = solve(a, s)
                    if l.error > tolerance { continue }
                    let r = solve(s, z)
                    if r.error <= tolerance { segments.replaceSubrange(i...(i + 2), with: [l, r]); merged = true; break }
                }
                if merged { break }
            }
        }
        var keys = segments.map { Keyframe(Double($0.a), samples[$0.a], $0.curve) }
        keys.append(Keyframe(Double(samples.count - 1), samples[samples.count - 1], .linear))
        return AnimatedValue(keyframes: keys)
    }
}

public enum VelocityPreset: String, CaseIterable, Sendable, Codable {
    case smooth, montage, hero, bullet, flashIn, flashOut
    public var title: String {
        switch self {
        case .smooth: "Smooth"
        case .montage: "Montage (fast-slow-fast)"
        case .hero: "Hero (slow-fast-slow)"
        case .bullet: "Bullet time"
        case .flashIn: "Flash in"
        case .flashOut: "Flash out"
        }
    }
    /// Relative speed by normalised clip time.
    public func speed(_ t: Double) -> Double {
        func s(_ x: Double) -> Double { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }
        switch self {
        case .smooth: return 1
        case .montage: return 0.35 + 2.2 * pow(abs(2 * t - 1), 2.5)
        case .hero: return 0.4 + 2.2 * sin(.pi * t)
        case .bullet: return 0.15 + 2.6 * (1 - s(t / 0.3)) + 2.6 * s((t - 0.7) / 0.3)
        case .flashIn: return 0.4 + 3.2 * (1 - s(t / 0.4))
        case .flashOut: return 0.4 + 3.2 * s((t - 0.6) / 0.4)
        }
    }
}

public enum Velocity {
    /// Like `remap`, but the profile may go below zero: footage then runs backwards.
    /// `scale` stretches the whole movement; the result stays inside `bounds`.
    public static func signedRemap(frames: Int, frameRate: Double, sourceStart: Double, scale: Double = 1, bounds: ClosedRange<Double>, speed: (Double) -> Double) -> AnimatedValue {
        guard frames > 1 else { return AnimatedValue(min(max(sourceStart, bounds.lowerBound), bounds.upperBound)) }
        var acc = [0.0]
        for i in 0..<(frames - 1) { acc.append(acc[i] + speed((Double(i) + 0.5) / Double(frames - 1)) * scale / frameRate) }
        // Slide, then squeeze, so the whole path fits the clip.
        let lo = acc.min()!, hi = acc.max()!, room = bounds.upperBound - bounds.lowerBound, k = hi - lo > room ? room / (hi - lo) : 1
        let start = min(max(sourceStart, bounds.lowerBound - lo * k), bounds.upperBound - hi * k)
        return CurveFitting.fit(acc.map { start + $0 * k }, tolerance: 0.25 / frameRate, maxKeys: 24)
    }

    /// Integrates a speed profile into a time-remap track covering exactly
    /// `sourceDuration` seconds (or the profile's own total at 1x when nil).
    public static func remap(frames: Int, frameRate: Double, sourceStart: Double, sourceDuration: Double?,
                             speed: (Double) -> Double) -> AnimatedValue {
        guard frames > 1 else { return AnimatedValue(sourceStart) }
        var acc = [0.0]
        for i in 0..<(frames - 1) {
            let t = (Double(i) + 0.5) / Double(frames - 1)
            acc.append(acc[i] + max(0, speed(t)) / frameRate)
        }
        let total = acc.last!
        let k = sourceDuration.map { total > 1e-9 ? $0 / total : 1 } ?? 1
        let samples = acc.map { sourceStart + $0 * k }
        return CurveFitting.fit(samples, tolerance: 0.25 / frameRate, maxKeys: 16)
    }
}
