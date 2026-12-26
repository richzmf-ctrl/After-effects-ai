import Foundation

public struct MatchReport: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        /// nil when the reference has nothing to compare.
        public var score: Double?
        public var weight: Double
        /// How far the underlying detections can be trusted.
        public var confidence: Double
        public var detail: String
    }
    public var items: [Item]
    /// Confidence-weighted mean of the measurable items; nil if there are none.
    public var overall: Double? {
        let m = items.filter { $0.score != nil && $0.confidence > 0 }
        let w = m.reduce(0) { $0 + $1.weight * $1.confidence }
        return w > 0 ? m.reduce(0) { $0 + $1.score! * $1.weight * $1.confidence } / w : nil
    }
    public subscript(_ id: String) -> Item? { items.first { $0.id == id } }
}

/// Compares two blueprints produced by the same analyser: the reference's and
/// one measured from the rendered reconstruction. Scenery is not compared.
public enum MatchScorer {
    public static func compare(reference a: ReferenceBlueprint, result b: ReferenceBlueprint) -> MatchReport {
        var items: [MatchReport.Item] = []
        func add(_ id: String, _ t: String, _ s: Double?, _ w: Double, _ c: Double, _ d: String) {
            items.append(.init(id: id, title: t, score: s.map { min(max($0, 0), 1) }, weight: w, confidence: min(max(c, 0), 1), detail: d))
        }
        // Cuts, paired one-to-one within a tenth of a second.
        let ca = a.transitions.map { Double($0.frame) / a.frameRate }, cb = b.transitions.map { Double($0.frame) / b.frameRate }
        var pairs: [(Int, Int, Double)] = [], used = Set<Int>()
        for (i, t) in ca.enumerated() {
            if let j = cb.indices.filter({ !used.contains($0) }).min(by: { abs(cb[$0] - t) < abs(cb[$1] - t) }), abs(cb[j] - t) <= 0.1 {
                used.insert(j); pairs.append((i, j, abs(cb[j] - t)))
            }
        }
        let credit = pairs.reduce(0) { $0 + 1 - 0.5 * $1.2 / 0.1 }
        let conf = a.transitions.isEmpty ? 1 : a.transitions.reduce(0) { $0 + $1.confidence } / Double(a.transitions.count)
        add("cuts", "Cut timing", ca.isEmpty && cb.isEmpty ? (abs(a.duration - b.duration) < 0.1 ? 1 : 0) : 2 * credit / Double(ca.count + cb.count), 3, conf,
            "\(pairs.count) of \(ca.count) reference cuts found; \(cb.count - pairs.count) extra")

        // Transition type and length on paired cuts.
        if ca.isEmpty { add("transitions", "Transitions", nil, 2, 0, "The reference has a single shot") } else {
            let s = pairs.reduce(0.0) { acc, p in
                let x = a.transitions[p.0], y = b.transitions[p.1]
                let len = 1 - min(1, abs(Double(x.length) / a.frameRate - Double(y.length) / b.frameRate) / 0.4)
                return acc + (x.kind == y.kind ? 0.7 : 0) + 0.3 * len
            }
            let same = pairs.filter { a.transitions[$0.0].kind == b.transitions[$0.1].kind }.count
            add("transitions", "Transitions", s / Double(ca.count), 2, conf, "\(same) of \(ca.count) transitions are the same type")
        }

        // Shots overlap in time rather than by index, so an extra cut only hurts locally.
        let shots: [(ReferenceBlueprint.Shot, ReferenceBlueprint.Shot, Double)] = a.shots.compactMap { x in
            let s = Double(x.startFrame) / a.frameRate, e = Double(x.endFrame) / a.frameRate
            func overlap(_ y: ReferenceBlueprint.Shot) -> Double { min(e, Double(y.endFrame) / b.frameRate) - max(s, Double(y.startFrame) / b.frameRate) }
            guard let y = b.shots.max(by: { overlap($0) < overlap($1) }), overlap(y) > 0 else { return nil }
            return (x, y, e - s)
        }
        func weighted(_ f: (ReferenceBlueprint.Shot, ReferenceBlueprint.Shot) -> (score: Double, confidence: Double)?) -> (Double, Double, Int)? {
            var s = 0.0, w = 0.0, cw = 0.0, tw = 0.0, n = 0
            for (x, y, t) in shots { if let r = f(x, y) { s += r.score * t * r.confidence; w += t * r.confidence; cw += r.confidence * t; tw += t; n += 1 } }
            return w > 0 ? (s / w, cw / tw, n) : nil
        }

        let vel = weighted { x, y in
            guard let p = x.speed else { return nil }
            let q = y.speed?.profile ?? [1]
            var d = 0.0
            for k in 0..<32 {
                let u = (Double(k) + 0.5) / 32
                d += abs(log(sample(p.profile, u)) - log(sample(q, u)))
            }
            return (exp(-d / 32), p.confidence)
        }
        add("velocity", "Velocity", vel?.0, 1.5, vel?.1 ?? 0, vel.map { "Speed ramps compared on \($0.2) clip(s)" } ?? "No speed ramps were detected in the reference")

        let traj = weighted { x, y in
            guard !x.motion.isStatic || !y.motion.isStatic else { return nil }
            func path(_ m: ReferenceBlueprint.MotionEstimate, _ n: Int) -> [[Double]] {
                [m.x.mapValues { $0 / 0.1 }, m.y.mapValues { $0 / 0.1 }, m.scale.mapValues { log(max($0, 0.01)) / 0.2 }, m.rotation.mapValues { $0 / 10 }].map { v in
                    (0..<24).map { v.value(at: Double($0) / 23 * Double(n - 1)) }
                }
            }
            let p = path(x.motion, x.length), q = path(y.motion, y.length)
            var d = 0.0, size = 0.0
            for c in 0..<4 { for k in 0..<24 { d += abs(p[c][k] - q[c][k]); size += abs(p[c][k]) } }
            return (max(0, 1 - d / max(size, 24 * 0.5)), min(x.motion.confidence, y.motion.confidence))
        }
        add("trajectory", "Motion path", traj?.0, 2, traj?.1 ?? 0, traj.map { "Position, zoom and rotation compared on \($0.2) clip(s)" } ?? "Neither edit moves the frame")

        let col = weighted { x, y in
            func diff(_ f: (ColorStats) -> Double) -> Double { abs(f(x.color) - f(y.color)) }
            let mean = zip(x.color.mean, y.color.mean).reduce(0) { $0 + abs($1.0 - $1.1) } / 3
            let spread = zip(x.color.std, y.color.std).reduce(0) { $0 + abs($1.0 - $1.1) } / 3
            let grade = max(0, 1 - (mean * 2.2 + spread * 2.5 + diff(\.saturation) * 0.8 + diff(\.temperature) * 0.8))
            let h = ColorStats.similarity(x.color, y.color)
            return (h.map { 0.7 * grade + 0.3 * $0 } ?? grade, 1)
        }
        add("color", "Color", col?.0, 2, col?.1 ?? 0, "Exposure, contrast, balance and palette per clip")

        if let beats = a.audio?.beats, beats.count >= 4, !ca.isEmpty {
            // Each edit is judged against its own soundtrack, which may be a different song.
            let own = b.audio?.beats ?? []
            func onBeat(_ c: [Double], _ beats: [Double]) -> Double {
                guard !c.isEmpty else { return 0 }
                return Double(c.filter { t in beats.contains { abs($0 - t) < 0.07 } }.count) / Double(c.count)
            }
            let ra = onBeat(ca, beats), rb = onBeat(cb, own)
            add("beats", "Beat alignment", 1 - abs(ra - rb), 1.5, a.audio!.bpmConfidence,
                "\(Int(ra * 100))% of reference cuts and \(Int(rb * 100))% of yours land on a beat" + (own.isEmpty ? " (no beat found in your soundtrack)" : ""))
        } else { add("beats", "Beat alignment", nil, 1.5, 0, "No steady beat was found in the reference") }

        if a.texts.isEmpty { add("text", "Text placement", nil, 1, 0, "No text was detected in the reference") } else {
            let s = a.texts.map { t in b.texts.map { iou(t, a.frameRate, $0, b.frameRate) }.max() ?? 0 }.reduce(0, +) / Double(a.texts.count)
            add("text", "Text placement", s, 1, a.texts.reduce(0) { $0 + $1.confidence } / Double(a.texts.count), "Position and timing of \(a.texts.count) text item(s)")
        }

        let fx = weighted { x, y in
            let p = Dictionary(x.effects.map { ($0.type, $0.confidence) }, uniquingKeysWith: max), q = Dictionary(y.effects.map { ($0.type, $0.confidence) }, uniquingKeysWith: max)
            let keys = Set(p.keys).union(q.keys)
            guard !keys.isEmpty else { return nil }
            let both = keys.reduce(0) { $0 + min(p[$1] ?? 0, q[$1] ?? 0) }, any = keys.reduce(0) { $0 + max(p[$1] ?? 0, q[$1] ?? 0) }
            return (both / any, any / Double(keys.count))
        }
        add("effects", "Effects", fx?.0, 1, fx?.1 ?? 0, fx.map { "Detected effects compared on \($0.2) clip(s)" } ?? "No measurable effects in either edit")
        return MatchReport(items: items)
    }

    private static func sample(_ v: [Double], _ u: Double) -> Double { max(0.05, v[min(v.count - 1, Int(u * Double(v.count)))]) }

    private static func iou(_ a: ReferenceBlueprint.TextSegment, _ fa: Double, _ b: ReferenceBlueprint.TextSegment, _ fb: Double) -> Double {
        func ov(_ s: Double, _ e: Double, _ p: Double, _ q: Double) -> Double { max(0, min(e, q) - max(s, p)) }
        let t = ov(Double(a.startFrame) / fa, Double(a.endFrame) / fa, Double(b.startFrame) / fb, Double(b.endFrame) / fb)
        let lt = Double(a.endFrame - a.startFrame) / fa + Double(b.endFrame - b.startFrame) / fb - t
        let i = ov(a.x, a.x + a.width, b.x, b.x + b.width) * ov(a.y, a.y + a.height, b.y, b.y + b.height)
        let u = a.width * a.height + b.width * b.height - i
        return lt > 0 && u > 0 ? (t / lt) * (i / u).squareRoot() : 0
    }
}
