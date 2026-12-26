import Foundation

/// Shape of the segment that begins at a keyframe.
public enum SegmentCurve: Codable, Equatable, Sendable, Hashable {
    case linear
    case hold
    /// CSS/After Effects style handles in normalised segment space. x is kept
    /// in 0…1 so the curve stays a function; y may leave it to overshoot.
    case bezier(x1: Double, y1: Double, x2: Double, y2: Double)
    case exponentialIn, exponentialOut
    case elasticOut
    case bounceOut

    public static let easyEase = SegmentCurve.bezier(x1: 0.33, y1: 0, x2: 0.67, y2: 1)
    public static let easeIn = SegmentCurve.bezier(x1: 0.42, y1: 0, x2: 1, y2: 1)
    public static let easeOut = SegmentCurve.bezier(x1: 0, y1: 0, x2: 0.58, y2: 1)
    public static let overshoot = SegmentCurve.bezier(x1: 0.34, y1: 1.56, x2: 0.64, y2: 1)
    public static let velocitySnap = SegmentCurve.bezier(x1: 0.85, y1: 0, x2: 0.15, y2: 1)

    public static let presets: [(name: String, curve: SegmentCurve)] = [
        ("Linear", .linear), ("Hold", .hold), ("Easy Ease", .easyEase), ("Ease In", .easeIn), ("Ease Out", .easeOut),
        ("Snap", .velocitySnap), ("Overshoot", .overshoot), ("Elastic", .elasticOut), ("Bounce", .bounceOut),
        ("Expo In", .exponentialIn), ("Expo Out", .exponentialOut),
    ]

    /// Progress for normalised time `t`; 0 at 0 and, except for `hold`, 1 at 1.
    public func progress(_ t: Double) -> Double {
        if t <= 0 { return 0 }
        if t >= 1 { return self == .hold ? 0 : 1 }
        switch self {
        case .linear: return t
        case .hold: return 0
        case .bezier(let x1, let y1, let x2, let y2):
            let u = Self.solve(x: t, min(max(x1, 0), 1), min(max(x2, 0), 1))
            return Self.cubic(u, y1, y2)
        case .exponentialIn: return (pow(2, 10 * t) - 1) / 1023
        case .exponentialOut: return 1 - (pow(2, 10 * (1 - t)) - 1) / 1023
        case .elasticOut: return pow(2, -10 * t) * sin((t * 10 - 0.75) * 2 * .pi / 3) + 1
        case .bounceOut:
            let n = 7.5625, d = 2.75
            if t < 1 / d { return n * t * t }
            if t < 2 / d { let u = t - 1.5 / d; return n * u * u + 0.75 }
            if t < 2.5 / d { let u = t - 2.25 / d; return n * u * u + 0.9375 }
            let u = t - 2.625 / d
            return n * u * u + 0.984375
        }
    }

    static func cubic(_ u: Double, _ a: Double, _ b: Double) -> Double {
        let v = 1 - u
        return 3 * v * v * u * a + 3 * v * u * u * b + u * u * u
    }

    /// x(u) is monotonic for handles in 0…1, so bisection always converges.
    static func solve(x: Double, _ x1: Double, _ x2: Double) -> Double {
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if cubic(mid, x1, x2) < x { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }
}

public struct Keyframe: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    /// Relative to the layer's start.
    public var frame: Double
    public var value: Double
    public var curve: SegmentCurve
    public init(_ frame: Double, _ value: Double, _ curve: SegmentCurve = .easyEase) {
        self.frame = frame
        self.value = value
        self.curve = curve
    }
}

public struct AnimatedValue: Codable, Equatable, Sendable {
    /// Used only while there are no keyframes.
    public var base: Double
    /// Sorted by frame, unique frames.
    public private(set) var keyframes: [Keyframe]

    public init(_ base: Double) { self.base = base; keyframes = [] }
    public init(keyframes: [Keyframe], base: Double = 0) {
        self.base = keyframes.first?.value ?? base
        self.keyframes = []
        self.keyframes = Self.normalised(keyframes)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        base = try c.decode(Double.self, forKey: .base)
        keyframes = Self.normalised(try c.decode([Keyframe].self, forKey: .keyframes))
    }

    /// Last write wins on equal frames.
    private static func normalised(_ k: [Keyframe]) -> [Keyframe] {
        var out: [Keyframe] = []
        for key in k.enumerated().sorted(by: { ($0.element.frame, $0.offset) < ($1.element.frame, $1.offset) }).map(\.element) {
            if let last = out.last, abs(last.frame - key.frame) < 1e-6 { out[out.count - 1] = key } else { out.append(key) }
        }
        return out
    }

    public var isAnimated: Bool { !keyframes.isEmpty }

    /// Index of the last keyframe at or before `frame`.
    private func segment(_ frame: Double) -> Int? {
        var lo = 0, hi = keyframes.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if keyframes[mid].frame <= frame { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }

    public func value(at frame: Double) -> Double {
        guard let first = keyframes.first else { return base }
        guard let i = segment(frame) else { return first.value }
        let a = keyframes[i]
        guard i + 1 < keyframes.count else { return a.value }
        let b = keyframes[i + 1]
        return a.value + (b.value - a.value) * a.curve.progress((frame - a.frame) / (b.frame - a.frame))
    }

    /// Units per frame.
    public func velocity(at frame: Double) -> Double {
        let h = 0.05
        return (value(at: frame + h) - value(at: frame - h)) / (2 * h)
    }

    /// Writes a value the way an inspector edit should: a key when animated,
    /// otherwise the constant.
    public mutating func set(_ value: Double, at frame: Double) {
        if isAnimated { setKeyframe(value, at: frame) } else { base = value }
    }

    public mutating func setKeyframe(_ value: Double, at frame: Double, curve: SegmentCurve? = nil) {
        if let i = keyframes.firstIndex(where: { abs($0.frame - frame) < 1e-6 }) {
            keyframes[i].value = value
            if let curve { keyframes[i].curve = curve }
        } else {
            let inherited = segment(frame).map { keyframes[$0].curve } ?? .easyEase
            keyframes.append(Keyframe(frame, value, curve ?? inherited))
            keyframes.sort { $0.frame < $1.frame }
        }
    }

    /// Removing the last key freezes the property at that key's value.
    public mutating func removeKeyframe(_ id: UUID) {
        guard let i = keyframes.firstIndex(where: { $0.id == id }) else { return }
        let removed = keyframes.remove(at: i)
        if keyframes.isEmpty { base = removed.value }
    }

    public mutating func moveKeyframe(_ id: UUID, toFrame frame: Double, value: Double) {
        guard let i = keyframes.firstIndex(where: { $0.id == id }) else { return }
        // Keys may not cross their neighbours.
        let lo = i > 0 ? keyframes[i - 1].frame + 1 : -.infinity
        let hi = i + 1 < keyframes.count ? keyframes[i + 1].frame - 1 : .infinity
        keyframes[i].frame = lo <= hi ? min(max(frame, lo), hi) : keyframes[i].frame
        keyframes[i].value = value
    }

    public mutating func setCurve(_ id: UUID, _ curve: SegmentCurve) {
        if let i = keyframes.firstIndex(where: { $0.id == id }) { keyframes[i].curve = curve }
    }

    public mutating func setAllCurves(_ curve: SegmentCurve) {
        for i in keyframes.indices { keyframes[i].curve = curve }
    }

    public mutating func clear(at frame: Double) { base = value(at: frame); keyframes = [] }

    public func shifted(by frames: Double) -> AnimatedValue {
        map { Keyframe($0.frame + frames, $0.value, $0.curve) }
    }
    public func scaledTime(by factor: Double) -> AnimatedValue {
        map { Keyframe($0.frame * factor, $0.value, $0.curve) }
    }
    public func mapValues(_ f: (Double) -> Double) -> AnimatedValue {
        var out = map { Keyframe($0.frame, f($0.value), $0.curve) }
        out.base = f(base)
        return out
    }
    private func map(_ f: (Keyframe) -> Keyframe) -> AnimatedValue {
        var out = self
        out.keyframes = keyframes.map { k in var n = f(k); n.id = k.id; return n }
        return out
    }

    public func sampled(frames: Int) -> [Double] { (0..<max(0, frames)).map { value(at: Double($0)) } }
}
