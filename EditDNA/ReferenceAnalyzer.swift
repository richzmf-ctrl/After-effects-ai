import Foundation

public struct TextObservation: Sendable {
    public var frame: Int
    public var string: String
    public var x, y, width, height, confidence: Double
    public init(frame: Int, string: String, x: Double, y: Double, width: Double, height: Double, confidence: Double) {
        self.frame = frame; self.string = string; self.x = x; self.y = y; self.width = width; self.height = height; self.confidence = confidence
    }
}

/// Streaming analysis: feed every frame in order with `add`, then `finish`.
/// Only small per-frame summaries are retained, so length is not a problem.
public struct ReferenceAnalysisSession: Sendable {
    private var analyzer = FrameAnalyzer()
    var metrics: [FrameMetrics] = []
    let width: Int, height: Int, frameRate: Double
    private var aw = 160.0, ah = 90.0

    public init(width: Int, height: Int, frameRate: Double) {
        self.width = width; self.height = height; self.frameRate = frameRate
    }

    public var frameCount: Int { metrics.count }

    public mutating func add(_ frame: AnalysisFrame) {
        aw = Double(frame.width); ah = Double(frame.height)
        metrics.append(analyzer.process(frame))
    }

    public func finish(audio: AudioBlueprint? = nil, texts: [TextObservation] = []) -> ReferenceBlueprint {
        var bp = ReferenceBlueprint(width: width, height: height, frameRate: frameRate, frameCount: metrics.count)
        bp.audio = audio
        bp.limitations = [
            "Original project settings, plug-in names and layer structure cannot be read from flattened video; all values are estimates.",
            "Camera movement filmed in the source footage cannot be separated from movement added in the edit.",
            "Speed changes are inferred from how much the picture moves, so they are relative and approximate.",
            "Reverse playback, film grain, lens flares, light leaks, particles, masks and exact LUTs are not detected in this version.",
        ]
        guard !metrics.isEmpty else { return bp }
        let cuts = SceneSegmenter(m: metrics, fps: frameRate, analysisWidth: aw).run()
        let edges = [0] + cuts.map(\.frame) + [metrics.count]
        for i in 0..<(edges.count - 1) {
            var shot = ReferenceBlueprint.Shot(startFrame: edges[i], endFrame: edges[i + 1])
            shot.cutConfidence = i == 0 ? 1 : cuts[i - 1].confidence
            bp.shots.append(shot)
        }
        bp.transitions = cuts.enumerated().map { i, c in classify(c, before: bp.shots[i], after: bp.shots[i + 1]) }
        for i in bp.shots.indices {
            let lead = i > 0 ? bp.transitions[i - 1] : nil, trail = i < bp.transitions.count ? bp.transitions[i] : nil
            analyse(&bp.shots[i], lead: lead, trail: trail)
        }
        bp.color = ColorStats.average(bp.shots.map { ($0.color, Double($0.length)) })
        bp.letterbox = letterbox()
        bp.texts = Self.merge(texts, frameCount: metrics.count, fps: frameRate)
        return bp
    }

    /// Descriptors for replacement footage, one per `window` seconds.
    public func descriptors(window: Double = 1) -> [ShotDescriptor] {
        let n = max(1, Int(window * frameRate))
        return stride(from: 0, to: metrics.count, by: n).map { descriptor($0..<min(metrics.count, $0 + n)) }
    }

    func descriptor(_ r: Range<Int>) -> ShotDescriptor {
        var d = ShotDescriptor()
        d.start = Double(r.lowerBound) / frameRate; d.end = Double(r.upperBound) / frameRate
        guard !r.isEmpty else { return d }
        let n = Double(r.count), norm = frameRate / 30
        d.luma = r.reduce(0) { $0 + metrics[$1].color.luma } / n
        d.saturation = r.reduce(0) { $0 + metrics[$1].color.saturation } / n
        d.meanColor = (0..<3).map { c in r.reduce(0) { $0 + metrics[$1].color.mean[c] } / n }
        d.stdColor = (0..<3).map { c in r.reduce(0) { $0 + metrics[$1].color.std[c] } / n }
        // Medians keep the cut frame from dominating.
        let inner = r.dropFirst().filter { metrics[$0].motion.ncc > 0.5 }
        d.motionX = median(inner.map { metrics[$0].motion.tx / aw }) * norm
        d.motionY = median(inner.map { metrics[$0].motion.ty / ah }) * norm
        d.motion = median(inner.map { activity(metrics[$0]) }) * norm
        return d
    }

    /// Camera plus subject movement as one number.
    private func activity(_ f: FrameMetrics) -> Double {
        let g = f.motion
        let cam = (g.tx * g.tx + g.ty * g.ty).squareRoot() / aw + abs(g.logScale) * 0.4 + abs(g.rotation) * 0.4
        return cam + f.residual * 0.5
    }

    private func letterbox() -> Double {
        // Dark frames can't tell bars from picture.
        let lit = metrics.filter { $0.color.luma > 0.08 }
        guard lit.count > 5 else { return 0 }
        let t = percentile(lit.map { Double($0.topBar) }, 0.1), b = percentile(lit.map { Double($0.bottomBar) }, 0.1)
        let bar = min(t, b)
        return bar >= 2 && abs(t - b) <= 2 ? bar / ah : 0
    }

    // MARK: Transitions

    private func classify(_ c: SceneSegmenter.Cut, before: ReferenceBlueprint.Shot, after: ReferenceBlueprint.Shot) -> ReferenceBlueprint.Transition {
        typealias T = ReferenceBlueprint.Transition
        if let k = c.kind { return T(frame: c.frame, kind: k, startFrame: c.start, endFrame: c.end, angle: c.angle, confidence: c.confidence) }
        let reach = max(2, Int(frameRate * 0.3))
        let lo = max(before.startFrame + 1, c.frame - min(reach, before.length / 3)), hi = min(after.endFrame, c.frame + min(reach, after.length / 3) + 1)
        // The cut frame itself has no meaningful inter-frame motion.
        let pre = Array(lo..<max(lo, c.frame)), post = Array(min(c.frame + 1, hi)..<hi), near = pre + post
        guard near.count >= 2 else { return T(frame: c.frame, kind: .cut, startFrame: c.frame, endFrame: c.frame, confidence: c.confidence) }

        func typical(_ f: (FrameMetrics) -> Double) -> Double {
            let out = (before.startFrame + 1..<after.endFrame).filter { $0 < lo || $0 >= hi }
            return out.count >= 4 ? percentile(out.map { f(metrics[$0]) }, 0.8) : 0
        }
        /// Frames around the cut where `f` exceeds `level`, contiguous with it.
        func extent(_ f: (FrameMetrics) -> Double, _ level: Double) -> (Int, Int) {
            var a = c.frame, b = c.frame
            for i in pre.reversed() { if f(metrics[i]) > level { a = i } else if a != c.frame || i < c.frame - 1 { break } }
            for i in post { if f(metrics[i]) > level { b = i + 1 } else if b != c.frame || i > c.frame + 1 { break } }
            return (a, max(b, c.frame + 1))
        }
        func result(_ k: TransitionKind, _ f: (FrameMetrics) -> Double, _ level: Double, _ strength: Double, angle: Double = 0) -> T {
            let e = extent(f, level)
            return T(frame: c.frame, kind: k, startFrame: e.0, endFrame: e.1, angle: angle, confidence: min(0.95, max(0.35, strength)) * c.confidence)
        }
        // Streaks towards the middle on both sides of the cut: a zoom blur too strong to follow as movement.
        let streaks = { (f: FrameMetrics) in max(0, f.radial) }
        let seen = [c.frame] + near, strongest = seen.map { streaks(metrics[$0]) }.sorted(by: >)
        if strongest[0] > 0.36, strongest[1] > 0.2, strongest[0] > typical(streaks) * 1.8 { return result(.zoomBurst, streaks, max(0.14, strongest[0] * 0.3), 0.5 + strongest[0] * 0.6) }
        let lumaBase = median((before.startFrame..<after.endFrame).filter { $0 < lo || $0 >= hi }.map { metrics[$0].color.luma })
        let window = [c.frame] + near
        let bright = window.map { metrics[$0].color.luma }.max()! - lumaBase
        if bright > 0.25 { return result(.flash, { $0.color.luma - lumaBase }, bright * 0.3, 0.5 + bright) }
        let dark = window.map { metrics[$0].color.luma }.min()!
        let flat = window.contains { metrics[$0].color.luma < 0.05 && metrics[$0].color.contrast < 0.02 }
        if flat, dark < lumaBase * 0.34 { return result(.dipToBlack, { lumaBase - $0.color.luma }, lumaBase * 0.3, 0.8) }

        let rgb = { (f: FrameMetrics) in f.rgbFit > 0.25 ? (f.rgbX * f.rgbX + f.rgbY * f.rgbY).squareRoot() / aw : 0 }
        // Blur along one direction gives a whip away when the pictures are too smeared to line up.
        let smear = { (f: FrameMetrics) in f.anisotropy > 0.45 && f.radial < 0.3 ? (f.anisotropy - 0.4) * 0.25 : 0 }
        let candidates: [(TransitionKind, (FrameMetrics) -> Double, Double)] = [
            (.whip, { [aw, ah] f in f.motion.ncc > 0.4 ? (f.motion.tx * f.motion.tx + f.motion.ty * f.motion.ty).squareRoot() / min(aw, ah) : 0 }, 0.035),
            (.zoom, { $0.motion.ncc > 0.4 ? abs($0.motion.logScale) : 0 }, 0.02),
            (.spin, { $0.motion.ncc > 0.4 ? abs($0.motion.rotation) : 0 }, 0.03),
            (.glitch, rgb, 0.012), (.whip, smear, 0.05),
        ]
        var best: (T, Double)?
        for (kind, f, floor) in candidates {
            // Second strongest frame, so one bad estimate can't create a transition.
            let v = near.map { f(metrics[$0]) }.sorted(by: >)[1]
            let need = max(floor, typical(f) * 2.5), ratio = v / need
            guard ratio > 1 else { continue }
            let top = near.max { f(metrics[$0]) < f(metrics[$1]) }!
            let g = metrics[near.filter { metrics[$0].motion.ncc > 0.4 }.max { hypot(metrics[$0].motion.tx, metrics[$0].motion.ty) < hypot(metrics[$1].motion.tx, metrics[$1].motion.ty) } ?? top].motion
            let t = result(kind, f, floor * 0.5, 0.45 + 0.15 * ratio, angle: kind == .whip ? atan2(g.ty, g.tx) * 180 / .pi : 0)
            if ratio > (best?.1 ?? 0) { best = (t, ratio) }
        }
        return best?.0 ?? T(frame: c.frame, kind: .cut, startFrame: c.frame, endFrame: c.frame, confidence: c.confidence)
    }

    // MARK: Shots

    private func analyse(_ shot: inout ReferenceBlueprint.Shot, lead: ReferenceBlueprint.Transition?, trail: ReferenceBlueprint.Transition?) {
        let r = shot.startFrame..<shot.endFrame
        // Steady part: excludes the transition's own look and movement.
        var a = r.lowerBound, b = r.upperBound
        if let lead, lead.kind != .cut { a = min(max(a, lead.endFrame), r.upperBound - 1) }
        if let trail, trail.kind != .cut { b = max(min(b, trail.startFrame), a + 1) }
        let body = a..<b
        shot.color = ColorStats.average(body.map { (metrics[$0].color, 1) })
        shot.descriptor = descriptor(body)
        shot.freezes = freezes(r)
        motion(&shot, body)
        speed(&shot, body)
        effects(&shot, body)
    }

    private func freezes(_ r: Range<Int>) -> [ReferenceBlueprint.FrameRange] {
        // A shot that never moves is a still, not a freeze.
        let still = r.dropFirst().filter { metrics[$0].diff < 0.0012 }
        guard Double(still.count) < Double(r.count) * 0.9 else { return [] }
        let need = max(4, Int(frameRate * 0.15))
        var out: [ReferenceBlueprint.FrameRange] = [], start: Int?
        for i in (r.lowerBound + 1)...r.upperBound {
            let s = i < r.upperBound && metrics[i].diff < 0.0012
            if s, start == nil { start = i - 1 }
            if !s, let q = start { if i - q >= need { out.append(.init(start: q, end: i)) }; start = nil }
        }
        return out
    }

    private func motion(_ shot: inout ReferenceBlueprint.Shot, _ body: Range<Int>) {
        let n = shot.length
        guard n >= 3 else { return }
        var x = [0.0], y = [0.0], s = [0.0], rot = [0.0], good = 0.0, total = 0.0
        for i in (shot.startFrame + 1)..<shot.endFrame {
            let g = metrics[i].motion, inBody = i > body.lowerBound && i < body.upperBound
            let ok = g.ncc > 0.5 && inBody
            if inBody { total += 1; good += max(0, min(1, (g.ncc - 0.4) / 0.5)) }
            // Positions of the frame centre accumulate through the zoom.
            let c = exp(g.logScale) * cos(g.rotation), q = exp(g.logScale) * sin(g.rotation)
            let px = x.last!, py = y.last!
            x.append(ok ? c * px - q * py + g.tx : px)
            y.append(ok ? q * px + c * py + g.ty : py)
            s.append(s.last! + (ok ? g.logScale : 0))
            rot.append(rot.last! + (ok ? g.rotation * 180 / .pi : 0))
        }
        let quality = total > 0 ? good / total : 0
        shot.motion.rawX = x.map { $0 / aw }; shot.motion.rawY = y.map { $0 / ah }
        shot.motion.rawScale = s.map(exp); shot.motion.rawRotation = rot

        // Split into a slow path (keyframes) and fast jitter (shake).
        let radius = max(1, Int(frameRate * 0.13))
        func smooth(_ v: [Double]) -> [Double] { smoothClamped(smoothClamped(v, radius), radius) }
        let sx = smooth(shot.motion.rawX), sy = smooth(shot.motion.rawY), sr = smooth(rot)
        let jx = zip(shot.motion.rawX, sx).map(-), jy = zip(shot.motion.rawY, sy).map(-), jr = zip(rot, sr).map(-)
        let inner = (body.lowerBound - shot.startFrame)..<(body.upperBound - shot.startFrame)
        func rms(_ v: [Double]) -> Double { (inner.reduce(0) { $0 + v[$1] * v[$1] } / Double(max(1, inner.count))).squareRoot() }
        let ax = rms(jx), ay = rms(jy) * ah / aw, amp = (ax * ax + ay * ay).squareRoot()
        let dominant = ax >= ay ? jx : jy
        var crossings = 0
        for i in inner.dropFirst() where (dominant[i] > 0) != (dominant[i - 1] > 0) { crossings += 1 }
        let hz = Double(crossings) / 2 / (Double(max(1, inner.count)) / frameRate)
        let shaking = amp > 0.003 && hz > 2.5 && inner.count >= 8
        if shaking {
            shot.effects.append(.init(type: "shake", parameters: [
                "amplitude": amp * 1.41, "frequency": min(hz, frameRate / 2), "rotation": min(20, rms(jr) * 1.41)],
                confidence: min(0.85, 0.35 + amp * 25) * quality))
        }
        let vx = shaking ? sx : shot.motion.rawX, vy = shaking ? sy : shot.motion.rawY, vr = shaking ? sr : rot
        shot.motion.x = CurveFitting.fit(vx, tolerance: 0.008, maxKeys: 10)
        shot.motion.y = CurveFitting.fit(vy, tolerance: 0.008, maxKeys: 10)
        shot.motion.scale = CurveFitting.fit(shot.motion.rawScale, tolerance: 0.012, maxKeys: 10)
        shot.motion.rotation = CurveFitting.fit(vr, tolerance: 0.5, maxKeys: 10)
        shot.motion.confidence = quality
    }

    private func smoothClamped(_ v: [Double], _ radius: Int) -> [Double] {
        guard v.count > 1 else { return v }
        // Extend linearly so ends of a steady pan are not pulled inwards.
        let k = min(radius, v.count - 1)
        let head = (1...k).reversed().map { 2 * v[0] - v[$0] }, tail = (1...k).map { 2 * v[v.count - 1] - v[v.count - 1 - $0] }
        return Array(movingAverage(head + v + tail, radius: k)[k..<(k + v.count)])
    }

    private func speed(_ shot: inout ReferenceBlueprint.Shot, _ body: Range<Int>) {
        guard shot.length >= Int(frameRate * 0.5), body.count >= 8 else { return }
        var v = (shot.startFrame..<shot.endFrame).map { i in body.contains(i) && i > shot.startFrame ? activity(metrics[i]) : -1 }
        // Hold the nearest steady value through transitions.
        guard let f = v.first(where: { $0 >= 0 }), let l = v.last(where: { $0 >= 0 }) else { return }
        let firstIndex = v.firstIndex { $0 >= 0 }!, lastIndex = v.lastIndex { $0 >= 0 }!
        for i in v.indices where v[i] < 0 { v[i] = i < firstIndex ? f : i > lastIndex ? l : f }
        let s = movingAverage(movingAverage(v, radius: max(1, Int(frameRate * 0.07))), radius: max(1, Int(frameRate * 0.07)))
        let mid = median(s)
        guard mid > 0.001 else { return }
        let hi = percentile(s, 0.92), lo = max(percentile(s, 0.08), mid * 0.05)
        guard hi / lo > 2.5 else { return }
        let mean = s.reduce(0, +) / Double(s.count)
        shot.speed = .init(profile: s.map { min(max($0 / mean, 0.1), 5) }, confidence: min(0.6, 0.2 + 0.08 * hi / lo))
    }

    private func effects(_ shot: inout ReferenceBlueprint.Shot, _ body: Range<Int>) {
        let m = body.map { metrics[$0] }
        guard m.count >= 3 else { return }
        func add(_ t: String, _ p: [String: Double], _ c: Double) { if c >= 0.15 { shot.effects.append(.init(type: t, parameters: p, confidence: min(c, 0.95))) } }

        let dx = median(m.map(\.rgbX)) / aw, dy = median(m.map(\.rgbY)) / aw, split = (dx * dx + dy * dy).squareRoot()
        let fit = median(m.map(\.rgbFit))
        if split > 0.0025, fit > 0.2 {
            // The effect moves red and blue by ±amount, so half the separation.
            add("rgbSplit", ["amount": split / 2, "angle": atan2(dy, dx) * 180 / .pi], fit * min(1, split / 0.005))
        }

        let corner = m.map(\.cornerRatio), cr = median(corner)
        let spread = percentile(corner, 0.9) - percentile(corner, 0.1)
        if cr < 0.6 { add("vignette", ["amount": min(0.9, 1 - cr), "size": 0.6, "softness": 0.6], min(0.6, (0.75 - cr)) * (spread < 0.15 ? 1 : 0.5)) }

        // Black bars at both sides during one shot, the way edits frame a picture as a card.
        let left = m.map { Double($0.leftBar) }, right = m.map { Double($0.rightBar) }, wide = min(median(left), median(right))
        if wide >= aw * 0.025, wide < aw * 0.3, abs(median(left) - median(right)) <= max(2, aw * 0.02), percentile(left, 0.8) - percentile(left, 0.2) <= 3, percentile(right, 0.8) - percentile(right, 0.2) <= 3 {
            add("frameCrop", ["toFrame": 1, "sides": wide / aw, "ends": 0], 0.7)
        }

        let halo = median(m.map(\.halo))
        if halo > 0.06 { add("glow", ["intensity": min(1.5, halo * 6), "threshold": 0.65, "radius": 0.06], min(0.45, 0.15 + halo * 1.5)) }

        let luma = m.map(\.color.luma), trend = movingAverage(luma, radius: max(2, Int(frameRate * 0.15)))
        let jitter = zip(luma, trend).map(-)
        let amp = (jitter.reduce(0) { $0 + $1 * $1 } / Double(jitter.count)).squareRoot()
        let crossings = zip(jitter, jitter.dropFirst()).filter { ($0 > 0) != ($1 > 0) }.count
        let hz = Double(crossings) / 2 / (Double(m.count) / frameRate)
        if amp > 0.02, hz > 3, m.count >= 10 { add("flicker", ["amount": min(1, amp * 3), "rate": min(30, hz * 2)], min(0.7, 0.3 + amp * 5)) }

        // In-shot flash peaks away from the cuts.
        let base = median(luma)
        if let peak = luma.max(), peak - base > 0.25, m.count > 6 {
            let at = luma.firstIndex(of: peak)!
            add("exposureFlash", ["amount": min(1, (peak - base) / max(0.1, 1 - base)), "frame": Double(body.lowerBound + at - shot.startFrame),
                                  "length": Double(luma.filter { $0 > base + (peak - base) * 0.4 }.count)], min(0.85, 0.4 + (peak - base)))
        }
        // Fast-moving, strongly directional frames look motion blurred.
        let moving = m.filter { ($0.motion.tx * $0.motion.tx + $0.motion.ty * $0.motion.ty).squareRoot() / aw > 0.012 }
        if moving.count >= max(3, m.count / 6), !m.isEmpty {
            let still = median(m.map(\.sharpness)), fast = median(moving.map(\.sharpness))
            add("motionBlur", ["shutterAngle": 180], still > 0 && fast < still * 0.92 ? min(0.6, 0.3 + (1 - fast / still)) : 0.2)
        }
    }

    // MARK: Text

    static func merge(_ obs: [TextObservation], frameCount: Int, fps: Double) -> [ReferenceBlueprint.TextSegment] {
        var open: [(seg: ReferenceBlueprint.TextSegment, last: Int)] = [], done: [ReferenceBlueprint.TextSegment] = []
        let frames = Set(obs.map(\.frame)).sorted()
        let step = zip(frames, frames.dropFirst()).map { $1 - $0 }.min() ?? Int(fps / 2)
        for f in frames {
            for o in obs where o.frame == f && !o.string.trimmingCharacters(in: .whitespaces).isEmpty {
                if let i = open.firstIndex(where: { f - $0.last <= step * 2 && similar($0.seg.string, o.string) && abs($0.seg.y - o.y) < 0.12 }) {
                    if open[i].last == f { continue }
                    open[i].last = f
                    open[i].seg.endFrame = min(frameCount, f + step)
                    if o.confidence > open[i].seg.confidence { open[i].seg.string = o.string; open[i].seg.confidence = o.confidence }
                } else {
                    open.append((.init(string: o.string, startFrame: f, endFrame: min(frameCount, f + step), x: o.x, y: o.y, width: o.width, height: o.height, confidence: o.confidence), f))
                }
            }
            for e in open where f - e.last > step * 2 { done.append(e.seg) }
            open.removeAll { f - $0.last > step * 2 }
        }
        return (done + open.map(\.seg)).sorted { ($0.startFrame, $0.y) < ($1.startFrame, $1.y) }
    }

    /// Edit distance under a quarter of the longer string.
    static func similar(_ a: String, _ b: String) -> Bool {
        let x = Array(a.lowercased()), y = Array(b.lowercased())
        if x == y { return true }
        guard !x.isEmpty, !y.isEmpty else { return false }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var diag = row[0]
            row[0] = i
            for j in 1...y.count {
                let t = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, diag + (x[i - 1] == y[j - 1] ? 0 : 1))
                diag = t
            }
        }
        return Double(row[y.count]) <= 0.25 * Double(max(x.count, y.count))
    }
}

/// Finds hard cuts, cuts hidden inside flashes or dips, and dissolves.
struct SceneSegmenter {
    struct Cut { var frame: Int; var confidence: Double; var kind: TransitionKind?; var start: Int; var end: Int; var angle = 0.0 }
    let m: [FrameMetrics]
    let fps: Double
    let analysisWidth: Double

    /// How unlike two arbitrary frames are, 0 (same scene) … 1.
    func dissimilarity(_ a: Int, _ b: Int) -> Double {
        let h = 0.5 * Double(zip(m[a].color.histogram, m[b].color.histogram).reduce(Float(0)) { $0 + abs($1.0 - $1.1) })
        let g = MotionEstimator.estimate(from: [m[a].thumb.normalised()], to: [m[b].thumb.normalised()])
        return 0.4 * h + 0.6 * (1 - max(0, g.ncc))
    }

    /// Alignment quality, discounted when it needs a jump no camera move makes:
    /// with enough freedom, unrelated pictures can be made to correlate.
    private func continuity(_ i: Int) -> Double {
        let g = m[i].motion, w = Double(m[i].thumb.w), h = Double(m[i].thumb.h), k = analysisWidth / w
        let shift = max(abs(g.tx) / k / w, abs(g.ty) / k / h)
        return max(0, g.ncc - max(0, abs(g.logScale) - 0.25) - max(0, abs(g.rotation) - 0.12) - 0.8 * max(0, shift - 0.3))
    }

    /// Nearly featureless and very bright or dark. A dark scene still has a little structure; black has none.
    private func blank(_ i: Int) -> Bool { m[i].color.luma > 0.8 ? m[i].color.contrast < 0.045 : m[i].color.luma < 0.06 && m[i].color.contrast < 0.014 }

    func run() -> [Cut] {
        let n = m.count
        guard n > 4 else { return [] }
        // Structure change is what makes a cut; colour change alone is lighting.
        let score = (0..<n).map { i -> Double in
            i == 0 ? 0 : 0.6 * (1 - continuity(i)) + 0.4 * m[i].histDistance
        }
        var cuts: [Cut] = []
        for i in 1..<n where score[i] > 0.3 && continuity(i) < (m[i].histDistance > 0.6 ? 0.85 : 0.7) && m[i].diff > 0.015 {
            let around = (max(1, i - 6)...min(n - 1, i + 6)).filter { abs($0 - i) > 1 }.map { score[$0] }
            let local = median(around)
            guard score[i] >= (score[max(0, i - 1)]), i + 1 >= n || score[i] > score[i + 1] else { continue }
            guard score[i] > local * 1.8 + 0.12 else { continue }
            // Compare frames clear of the boundary: a passing glitch returns to the same scene.
            cuts.append(Cut(frame: i, confidence: min(1, 0.35 + score[i]), kind: nil, start: i, end: i))
        }
        cuts += softened(avoiding: cuts)
        cuts = mergeBlanks(cuts)
        cuts = dropPassing(cuts)
        cuts = cuts.map { $0.kind == nil ? gradual($0) : $0 }
        cuts += wipes(avoiding: cuts)
        cuts += dissolves(avoiding: cuts)
        cuts.sort { $0.frame < $1.frame }
        var out: [Cut] = []
        for c in cuts {
            if let l = out.last, c.frame - l.frame < 3 { if c.confidence > l.confidence { out[out.count - 1] = c } } else if c.frame >= 2, n - c.frame >= 2 { out.append(c) }
        }
        return out
    }

    /// Cuts into and out of a white or black gap are one transition.
    private func mergeBlanks(_ cuts: [Cut]) -> [Cut] {
        var out: [Cut] = [], used = Set<Int>()
        var i = 0
        let n = m.count, longest = Int(fps * 0.7)
        while i < n {
            guard blank(i) else { i += 1; continue }
            var j = i
            while j < n, blank(j) { j += 1 }
            let near = cuts.indices.filter { cuts[$0].frame >= i - 3 && cuts[$0].frame <= j + 3 }
            if j - i <= longest, i > 2, j < n - 2 {
                near.forEach { used.insert($0) }
                if dissimilarity(max(0, i - 3), min(n - 1, j + 2)) > 0.32 {
                    let bright = m[(i + j - 1) / 2].color.luma > 0.5
                    out.append(Cut(frame: (i + j) / 2, confidence: 0.9, kind: bright ? .flash : .dipToBlack, start: max(0, i - 2), end: min(n, j + 2)))
                }
            }
            i = j
        }
        return cuts.indices.filter { !used.contains($0) }.map { cuts[$0] } + out
    }

    /// Two close cuts whose outer frames match are a flash or glitch, not a new scene.
    private func dropPassing(_ cuts: [Cut]) -> [Cut] {
        let s = cuts.sorted { $0.frame < $1.frame }
        var drop = Set<Int>()
        for i in s.indices.dropLast() where !drop.contains(i) {
            let a = s[i], b = s[i + 1]
            if b.frame - a.frame <= max(2, Int(fps * 0.12)), a.frame > 1, b.frame + 1 < m.count, dissimilarity(a.frame - 1, b.frame + 1) < 0.25 {
                drop.insert(i); drop.insert(i + 1)
            }
        }
        return s.indices.filter { !drop.contains($0) }.map { s[$0] }
    }

    /// Cuts with one mixed frame in between, which is what changing a video's frame rate leaves behind.
    private func softened(avoiding cuts: [Cut]) -> [Cut] {
        (2..<max(2, m.count - 2)).compactMap { i in
            let quiet = median(((i - 2)...(i + 2)).map { m[$0].diff })
            guard min(m[i].diff, m[i + 1].diff) > max(0.015, quiet * 0.9), m[i - 1].diff < m[i].diff * 0.5, i + 2 >= m.count || m[i + 2].diff < m[i + 1].diff * 0.5,
                  !cuts.contains(where: { abs($0.frame - i) <= 3 }) else { return nil }
            let a = m[i - 1].thumb.v, b = m[i + 1].thumb.v, t = m[i].thumb.v
            var dot: Float = 0, dd: Float = 0, sep: Float = 0, rest: Float = 0
            for p in a.indices { let d = b[p] - a[p]; dot += (t[p] - a[p]) * d; dd += d * d; sep += abs(d) }
            let al = dot / max(dd, 1e-6)
            for p in a.indices { rest += abs(t[p] - a[p] - al * (b[p] - a[p])) }
            guard al > 0.15, al < 0.85, rest < sep * 0.3, dissimilarity(i - 1, i + 1) > 0.42 else { return nil }
            return Cut(frame: al >= 0.5 ? i : i + 1, confidence: 0.7, kind: nil, start: i, end: i)
        }
    }

    /// Reveals so gradual that no single frame looked like a cut.
    private func wipes(avoiding cuts: [Cut]) -> [Cut] {
        let odd = m.map { $0.motion.ncc < 0.93 }
        var found: [Cut] = []
        for i in stride(from: 5, to: m.count - 8, by: 2) where !cuts.contains(where: { $0.end >= i - 4 && $0.start <= i + 5 }) && odd[(i - 3)...(i + 3)].filter({ $0 }).count >= 3 {
            var c = gradual(Cut(frame: i, confidence: 0, kind: nil, start: i, end: i))
            guard let k = c.kind, k != .crossfade, dissimilarity(c.start, c.end) > 0.35 else { continue }
            c.frame = (c.start + c.end) / 2
            found.append(c)
        }
        var out: [Cut] = []
        for c in found.sorted(by: { $0.confidence > $1.confidence }) where !out.contains(where: { $0.end + 4 >= c.start && $0.start - 4 <= c.end }) { out.append(c) }
        return out
    }

    /// Looks again at an abrupt change: some are quick dissolves, or wipes in which every
    /// part of the picture already shows either one scene or the other.
    private func gradual(_ c: Cut) -> Cut {
        let n = m.count
        var best: (Cut, Double)?
        for i in max(0, c.frame - 4)..<c.frame {
            for e in [c.frame + 2, c.frame + 3, c.frame + 5, c.frame + 7, c.frame + 10] where e < n && e - i >= 4 {
                let a = m[i].thumb.v, b = m[e].thumb.v, w = m[i].thumb.w, count = Float(a.count)
                let telling = a.indices.filter { abs(b[$0] - a[$0]) > 0.07 }
                guard telling.count > a.count / 5 else { continue }
                // At a real cut nearly all of the change happens in one step.
                let steps = ((i + 1)...e).map { m[$0].diff }
                guard steps.max()! < steps.reduce(0, +) * 0.8 else { continue }
                var sep: Float = 0, dd: Float = 0
                for p in a.indices { let d = b[p] - a[p]; sep += abs(d); dd += d * d }
                sep /= count
                var shares: [Float] = [], alphas: [Float] = [], either: Float = 0, blend: Float = 0, when = [Float](repeating: Float(e - i), count: telling.count)
                for j in (i + 1)..<e {
                    let t = m[j].thumb.v
                    var dot: Float = 0
                    for p in a.indices { dot += (t[p] - a[p]) * (b[p] - a[p]) }
                    let al = dot / dd
                    var share = 0, near: Float = 0, mixed: Float = 0
                    for (q, p) in telling.enumerated() {
                        let da = abs(t[p] - a[p]), db = abs(t[p] - b[p])
                        near += min(da, db); mixed += abs(t[p] - a[p] - al * (b[p] - a[p]))
                        if db < da { share += 1; when[q] = min(when[q], Float(j - i)) }
                    }
                    either = max(either, near / Float(telling.count) / sep); blend = max(blend, mixed / Float(telling.count) / sep)
                    shares.append(Float(share) / Float(telling.count)); alphas.append(al)
                }
                func rises(_ v: [Float]) -> Bool { zip(v, v.dropFirst()).allSatisfy { $1 > $0 - 0.06 } }
                let between = shares.filter { $0 > 0.12 && $0 < 0.88 }.count, partly = alphas.filter { $0 > 0.12 && $0 < 0.88 }.count
                // Camera movement explains itself; a wipe keeps changing the picture in ways no movement does.
                let unexplained = ((i + 1)...e).filter { $0 != c.frame && m[$0].motion.ncc < 0.93 }.count
                if between >= 3, unexplained >= 2, rises(shares), either < 0.3, either < blend * 0.62 {
                    let (kind, angle) = shape(telling.map { ($0 % w, $0 / w) }, when, w, m[i].thumb.h)
                    let q = Double(either) + 0.004 * Double(e - i)
                    if q < best?.1 ?? .infinity { best = (Cut(frame: c.frame, confidence: min(0.9, 1 - Double(either)), kind: kind, start: i, end: e, angle: angle), q) }
                } else if partly >= 2, rises(alphas), blend < 0.35, blend < either {
                    let q = 0.1 + Double(blend) + 0.004 * Double(e - i)
                    if q < best?.1 ?? .infinity { best = (Cut(frame: c.frame, confidence: min(0.85, 0.95 - Double(blend)), kind: .crossfade, start: i, end: e), q) }
                }
            }
        }
        return best?.0 ?? c
    }

    /// Which wipe it is, from when each part of the picture changed.
    private func shape(_ at: [(Int, Int)], _ when: [Float], _ w: Int, _ h: Int) -> (TransitionKind, Double) {
        let n = Double(at.count), t = when.map(Double.init), mt = t.reduce(0, +) / n
        func correlation(_ v: [Double]) -> (r: Double, slope: Double) {
            let mv = v.reduce(0, +) / n
            var vv = 0.0, tt = 0.0, vt = 0.0
            for i in v.indices { vv += (v[i] - mv) * (v[i] - mv); tt += (t[i] - mt) * (t[i] - mt); vt += (v[i] - mv) * (t[i] - mt) }
            return vv > 0 && tt > 0 ? (vt / (vv * tt).squareRoot(), vt / vv) : (0, 0)
        }
        let x = correlation(at.map { Double($0.0) }), y = correlation(at.map { Double($0.1) })
        let r = correlation(at.map { p in hypot(Double(p.0) - Double(w - 1) / 2, Double(p.1) - Double(h - 1) / 2) })
        let straight = (x.r * x.r + y.r * y.r).squareRoot()
        if straight > 0.88 { return (.linearWipe, atan2(y.slope, x.slope) * 180 / .pi) }
        if r.r > 0.85 { return (.irisWipe, 0) }
        // It may still lean to one side.
        return (.liquid, x.slope < 0 ? 180 : 0)
    }

    /// A dissolve's middle frames are blends of its two ends.
    private func dissolves(avoiding cuts: [Cut]) -> [Cut] {
        let n = m.count
        var found: [(Cut, Double)] = []
        let lengths = [6, 10, 15, 22, 32].filter { Double($0) <= fps * 1.3 && $0 + 2 < n }
        for len in lengths {
            for i in stride(from: 0, to: n - len, by: 2) {
                let e = i + len
                if cuts.contains(where: { $0.end >= i && $0.start <= e }) { continue }
                let a = m[i].thumb.v, b = m[e].thumb.v, k = Float(a.count)
                var sep: Float = 0, dd: Float = 0
                for p in a.indices { let d = b[p] - a[p]; sep += abs(d); dd += d * d }
                sep /= k
                guard sep > 0.09 else { continue }
                var worst = 0.0, alphas: [Double] = []
                for j in stride(from: i + 1, to: e, by: max(1, len / 6)) {
                    let t = m[j].thumb.v
                    var dot: Float = 0
                    for p in a.indices { dot += (t[p] - a[p]) * (b[p] - a[p]) }
                    let al = dot / dd
                    var r: Float = 0
                    for p in a.indices { r += abs(t[p] - a[p] - al * (b[p] - a[p])) }
                    worst = max(worst, Double(r / k / sep))
                    if worst > 0.3 { break }
                    alphas.append(Double(al))
                }
                guard worst <= 0.3, let f = alphas.first, let l = alphas.last, f < 0.45, l > 0.55,
                      zip(alphas, alphas.dropFirst()).allSatisfy({ $1 > $0 - 0.05 }),
                      alphas.filter({ $0 > 0.15 && $0 < 0.85 }).count >= 2 else { continue }
                // Same picture getting brighter is an exposure change.
                guard dissimilarity(i, e) > 0.35 else { continue }
                // Prefer the tightest window that contains the whole change.
                let q = Double(sep) * (1 - worst) / (1 + Double(len) * 0.001)
                // Edges and centre come from where the blend actually is.
                var lo = i, hi = e, mid = i + len / 2, midErr: Float = 9
                for j in i...e {
                    let t = m[j].thumb.v
                    var dot: Float = 0
                    for p in a.indices { dot += (t[p] - a[p]) * (b[p] - a[p]) }
                    let al = dot / dd
                    if al < 0.04 { lo = j }
                    if al > 0.96, hi == e { hi = j }
                    if abs(al - 0.5) < midErr { midErr = abs(al - 0.5); mid = j }
                }
                found.append((Cut(frame: mid, confidence: 0.55 + 0.35 * (1 - worst / 0.3), kind: .crossfade, start: lo, end: max(hi, lo + 2)), q))
            }
        }
        var out: [Cut] = []
        for (c, _) in found.sorted(by: { $0.1 > $1.1 }) where !out.contains(where: { $0.end + 4 >= c.start && $0.start - 4 <= c.end }) { out.append(c) }
        return out
    }
}
