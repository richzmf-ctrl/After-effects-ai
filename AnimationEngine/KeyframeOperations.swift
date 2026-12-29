import Foundation

public enum LoopKind: String, Sendable, CaseIterable, Codable { case cycle, pingpong, offset, `continue` }

extension SegmentCurve {
    /// The same movement played backwards in time.
    public var reversed: SegmentCurve {
        switch self {
        case .bezier(let x1, let y1, let x2, let y2): .bezier(x1: 1 - x2, y1: 1 - y2, x2: 1 - x1, y2: 1 - y1)
        case .exponentialIn: .exponentialOut
        case .exponentialOut: .exponentialIn
        default: self
        }
    }

    /// After Effects describes an ease by speed (units per second) and influence (percent) at each key.
    /// A flat segment has no usable shape and becomes linear.
    public static func fromVelocity(outSpeed: Double, outInfluence: Double, inSpeed: Double, inInfluence: Double, delta: Double, seconds: Double) -> SegmentCurve {
        guard abs(delta) > 1e-9, seconds > 0 else { return .linear }
        let average = delta / seconds, a = min(max(outInfluence / 100, 0.001), 1), b = min(max(inInfluence / 100, 0.001), 1)
        return .bezier(x1: a, y1: a * outSpeed / average, x2: 1 - b, y2: 1 - b * inSpeed / average)
    }

    /// The reverse of `fromVelocity`, for the speed graph's number fields. nil for curves without handles.
    public func velocity(delta: Double, seconds: Double) -> (outSpeed: Double, outInfluence: Double, inSpeed: Double, inInfluence: Double)? {
        let c: (Double, Double, Double, Double)
        switch self {
        case .bezier(let x1, let y1, let x2, let y2): c = (x1, y1, x2, y2)
        case .linear: c = (1.0 / 6, 1.0 / 6, 5.0 / 6, 5.0 / 6)
        default: return nil
        }
        guard seconds > 0 else { return nil }
        let average = delta / seconds
        return (c.0 > 1e-6 ? c.1 / c.0 * average : 0, c.0 * 100, c.2 < 1 - 1e-6 ? (1 - c.3) / (1 - c.2) * average : 0, (1 - c.2) * 100)
    }
}

extension AnimatedValue {
    /// Plays the keys in `range` (all by default) backwards inside the same time span.
    public func reversed(_ ids: Set<UUID>? = nil) -> AnimatedValue {
        let chosen = keyframes.filter { ids?.contains($0.id) ?? true }
        guard let a = chosen.first?.frame, let b = chosen.last?.frame, chosen.count > 1 else { return self }
        var flipped: [Keyframe] = []
        for (i, k) in chosen.enumerated().reversed() {
            var n = Keyframe(a + b - k.frame, k.value, i > 0 ? chosen[i - 1].curve.reversed : chosen[chosen.count - 1].curve)
            n.id = k.id
            flipped.append(n)
        }
        let set = Set(chosen.map(\.id))
        return AnimatedValue(keyframes: keyframes.filter { !set.contains($0.id) } + flipped, base: base)
    }

    /// Stretches time and value of the chosen keys around the first of them.
    public func scaled(_ ids: Set<UUID>? = nil, time: Double = 1, value: Double = 1, around pivot: Double? = nil) -> AnimatedValue {
        let chosen = keyframes.filter { ids?.contains($0.id) ?? true }
        guard let first = chosen.first, time > 0 else { return self }
        let set = Set(chosen.map(\.id)), p = pivot ?? first.value
        let moved = chosen.map { k -> Keyframe in
            var n = k; n.frame = first.frame + (k.frame - first.frame) * time; n.value = p + (k.value - p) * value; return n
        }
        return AnimatedValue(keyframes: keyframes.filter { !set.contains($0.id) } + moved, base: base)
    }

    public func copied(_ ids: Set<UUID>? = nil) -> [Keyframe] {
        let chosen = keyframes.filter { ids?.contains($0.id) ?? true }
        guard let first = chosen.first?.frame else { return [] }
        return chosen.map { Keyframe($0.frame - first, $0.value, $0.curve) }
    }

    public func pasting(_ keys: [Keyframe], at frame: Double) -> AnimatedValue {
        AnimatedValue(keyframes: keyframes + keys.map { Keyframe($0.frame + frame, $0.value, $0.curve) }, base: base)
    }

    public func removing(_ ids: Set<UUID>) -> AnimatedValue {
        let left = keyframes.filter { !ids.contains($0.id) }
        return left.isEmpty ? AnimatedValue(keyframes.first { ids.contains($0.id) }?.value ?? base) : AnimatedValue(keyframes: left, base: base)
    }

    /// The value with the keyed section repeated after (or before) it.
    public func looped(_ kind: LoopKind, at frame: Double, before: Bool = false) -> Double {
        guard let a = keyframes.first, let b = keyframes.last, b.frame > a.frame else { return value(at: frame) }
        let span = b.frame - a.frame, past = before ? a.frame - frame : frame - b.frame
        guard past > 0 else { return value(at: frame) }
        if kind == .continue {
            let h = min(0.05, span / 4), v = before ? (value(at: a.frame + h) - a.value) / h : (b.value - value(at: b.frame - h)) / h
            return (before ? a.value : b.value) + v * (before ? -past : past)
        }
        let n = (past / span).rounded(.down), u = past - n * span
        let forward = kind == .pingpong ? Int(n) % 2 == 1 : true
        let at = before ? (forward ? b.frame - u : a.frame + u) : (forward ? a.frame + u : b.frame - u)
        return value(at: at) + (kind == .offset ? (b.value - a.value) * (n + 1) * (before ? -1 : 1) : 0)
    }
}

/// Curves drawn by the user and kept for reuse.
public struct SavedCurve: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var name: String
    public var curve: SegmentCurve
    public init(name: String, curve: SegmentCurve) { self.name = name; self.curve = curve }
}

extension FrameEvaluator {
    /// Replaces an expression with keyframes that do the same thing.
    public func bakeExpression(_ layer: Layer, _ path: PropertyPath, in comp: Composition) -> AnimatedValue {
        let s = (0..<max(2, layer.durationFrames)).map { value(layer, path, at: Double($0), in: comp) }
        let span = (s.max() ?? 0) - (s.min() ?? 0)
        return CurveFitting.fit(s, tolerance: max(span * 0.01, 1e-4), maxKeys: 200)
    }
}
