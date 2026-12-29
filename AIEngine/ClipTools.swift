import Foundation

/// Where something was seen in a frame, normalised to 0…1.
public struct SubjectSample: Codable, Equatable, Sendable {
    /// Source time in seconds.
    public var time: Double
    public var x: Double, y: Double
    /// Larger side relative to the frame.
    public var size: Double
    public init(time: Double, x: Double, y: Double, size: Double) { self.time = time; self.x = x; self.y = y; self.size = size }
}

/// Edits computed from measurements. The app measures (Vision, audio); the maths lives here.
public enum ClipTools {
    // MARK: Silence

    /// Quiet stretches, measured against the loudness of the recording itself.
    public static func silences(_ x: [Float], sampleRate: Double, minimum: Double = 0.35, padding: Double = 0.08, thresholdDB: Double = -32) -> [TimeSpan] {
        let hop = max(1, Int(sampleRate * 0.02)), n = x.count / hop
        guard n > 2 else { return [] }
        let level = (0..<n).map { i -> Double in
            var s = 0.0
            for j in i * hop..<(i + 1) * hop { s += Double(x[j]) * Double(x[j]) }
            return (s / Double(hop)).squareRoot()
        }
        // Speech level: loud but not the single loudest click.
        let loud = level.sorted()[min(n - 1, n * 95 / 100)]
        guard loud > 1e-5 else { return [TimeSpan(start: 0, end: Double(x.count) / sampleRate)] }
        let limit = loud * pow(10, thresholdDB / 20)
        var out: [TimeSpan] = [], from: Int?
        for i in 0...n {
            if i < n, level[i] < limit { from = from ?? i } else if let f = from {
                let a = Double(f) * 0.02 + (f == 0 ? 0 : padding), b = Double(i) * 0.02 - (i == n ? 0 : padding)
                if b - a >= minimum { out.append(TimeSpan(start: a, end: b)) }
                from = nil
            }
        }
        return out
    }

    // MARK: Reframing

    /// Keyframes that keep a subject in view while the clip fills the frame.
    /// `strength` 0…1: how closely to follow; small movements are ignored.
    public static func follow(_ samples: [SubjectSample], layer: inout Layer, asset: MediaAsset, comp: Composition, zoom: Double = 1, strength: Double = 1) -> Bool {
        guard samples.count > 1, layer.durationFrames > 1, asset.width > 0, asset.height > 0 else { return false }
        let w = Double(comp.width), h = Double(comp.height), z = max(zoom, 1)
        let s = max(w / Double(asset.width), h / Double(asset.height)) * z, cw = Double(asset.width) * s, ch = Double(asset.height) * s
        let sorted = samples.sorted { $0.time < $1.time }
        func at(_ t: Double, _ f: (SubjectSample) -> Double) -> Double {
            guard let j = sorted.firstIndex(where: { $0.time >= t }) else { return f(sorted.last!) }
            guard j > 0 else { return f(sorted[0]) }
            let a = sorted[j - 1], b = sorted[j]
            return f(a) + (f(b) - f(a)) * (t - a.time) / max(b.time - a.time, 1e-9)
        }
        let times = (0..<layer.durationFrames).map { layer.sourceTime(atCompFrame: Double(layer.startFrame + $0), frameRate: comp.frameRate) }
        func path(_ f: (SubjectSample) -> Double, _ size: Double, _ frame: Double) -> [Double] {
            let room = max(0, (size - frame) / 2), dead = frame * 0.04
            var held = f(sorted[0]) * size
            let raw = times.map { t -> Double in
                let p = at(t, f) * size
                if abs(p - held) > dead { held = p - (p > held ? dead : -dead) }
                return min(max((0.5 * size - held) * strength, -room), room)
            }
            return smooth(raw, radius: comp.frameRate * 0.4)
        }
        layer.focusX = 0.5; layer.focusY = 0.5
        layer.transform.scale = AnimatedValue(100 * z)
        layer.transform.anchorX = AnimatedValue(0); layer.transform.anchorY = AnimatedValue(0)
        layer.transform.positionX = CurveFitting.fit(path(\.x, cw, w), tolerance: w * 0.003, maxKeys: 40)
        layer.transform.positionY = CurveFitting.fit(path(\.y, ch, h), tolerance: h * 0.003, maxKeys: 40)
        return true
    }

    /// Makes another layer (text, a sticker, a null) move with the subject.
    public static func attach(_ samples: [SubjectSample], to target: inout Layer, clip: Layer, asset: MediaAsset, project: Project, comp: Composition, offsetX: Double = 0, offsetY: Double = 0) -> Bool {
        guard samples.count > 1 else { return false }
        let sorted = samples.sorted { $0.time < $1.time }, eval = FrameEvaluator(project: project)
        let (cw, ch) = eval.contentSize(clip, comp)
        var xs: [Double] = [], ys: [Double] = []
        for f in 0..<target.durationFrames {
            let frame = Double(target.startFrame + f), clamped = min(max(frame, Double(clip.startFrame)), Double(clip.endFrame - 1))
            let t = clip.sourceTime(atCompFrame: clamped, frameRate: comp.frameRate)
            let j = sorted.firstIndex { $0.time >= t } ?? sorted.count - 1, a = sorted[max(0, j - 1)], b = sorted[j]
            let k = b.time > a.time ? min(max((t - a.time) / (b.time - a.time), 0), 1) : 0
            let p = eval.matrix(clip, in: comp, frame: clamped).apply((a.x + (b.x - a.x) * k) * cw, (a.y + (b.y - a.y) * k) * ch)
            xs.append(p.0 - Double(comp.width) / 2 + offsetX); ys.append(p.1 - Double(comp.height) / 2 + offsetY)
        }
        target.transform.positionX = CurveFitting.fit(smooth(xs, radius: comp.frameRate * 0.06), tolerance: 1.5, maxKeys: 80)
        target.transform.positionY = CurveFitting.fit(smooth(ys, radius: comp.frameRate * 0.06), tolerance: 1.5, maxKeys: 80)
        return true
    }

    // MARK: Stabilisation

    /// `steps[i]` is the camera's movement from source frame i to i + 1:
    /// x and y as shares of the frame width and height, scale as a factor, rotation in degrees.
    public struct CameraStep: Equatable, Sendable {
        public var x, y, scale, rotation: Double
        public init(x: Double = 0, y: Double = 0, scale: Double = 1, rotation: Double = 0) { self.x = x; self.y = y; self.scale = scale; self.rotation = rotation }
    }

    /// Cancels the shaky part of the camera path and zooms in just enough to hide the edges.
    /// Returns the zoom used, or nil when the footage was already steady.
    public static func stabilise(_ steps: [CameraStep], startTime: Double, stepRate: Double, layer: inout Layer, comp: Composition, smoothness: Double = 0.6, maxZoom: Double = 1.35) -> Double? {
        guard steps.count > 2, layer.durationFrames > 2 else { return nil }
        var px = [0.0], py = [0.0], pr = [0.0], ps = [0.0]
        for s in steps { px.append(px.last! + s.x); py.append(py.last! + s.y); pr.append(pr.last! + s.rotation); ps.append(ps.last! + log(max(s.scale, 0.01))) }
        let radius = stepRate * (0.15 + 1.2 * min(max(smoothness, 0), 1))
        func jitter(_ p: [Double]) -> [Double] { zip(smooth(p, radius: radius), p).map { $0 - $1 } }
        let jx = jitter(px), jy = jitter(py), jr = jitter(pr), js = jitter(ps)
        let w = Double(comp.width), h = Double(comp.height)
        var x: [Double] = [], y: [Double] = [], r: [Double] = [], s: [Double] = [], zoom = 1.0
        for f in 0..<layer.durationFrames {
            let t = (layer.sourceTime(atCompFrame: Double(layer.startFrame + f), frameRate: comp.frameRate) - startTime) * stepRate
            let p = min(max(t, 0), Double(jx.count - 1)), i = min(Int(p), jx.count - 2), k = p - Double(i)
            func v(_ a: [Double]) -> Double { a[i] + (a[i + 1] - a[i]) * k }
            x.append(v(jx) * w); y.append(v(jy) * h); r.append(v(jr)); s.append(exp(v(js)))
            let turn = abs(r[f]) * .pi / 180, a = max(w, h) / min(w, h)
            zoom = max(zoom, (cos(turn) + a * sin(turn) + 2 * max(abs(x[f]) / w, abs(y[f]) / h)) / s[f])
        }
        guard zoom > 1.004 else { return nil }
        let k = zoom > maxZoom ? (maxZoom - 1) / (zoom - 1) : 1, z = 1 + (zoom - 1) * k
        layer.transform.anchorX = AnimatedValue(0); layer.transform.anchorY = AnimatedValue(0)
        layer.transform.positionX = CurveFitting.fit(x.map { $0 * k * z }, tolerance: 0.7, maxKeys: 400)
        layer.transform.positionY = CurveFitting.fit(y.map { $0 * k * z }, tolerance: 0.7, maxKeys: 400)
        layer.transform.rotation = CurveFitting.fit(r.map { $0 * k }, tolerance: 0.04, maxKeys: 400)
        layer.transform.scale = CurveFitting.fit(s.map { (1 + ($0 - 1) * k) * z * 100 }, tolerance: 0.15, maxKeys: 400)
        return z
    }

    /// Gaussian-weighted moving average that holds the ends.
    static func smooth(_ v: [Double], radius: Double) -> [Double] {
        guard radius > 0.5, v.count > 2 else { return v }
        let n = Int((radius * 2).rounded(.up)), w = (-n...n).map { exp(-0.5 * pow(Double($0) / radius, 2)) }
        return v.indices.map { i in
            var s = 0.0, t = 0.0
            for (j, k) in zip(-n...n, w) { let q = min(max(i + j, 0), v.count - 1); s += v[q] * k; t += k }
            return s / t
        }
    }

    // MARK: Captions

    public struct Word: Equatable, Sendable {
        public var text: String, start: Double, end: Double
        public init(_ text: String, _ start: Double, _ end: Double) { self.text = text; self.start = start; self.end = end }
    }

    /// Groups recognised words into short lines that break at pauses and sentence ends.
    public static func captions(_ words: [Word], maxCharacters: Int = 26, maxSeconds: Double = 2.6) -> [Word] {
        var out: [Word] = []
        for w in words where !w.text.isEmpty {
            if var last = out.last, w.start - last.end < 0.45, last.text.count + 1 + w.text.count <= maxCharacters, w.end - last.start <= maxSeconds, !".?!".contains(last.text.last ?? " ") {
                last.text += " " + w.text; last.end = max(last.end, w.end); out[out.count - 1] = last
            } else { out.append(w) }
        }
        for i in out.indices {
            // Hold short gaps so captions don't flicker.
            if i + 1 < out.count, out[i + 1].start - out[i].end < 0.4 { out[i].end = out[i + 1].start }
            out[i].end = max(out[i].end, out[i].start + 0.3)
            if i + 1 < out.count { out[i].end = min(out[i].end, max(out[i + 1].start, out[i].start + 0.05)) }
        }
        return out
    }
}

extension Composition {
    /// Cuts the given source-time spans out of a layer and closes the gaps. Returns seconds removed.
    public mutating func removeSpans(_ spans: [TimeSpan], from id: UUID) throws -> Double {
        guard let l = layer(id) else { throw TimelineError.layerNotFound }
        guard !l.isLocked else { throw TimelineError.layerLocked }
        guard l.timeRemap == nil, l.speed > 0 else { return 0 }
        // Later spans first, so earlier frame numbers stay valid.
        var removed = 0
        for s in spans.sorted(by: { $0.start > $1.start }) {
            guard let cur = layer(id) else { break }
            func frame(_ t: Double) -> Int { cur.startFrame + Int(((t - cur.sourceStart) / cur.speed * frameRate).rounded()) }
            let a = max(frame(s.start), cur.startFrame), b = min(frame(s.end), cur.endFrame)
            guard b - a >= 2, !(a <= cur.startFrame && b >= cur.endFrame) else { continue }
            if a == cur.startFrame {
                // The quiet part is the head: trim it and pull everything after it back.
                try trimStart(id, to: b)
                for j in layers.indices where layers[j].startFrame >= b && !layers[j].isLocked { layers[j].startFrame -= b - a }
                durationFrames = max(1, layers.map(\.endFrame).max() ?? durationFrames)
            } else {
                if b < cur.endFrame { try split(id, at: b) }
                try delete(try split(id, at: a), ripple: true)
            }
            removed += b - a
        }
        return Double(removed) / frameRate
    }
}

/// Measures how the picture as a whole moves from frame to frame, for stabilising.
public struct CameraMotionMeter: Sendable {
    private var previous: [Plane]?
    public private(set) var steps: [ClipTools.CameraStep] = []
    public init() {}

    public mutating func add(_ f: AnalysisFrame) {
        var luma = [Float](repeating: 0, count: f.width * f.height)
        for i in luma.indices { luma[i] = (0.2126 * Float(f.rgba[i * 4]) + 0.7152 * Float(f.rgba[i * 4 + 1]) + 0.0722 * Float(f.rgba[i * 4 + 2])) / 255 }
        let now = MotionEstimator.pyramid(Plane(w: f.width, h: f.height, v: luma))
        if let previous {
            let m = MotionEstimator.estimate(from: previous, to: now)
            // A cut or a completely different picture says nothing about the camera.
            steps.append(m.ncc < 0.5 ? .init() : .init(x: m.tx / Double(f.width), y: m.ty / Double(f.height), scale: exp(m.logScale), rotation: m.rotation * 180 / .pi))
        }
        previous = now
    }
}
