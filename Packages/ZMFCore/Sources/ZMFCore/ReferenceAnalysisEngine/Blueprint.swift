import Foundation

/// Machine-readable description of a reference edit. Values are estimates
/// measured from flattened frames; `confidence` is 0…1 and `limitations` lists
/// what could not be determined.
public struct ReferenceBlueprint: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version = ReferenceBlueprint.currentVersion
    public var width: Int
    public var height: Int
    public var frameRate: Double
    public var frameCount: Int
    public var shots: [Shot] = []
    /// `transitions[i]` joins `shots[i]` and `shots[i + 1]`.
    public var transitions: [Transition] = []
    public var audio: AudioBlueprint?
    public var texts: [TextSegment] = []
    public var color = ColorStats()
    /// Black bars as a fraction of frame height, top and bottom each.
    public var letterbox = 0.0
    public var limitations: [String] = []

    public init(width: Int, height: Int, frameRate: Double, frameCount: Int) {
        self.width = width; self.height = height; self.frameRate = frameRate; self.frameCount = frameCount
    }
    public var duration: Double { Double(frameCount) / frameRate }

    public struct Shot: Codable, Equatable, Sendable {
        public var startFrame: Int
        /// Exclusive.
        public var endFrame: Int
        public var motion = MotionEstimate()
        public var speed: SpeedEstimate?
        public var freezes: [FrameRange] = []
        public var effects: [EffectEstimate] = []
        public var color = ColorStats()
        public var descriptor = ShotDescriptor()
        public var cutConfidence = 1.0
        public init(startFrame: Int, endFrame: Int) { self.startFrame = startFrame; self.endFrame = endFrame }
        public var length: Int { endFrame - startFrame }
    }

    public struct FrameRange: Codable, Equatable, Sendable {
        public var start: Int
        public var end: Int
        public init(start: Int, end: Int) { self.start = start; self.end = end }
        public var length: Int { end - start }
    }

    public struct Transition: Codable, Equatable, Sendable {
        /// First frame of the incoming shot.
        public var frame: Int
        public var kind: TransitionKind
        public var startFrame: Int
        public var endFrame: Int
        public var angle = 0.0
        public var confidence: Double
        public init(frame: Int, kind: TransitionKind, startFrame: Int, endFrame: Int, angle: Double = 0, confidence: Double) {
            self.frame = frame; self.kind = kind; self.startFrame = startFrame; self.endFrame = endFrame
            self.angle = angle; self.confidence = confidence
        }
        public var length: Int { endFrame - startFrame }
    }

    /// Whole-frame motion relative to the shot's first frame. Positions are
    /// fractions of frame width/height so they survive a change of resolution.
    public struct MotionEstimate: Codable, Equatable, Sendable {
        public var x = AnimatedValue(0)
        public var y = AnimatedValue(0)
        /// Multiplier, 1 = unchanged.
        public var scale = AnimatedValue(1)
        /// Degrees.
        public var rotation = AnimatedValue(0)
        /// Raw per-frame paths behind the fitted curves, for comparison views.
        public var rawX: [Double] = [], rawY: [Double] = [], rawScale: [Double] = [], rawRotation: [Double] = []
        public var confidence = 0.0
        public init() {}
        public var isStatic: Bool { !x.isAnimated && !y.isAnimated && !scale.isAnimated && !rotation.isAnimated }
    }

    public struct SpeedEstimate: Codable, Equatable, Sendable {
        /// Relative to the shot's typical speed, sampled per frame.
        public var profile: [Double]
        public var confidence: Double
        public init(profile: [Double], confidence: Double) { self.profile = profile; self.confidence = confidence }
    }

    public struct EffectEstimate: Codable, Equatable, Sendable {
        /// `EffectCatalog` id. Lengths are fractions of frame width.
        public var type: String
        public var parameters: [String: Double]
        public var confidence: Double
        public init(type: String, parameters: [String: Double], confidence: Double) {
            self.type = type; self.parameters = parameters; self.confidence = confidence
        }
    }

    public struct TextSegment: Codable, Equatable, Sendable {
        public var string: String
        public var startFrame: Int
        public var endFrame: Int
        /// Normalised, origin top-left.
        public var x, y, width, height: Double
        public var confidence: Double
        public init(string: String, startFrame: Int, endFrame: Int, x: Double, y: Double, width: Double, height: Double, confidence: Double) {
            self.string = string; self.startFrame = startFrame; self.endFrame = endFrame
            self.x = x; self.y = y; self.width = width; self.height = height; self.confidence = confidence
        }
    }
}

public struct ColorStats: Codable, Equatable, Sendable {
    /// Gamma-encoded, 0…1.
    public var mean = [0.5, 0.5, 0.5]
    public var std = [0.2, 0.2, 0.2]
    public var saturation = 0.0
    public var luma = 0.5
    public var contrast = 0.2
    /// 1st, 25th, 75th and 99th luma percentiles.
    public var black = 0.0, shadows = 0.25, highlights = 0.75, white = 1.0
    /// Positive is warm.
    public var temperature = 0.0
    /// Positive is magenta.
    public var tint = 0.0
    public var palette: [RGBA] = []
    /// 8×8×8 RGB occupancy, summing to 1. Empty when unknown.
    public var histogram: [Float] = []
    public init() {}

    static func average(_ items: [(ColorStats, Double)]) -> ColorStats {
        let total = items.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return ColorStats() }
        func avg(_ f: (ColorStats) -> Double) -> Double { items.reduce(0) { $0 + f($1.0) * $1.1 } / total }
        var o = ColorStats()
        for c in 0..<3 {
            o.mean[c] = avg { $0.mean[c] }
            // Within-frame spread plus spread between frames.
            let m = o.mean[c]
            o.std[c] = avg { $0.std[c] * $0.std[c] + ($0.mean[c] - m) * ($0.mean[c] - m) }.squareRoot()
        }
        o.saturation = avg(\.saturation); o.luma = avg(\.luma); o.contrast = avg(\.contrast)
        o.black = avg(\.black); o.shadows = avg(\.shadows); o.highlights = avg(\.highlights); o.white = avg(\.white)
        o.temperature = avg(\.temperature); o.tint = avg(\.tint)
        if items.allSatisfy({ $0.0.histogram.count == 512 }) {
            var h = [Float](repeating: 0, count: 512)
            for (s, w) in items { for i in 0..<512 { h[i] += s.histogram[i] * Float(w / total) } }
            o.histogram = h
            o.palette = palette(h)
        }
        return o
    }

    static func palette(_ h: [Float], count: Int = 5) -> [RGBA] {
        var picked: [(Int, Int, Int)] = []
        for i in h.indices.sorted(by: { h[$0] > h[$1] }) where h[i] > 0.01 {
            let c = (i >> 6, (i >> 3) & 7, i & 7)
            if picked.allSatisfy({ abs($0.0 - c.0) + abs($0.1 - c.1) + abs($0.2 - c.2) >= 3 }) { picked.append(c) }
            if picked.count == count { break }
        }
        return picked.map { RGBA((Double($0.0) + 0.5) / 8, (Double($0.1) + 0.5) / 8, (Double($0.2) + 0.5) / 8) }
    }

    /// Histogram overlap after blurring bins, so near-identical colours that
    /// straddle a bin edge still count. 1 = same distribution.
    public static func similarity(_ a: ColorStats, _ b: ColorStats) -> Double? {
        guard a.histogram.count == 512, b.histogram.count == 512 else { return nil }
        let x = blur(a.histogram), y = blur(b.histogram)
        return Double(zip(x, y).reduce(Float(0)) { $0 + min($1.0, $1.1) })
    }

    private static func blur(_ h: [Float]) -> [Float] {
        var v = h
        for stride in [64, 8, 1] {
            var o = [Float](repeating: 0, count: 512)
            for i in 0..<512 {
                let c = (i / stride) % 8
                if c > 0 { o[i - stride] += v[i] * 0.25 } else { o[i] += v[i] * 0.25 }
                if c < 7 { o[i + stride] += v[i] * 0.25 } else { o[i] += v[i] * 0.25 }
                o[i] += v[i] * 0.5
            }
            v = o
        }
        return v
    }
}

/// Compact visual summary of a shot or a stretch of replacement footage.
public struct ShotDescriptor: Codable, Equatable, Sendable {
    /// Source seconds this descriptor covers.
    public var start = 0.0, end = 0.0
    public var luma = 0.5
    public var saturation = 0.0
    public var meanColor = [0.5, 0.5, 0.5]
    public var stdColor = [0.2, 0.2, 0.2]
    /// Subject centre, normalised, top-left origin; nil when none was found.
    public var subjectX: Double?, subjectY: Double?
    public var subjectSize: Double?
    public var hasFace = false
    /// Average frame-to-frame change, fraction of width per frame at 30 fps.
    public var motion = 0.0
    public var motionX = 0.0, motionY = 0.0
    public init() {}
}
