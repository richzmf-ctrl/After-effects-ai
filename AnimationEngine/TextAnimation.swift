import Foundation

/// Animates text piece by piece. Pure data: the text layer stays editable.
public struct TextAnimator: Codable, Equatable, Sendable, Hashable {
    public enum Unit: String, Codable, Sendable, CaseIterable { case character, word, line }
    public enum Motion: String, Codable, Sendable, CaseIterable {
        case typewriter, fade, rise, drop, slideLeft, slideRight, pop, zoomOut, spin, tumble, wave, scatter, jitter
        public var title: String {
            switch self {
            case .slideLeft: "Slide from right"
            case .slideRight: "Slide from left"
            case .zoomOut: "Zoom out"
            default: rawValue.capitalized
            }
        }
        /// Keeps moving for as long as the layer lasts.
        public var isLooping: Bool { self == .wave || self == .jitter }
    }
    public enum Order: String, Codable, Sendable, CaseIterable { case forward, backward, fromCenter, random }

    public var unit = Unit.character
    public var motion = Motion.rise
    public var order = Order.forward
    /// Seconds between neighbouring pieces, and seconds each one takes.
    public var stagger = 0.04, duration = 0.45
    /// 1 is the standard amount of travel, spin or wobble.
    public var amount = 1.0
    public var overshoot = false
    /// Play the same move in reverse at the end of the layer.
    public var out = false
    public init() {}
    public init(_ m: Motion, unit: Unit = .character, order: Order = .forward, stagger: Double = 0.04, duration: Double = 0.45, amount: Double = 1, overshoot: Bool = false, out: Bool = false) {
        motion = m; self.unit = unit; self.order = order; self.stagger = stagger; self.duration = duration; self.amount = amount; self.overshoot = overshoot; self.out = out
    }

    /// Offsets are in multiples of the font size, rotation in degrees.
    public struct State: Equatable, Sendable {
        public var opacity = 1.0, dx = 0.0, dy = 0.0, scale = 1.0, rotation = 0.0
        public init() {}
    }

    public func state(_ i: Int, of count: Int, time: Double, length: Double) -> State {
        var s = State()
        let n = max(1, count)
        if motion.isLooping {
            let p = Double(i) * 0.55
            if motion == .wave { s.dy = sin(time * 4 - p) * 0.18 * amount } else {
                let step = (time * 12).rounded(.down)
                s.dx = (Noise.hash(step, p) - 0.5) * 0.12 * amount; s.dy = (Noise.hash(step, p + 0.3) - 0.5) * 0.12 * amount; s.rotation = (Noise.hash(step, p + 0.6) - 0.5) * 8 * amount
            }
            return s
        }
        let rank: Double = switch order {
        case .forward: Double(i)
        case .backward: Double(n - 1 - i)
        case .fromCenter: abs(Double(i) - Double(n - 1) / 2) * 2
        case .random: Double((0..<n).sorted { Noise.hash(Double($0), 7) < Noise.hash(Double($1), 7) }.firstIndex(of: i) ?? i)
        }
        var u = (time - rank * stagger) / max(duration, 0.001)
        if out { u = min(u, (length - time - rank * stagger) / max(duration, 0.001)) }
        u = min(max(u, 0), 1)
        if motion == .typewriter { s.opacity = u > 0 ? 1 : 0; return s }
        let e = overshoot ? SegmentCurve.overshoot.progress(u) : 1 - pow(1 - u, 3), rest = (1 - e) * amount
        s.opacity = min(1, u * 2.5)
        switch motion {
        case .rise: s.dy = rest * 0.9
        case .drop: s.dy = -rest * 0.9
        case .slideLeft: s.dx = rest * 1.6
        case .slideRight: s.dx = -rest * 1.6
        case .pop: s.scale = max(0, 1 - rest)
        case .zoomOut: s.scale = 1 + rest * 2
        case .spin: s.rotation = rest * 180; s.scale = max(0, 1 - rest * 0.6)
        case .tumble: s.rotation = -rest * 75; s.dy = rest * 0.7
        case .scatter:
            let a = Noise.hash(Double(i), 3) * 2 * .pi
            s.dx = cos(a) * rest * 2.4; s.dy = sin(a) * rest * 2.4; s.rotation = (Noise.hash(Double(i), 4) - 0.5) * 240 * rest
        default: break
        }
        return s
    }
}
