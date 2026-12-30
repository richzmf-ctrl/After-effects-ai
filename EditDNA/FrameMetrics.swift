import Foundation

/// A small upright RGBA frame. ~160 px on the long side is intended.
public struct AnalysisFrame: Sendable {
    public var width: Int
    public var height: Int
    public var rgba: [UInt8]
    public init(width: Int, height: Int, rgba: [UInt8]) {
        precondition(rgba.count >= width * height * 4 && width >= 16 && height >= 16)
        self.width = width; self.height = height; self.rgba = rgba
    }
    /// Suitable analysis size for a source of the given dimensions.
    public static func size(forWidth w: Int, height h: Int, long: Int = 160) -> (Int, Int) {
        let k = Double(long) / Double(max(w, h, 1))
        return (max(16, Int((Double(w) * k / 2).rounded()) * 2), max(16, Int((Double(h) * k / 2).rounded()) * 2))
    }
}

/// Per-frame measurements kept for the whole clip (~4 KB each).
struct FrameMetrics: Sendable {
    var color: ColorStats
    var motion = GlobalMotion()
    /// Mean absolute luma difference to the previous frame.
    var diff = 0.0
    /// Mean absolute difference left after aligning the global motion.
    var residual = 0.0
    var histDistance = 0.0
    /// R-to-B displacement in analysis pixels, and how well it explains the channels.
    var rgbX = 0.0, rgbY = 0.0, rgbFit = 0.0
    /// Gradient anisotropy 0…1 and the direction of least gradient (blur axis, degrees).
    var anisotropy = 0.0, blurAngle = 0.0
    var sharpness = 0.0
    /// Streaks pointing away from the middle (towards 1, zoom blur) or running round it (towards −1, spin blur); about 0 in ordinary pictures.
    var radial = 0.0
    /// Edge-to-centre luma ratio.
    var cornerRatio = 1.0
    var halo = 0.0
    var topBar = 0, bottomBar = 0, leftBar = 0, rightBar = 0
    var thumb: Plane
}

struct FrameAnalyzer {
    private var previous: (pyramid: [Plane], luma: Plane, hist: [Float])?

    mutating func process(_ f: AnalysisFrame) -> FrameMetrics {
        let w = f.width, h = f.height, n = w * h
        var luma = [Float](repeating: 0, count: n), r = luma, b = luma
        var hist = [Float](repeating: 0, count: 512), lh = [Int](repeating: 0, count: 256)
        var sum = [0.0, 0.0, 0.0], sq = [0.0, 0.0, 0.0], sat = 0.0
        f.rgba.withUnsafeBufferPointer { p in
            for i in 0..<n {
                let R = p[i * 4], G = p[i * 4 + 1], B = p[i * 4 + 2]
                let fr = Float(R) / 255, fg = Float(G) / 255, fb = Float(B) / 255
                let l = 0.2126 * fr + 0.7152 * fg + 0.0722 * fb
                luma[i] = l; r[i] = fr; b[i] = fb
                hist[(Int(R >> 5) << 6) | (Int(G >> 5) << 3) | Int(B >> 5)] += 1
                lh[Int(l * 255 + 0.5)] += 1
                let d = [Double(fr), Double(fg), Double(fb)]
                sum[0] += d[0]; sum[1] += d[1]; sum[2] += d[2]
                sq[0] += d[0] * d[0]; sq[1] += d[1] * d[1]; sq[2] += d[2] * d[2]
                let mx = max(fr, fg, fb), mn = min(fr, fg, fb)
                sat += mx > 0.02 ? Double((mx - mn) / mx) : 0
            }
        }
        let N = Double(n)
        for i in 0..<512 { hist[i] /= Float(n) }
        var c = ColorStats()
        for i in 0..<3 {
            c.mean[i] = sum[i] / N
            c.std[i] = max(0, sq[i] / N - c.mean[i] * c.mean[i]).squareRoot()
        }
        c.saturation = sat / N
        c.luma = 0.2126 * c.mean[0] + 0.7152 * c.mean[1] + 0.0722 * c.mean[2]
        c.histogram = hist
        func pct(_ q: Double) -> Double {
            var acc = 0
            for i in 0..<256 { acc += lh[i]; if Double(acc) >= q * N { return Double(i) / 255 } }
            return 1
        }
        c.black = pct(0.01); c.shadows = pct(0.25); c.highlights = pct(0.75); c.white = pct(0.99)
        let plane = Plane(w: w, h: h, v: luma)
        let mean = Float(c.luma)
        var spread: Float = 0
        for l in luma { spread += (l - mean) * (l - mean) }
        c.contrast = Double((spread / Float(n)).squareRoot())
        c.temperature = c.mean[0] - c.mean[2]
        c.tint = (c.mean[0] + c.mean[2]) / 2 - c.mean[1]

        let pyr = MotionEstimator.pyramid(plane)
        var thumb = plane
        while max(thumb.w, thumb.h) > 48 { thumb = thumb.half() }
        var m = FrameMetrics(color: c, thumb: thumb)
        gradients(plane, &m)
        rgbShift(r, b, w, h, &m)
        vignetteAndHalo(plane, &m)
        bars(plane, &m)

        if let p = previous, p.luma.v.count == n {
            var d: Float = 0
            for i in 0..<n { d += abs(luma[i] - p.luma.v[i]) }
            m.diff = Double(d) / N
            m.histDistance = 0.5 * Double(zip(hist, p.hist).reduce(Float(0)) { $0 + abs($1.0 - $1.1) })
            if m.diff > 0.0004 {
                m.motion = MotionEstimator.estimate(from: p.pyramid, to: pyr)
                m.residual = Self.residual(p.luma, plane, m.motion)
            } else { m.motion.ncc = 1 }
        } else { m.motion.ncc = 1 }
        previous = (pyr, plane, hist)
        return m
    }

    static func residual(_ a: Plane, _ b: Plane, _ m: GlobalMotion) -> Double {
        let c = Float(exp(m.logScale) * cos(m.rotation)), s = Float(exp(m.logScale) * sin(m.rotation))
        let cx = Float(a.w - 1) / 2, cy = Float(a.h - 1) / 2
        var d: Float = 0, n: Float = 0
        for y in stride(from: 0, to: a.h, by: 2) { for x in stride(from: 0, to: a.w, by: 2) {
            let u = Float(x) - cx, v = Float(y) - cy
            let px = Int(c * u - s * v + Float(m.tx) + cx + 0.5), py = Int(s * u + c * v + Float(m.ty) + cy + 0.5)
            guard px >= 0, py >= 0, px < b.w, py < b.h else { continue }
            d += abs(b.v[py * b.w + px] - a.v[y * a.w + x]); n += 1
        } }
        return n > 0 ? Double(d / n) : 0
    }

    private func gradients(_ p: Plane, _ m: inout FrameMetrics) {
        var xx: Float = 0, yy: Float = 0, xy: Float = 0, lap: Float = 0, out: Float = 0, round: Float = 0, level: Float = 0, ring: Float = 0
        let w = p.w, h = p.h, cx = Float(w - 1) / 2, cy = Float(h - 1) / 2, clear = Float(min(w, h)) * 0.12
        // Black bars would count as strong level edges.
        let mx = max(1, w / 20), my = max(1, h / 20)
        for y in my..<(h - my) { for x in mx..<(w - mx) {
            let i = y * w + x
            let gx = p.v[i + 1] - p.v[i - 1], gy = p.v[i + w] - p.v[i - w]
            xx += gx * gx; yy += gy * gy; xy += gx * gy
            let cross: Float = p.v[i - 1] + p.v[i + 1] + p.v[i - w] + p.v[i + w]
            lap += abs(4 * p.v[i] - cross)
            let dx = Float(x) - cx, dy = Float(y) - cy, r2 = dx * dx + dy * dy
            guard r2 > clear * clear else { continue }
            let along = gx * dx + gy * dy, across = gy * dx - gx * dy
            out += along * along / r2; round += across * across / r2; level += dx * dx / r2; ring += 1
        } }
        let tr = xx + yy
        guard tr > 1e-6 else { return }
        let d = ((xx - yy) * (xx - yy) + 4 * xy * xy).squareRoot()
        m.anisotropy = Double(d / tr)
        if out + round > 1e-6 {
            // A plain sideways blur also has more gradient on one side of this balance; take away what it explains.
            let plain = (2 * level / max(ring, 1) - 1) * (yy - xx) / tr
            m.radial = Double((round - out) / (round + out) - plain)
        }
        // Dominant gradient direction is across the blur; the blur axis is normal to it.
        var deg = Double(0.5 * atan2(2 * xy, xx - yy)) * 180 / .pi + 90
        if deg > 90 { deg -= 180 }
        m.blurAngle = deg
        m.sharpness = Double(lap / tr.squareRoot()) / Double((w - 2 * mx) * (h - 2 * my)).squareRoot()
    }

    /// Least-squares shift that best maps blue-channel structure onto red.
    private func rgbShift(_ r: [Float], _ b: [Float], _ w: Int, _ h: Int, _ m: inout FrameMetrics) {
        let R = Plane(w: w, h: h, v: r).normalised().v, B = Plane(w: w, h: h, v: b).normalised().v
        var dx = 0.0, dy = 0.0, before = 0.0, after = 0.0
        for pass in 0..<6 {
            var xx = 0.0, yy = 0.0, xy = 0.0, gx = 0.0, gy = 0.0, err = 0.0
            for y in stride(from: 8, to: h - 9, by: 2) { for x in stride(from: 8, to: w - 9, by: 2) {
                let px = Double(x) + dx, py = Double(y) + dy
                let ix = Int(px), iy = Int(py), fx = Float(px - Double(ix)), fy = Float(py - Double(iy)), i = iy * w + ix
                func bil(_ j: Int) -> Float {
                    let t: Float = R[j] * (1 - fx) + R[j + 1] * fx
                    let u: Float = R[j + w] * (1 - fx) + R[j + w + 1] * fx
                    return t * (1 - fy) + u * fy
                }
                let e = Double(bil(i) - B[y * w + x])
                let ax = Double(bil(i + 1) - bil(i - 1)) / 2, ay = Double(bil(i + w) - bil(i - w)) / 2
                xx += ax * ax; yy += ay * ay; xy += ax * ay; gx += ax * e; gy += ay * e; err += e * e
            } }
            if pass == 0 { before = err }
            after = err
            let det = (xx + 1e-3) * (yy + 1e-3) - xy * xy
            guard det > 1e-6, pass < 5 else { break }
            dx -= ((yy + 1e-3) * gx - xy * gy) / det
            dy -= ((xx + 1e-3) * gy - xy * gx) / det
            guard abs(dx) < 6, abs(dy) < 6 else { return }
        }
        m.rgbX = dx; m.rgbY = dy
        m.rgbFit = before > 1e-6 ? max(0, 1 - after / before) : 0
    }

    private func vignetteAndHalo(_ p: Plane, _ m: inout FrameMetrics) {
        var c: Float = 0, cn: Float = 0, e: Float = 0, en: Float = 0
        for y in stride(from: 0, to: p.h, by: 2) { for x in stride(from: 0, to: p.w, by: 2) {
            let u = (Float(x - m.leftBar) / Float(p.w - m.leftBar - m.rightBar) - 0.5) * 2, v = (Float(y - m.topBar) / Float(p.h - m.topBar - m.bottomBar) - 0.5) * 2, d = u * u + v * v
            // Bars are not a vignette.
            guard abs(u) <= 1, abs(v) <= 1 else { continue }
            if d < 0.25 { c += p.v[y * p.w + x]; cn += 1 } else if d > 1.4 { e += p.v[y * p.w + x]; en += 1 }
        } }
        if cn > 0, en > 0, c > 0 { m.cornerRatio = Double((e / en) / (c / cn)) }

        // Bright areas with a smooth falloff around them.
        let w = p.w, h = p.h
        var near: Float = 0, nn: Float = 0, far: Float = 0, fn: Float = 0
        for y in stride(from: 8, to: h - 8, by: 3) { for x in stride(from: 8, to: w - 8, by: 3) where p.v[y * w + x] > 0.88 {
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let a = p.v[(y + dy * 3) * w + x + dx * 3], b = p.v[(y + dy * 7) * w + x + dx * 7]
                if a < 0.85 { near += a; nn += 1; far += b; fn += 1 }
            }
        } }
        if nn > 12 { m.halo = Double(near / nn - far / fn) }
    }

    private func bars(_ p: Plane, _ m: inout FrameMetrics) {
        func black(_ y: Int) -> Bool { p.v[(y * p.w)..<((y + 1) * p.w)].allSatisfy { $0 < 0.035 } }
        while m.topBar < p.h / 3, black(m.topBar) { m.topBar += 1 }
        while m.bottomBar < p.h / 3, black(p.h - 1 - m.bottomBar) { m.bottomBar += 1 }
        // Specks of dust may lie on top of bars added in the edit.
        let rows = m.topBar..<(p.h - m.bottomBar), allowed = rows.count / 30
        func dark(_ x: Int) -> Bool { rows.reduce(0) { $0 + (p.v[$1 * p.w + x] < 0.035 ? 0 : 1) } <= allowed }
        while m.leftBar < p.w / 3, dark(m.leftBar) { m.leftBar += 1 }
        while m.rightBar < p.w / 3, dark(p.w - 1 - m.rightBar) { m.rightBar += 1 }
    }
}

extension AnalysisFrame {
    /// Box-averages a larger BGRA image down to analysis size.
    public init?(bgra: UnsafeRawBufferPointer, bytesPerRow: Int, width: Int, height: Int, long: Int = 160) {
        let f = max(1, max(width, height) / long), w = width / f, h = height / f
        guard w >= 16, h >= 16, bgra.count >= bytesPerRow * (height - 1) + width * 4 else { return nil }
        var out = [UInt8](repeating: 255, count: w * h * 4)
        let n = f * f
        for y in 0..<h { for x in 0..<w {
            var r = 0, g = 0, b = 0
            for j in 0..<f {
                var p = (y * f + j) * bytesPerRow + x * f * 4
                for _ in 0..<f { b += Int(bgra[p]); g += Int(bgra[p + 1]); r += Int(bgra[p + 2]); p += 4 }
            }
            let i = (y * w + x) * 4
            out[i] = UInt8(r / n); out[i + 1] = UInt8(g / n); out[i + 2] = UInt8(b / n)
        } }
        self.init(width: w, height: h, rgba: out)
    }
}
