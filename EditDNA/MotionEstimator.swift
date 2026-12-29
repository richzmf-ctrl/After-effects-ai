import Foundation

struct Plane: Sendable {
    let w: Int, h: Int
    var v: [Float]
    init(w: Int, h: Int, v: [Float]) { self.w = w; self.h = h; self.v = v }

    func half() -> Plane {
        let nw = max(1, w / 2), nh = max(1, h / 2)
        var o = [Float](repeating: 0, count: nw * nh)
        for y in 0..<nh { for x in 0..<nw {
            let i = 2 * y * w + 2 * x
            o[y * nw + x] = (v[i] + v[i + 1] + v[i + w] + v[i + w + 1]) * 0.25
        } }
        return Plane(w: nw, h: nh, v: o)
    }

    /// 3×3 binomial blur; borders are copied.
    func smoothed() -> Plane {
        var t = v, o = v
        for y in 0..<h { for x in 1..<(w - 1) { let i = y * w + x; t[i] = 0.25 * v[i - 1] + 0.5 * v[i] + 0.25 * v[i + 1] } }
        o = t
        for y in 1..<(h - 1) { for x in 0..<w { let i = y * w + x; o[i] = 0.25 * t[i - w] + 0.5 * t[i] + 0.25 * t[i + w] } }
        return Plane(w: w, h: h, v: o)
    }

    /// Zero mean, unit variance: makes matching immune to exposure changes.
    func normalised() -> Plane {
        let n = Float(v.count), m = v.reduce(0, +) / n
        let sd = (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / n).squareRoot()
        let k = 1 / max(sd, 0.02)
        return Plane(w: w, h: h, v: v.map { ($0 - m) * k })
    }
}

/// Similarity transform taking previous-frame coordinates to current ones,
/// about the frame centre. Translation in analysis pixels.
struct GlobalMotion: Sendable, Equatable {
    var tx = 0.0, ty = 0.0
    var logScale = 0.0
    /// Radians.
    var rotation = 0.0
    /// Correlation of the two frames once aligned, −1…1.
    var ncc = 0.0
}

/// Coarse exhaustive search followed by robust Gauss–Newton refinement.
struct MotionEstimator {
    static func pyramid(_ luma: Plane) -> [Plane] {
        // Slight smoothing keeps interpolation from locking onto whole pixels.
        var p = [luma.smoothed()]
        while min(p.last!.w, p.last!.h) >= 40 { p.append(p.last!.half()) }
        return p.map { $0.normalised() }
    }

    static func estimate(from prev: [Plane], to cur: [Plane]) -> GlobalMotion {
        let top = prev.count - 1
        let direct = refine(GlobalMotion(), prev, cur, from: top)
        if direct.ncc > 0.93 { return direct }
        // Large or ambiguous motion: search translation and zoom first.
        var best = direct
        for s in [0.0, 0.16, -0.16] {
            let c = search(prev[top], cur[top], logScale: s)
            let scale = Double(prev[0].w) / Double(prev[top].w)
            let m = refine(GlobalMotion(tx: c.0 * scale, ty: c.1 * scale, logScale: s), prev, cur, from: top)
            if m.ncc > best.ncc + 0.02 { best = m }
        }
        return best
    }

    private static func search(_ a: Plane, _ b: Plane, logScale: Double) -> (Double, Double) {
        let rx = a.w / 3, ry = a.h / 3
        var best = -Float.infinity, at = (0.0, 0.0)
        for dy in -ry...ry { for dx in -rx...rx {
            let s = correlation(a, b, GlobalMotion(tx: Double(dx), ty: Double(dy), logScale: logScale), step: 2)
            // Prefer the smaller of two equally good displacements.
            let v = s - 0.0008 * Float(abs(dx) + abs(dy))
            if v > best { best = v; at = (Double(dx), Double(dy)) }
        } }
        return at
    }

    /// NCC over the overlap of `a` warped onto `b`.
    static func correlation(_ a: Plane, _ b: Plane, _ m: GlobalMotion, step: Int = 1) -> Float {
        let c = Float(exp(m.logScale) * cos(m.rotation)), s = Float(exp(m.logScale) * sin(m.rotation))
        let cx = Float(a.w - 1) / 2, cy = Float(a.h - 1) / 2, tx = Float(m.tx) + cx, ty = Float(m.ty) + cy
        var n: Float = 0, sa: Float = 0, sb: Float = 0, saa: Float = 0, sbb: Float = 0, sab: Float = 0
        let w = a.w, bw = b.w, bh = b.h
        a.v.withUnsafeBufferPointer { av in b.v.withUnsafeBufferPointer { bv in
            for y in stride(from: 0, to: a.h, by: step) {
                let v = Float(y) - cy
                for x in stride(from: 0, to: w, by: step) {
                    let u = Float(x) - cx
                    let px = c * u - s * v + tx, py = s * u + c * v + ty
                    guard px >= 0, py >= 0, px < Float(bw - 1), py < Float(bh - 1) else { continue }
                    let ix = Int(px), iy = Int(py), fx = px - Float(ix), fy = py - Float(iy), i = iy * bw + ix
                    let q = (bv[i] * (1 - fx) + bv[i + 1] * fx) * (1 - fy) + (bv[i + bw] * (1 - fx) + bv[i + bw + 1] * fx) * fy
                    let p = av[y * w + x]
                    n += 1; sa += p; sb += q; saa += p * p; sbb += q * q; sab += p * q
                }
            }
        } }
        guard n > Float(a.w * a.h) / Float(step * step) * 0.45 else { return -1 }
        let va = saa / n - (sa / n) * (sa / n), vb = sbb / n - (sb / n) * (sb / n)
        // Two featureless frames are identical for our purposes.
        if va < 1e-3 && vb < 1e-3 { return 1 }
        guard va > 1e-6, vb > 1e-6 else { return 0 }
        return (sab / n - sa / n * sb / n) / (va * vb).squareRoot()
    }

    private static func refine(_ start: GlobalMotion, _ prev: [Plane], _ cur: [Plane], from top: Int) -> GlobalMotion {
        var m = start
        for level in stride(from: top, through: 0, by: -1) {
            let a = prev[level], b = cur[level]
            let k = Double(prev[0].w) / Double(a.w)
            var l = GlobalMotion(tx: m.tx / k, ty: m.ty / k, logScale: m.logScale, rotation: m.rotation)
            for _ in 0..<(level == 0 ? 4 : 8) { if !gaussNewton(&l, a, b, step: level == 0 ? 2 : 1) { break } }
            m = GlobalMotion(tx: l.tx * k, ty: l.ty * k, logScale: l.logScale, rotation: l.rotation)
        }
        // Reject divergence rather than report nonsense.
        let limit = Double(prev[0].w) * 0.7
        if !(abs(m.tx) < limit && abs(m.ty) < Double(prev[0].h) * 0.7 && abs(m.logScale) < 0.7 && abs(m.rotation) < 0.8) { m = GlobalMotion() }
        let still = correlation(prev[0], cur[0], GlobalMotion(), step: 2)
        m.ncc = Double(correlation(prev[0], cur[0], m, step: 2))
        // Resampling costs a little correlation, so only a clear win for “no motion” counts.
        if Double(still) > m.ncc + 0.003 { return GlobalMotion(ncc: Double(still)) }
        return m
    }

    /// One Huber-weighted step on (tx, ty, a, b), where a and b are the linear
    /// similarity terms. Returns false once converged or degenerate.
    private static func gaussNewton(_ m: inout GlobalMotion, _ a: Plane, _ b: Plane, step: Int) -> Bool {
        let c = Float(exp(m.logScale) * cos(m.rotation)), s = Float(exp(m.logScale) * sin(m.rotation))
        let cx = Float(a.w - 1) / 2, cy = Float(a.h - 1) / 2, tx = Float(m.tx) + cx, ty = Float(m.ty) + cy
        let norm = 2 / Float(a.w)
        var H = [Double](repeating: 0, count: 16), g = [Double](repeating: 0, count: 4), used = 0
        let w = b.w, h = b.h, huber: Float = 0.35
        a.v.withUnsafeBufferPointer { av in b.v.withUnsafeBufferPointer { bv in
            for y in stride(from: 1, to: a.h - 1, by: step) {
                let v = Float(y) - cy
                for x in stride(from: 1, to: a.w - 1, by: step) {
                    let u = Float(x) - cx
                    let px = c * u - s * v + tx, py = s * u + c * v + ty
                    guard px >= 1, py >= 1, px < Float(w - 2), py < Float(h - 2) else { continue }
                    let ix = Int(px), iy = Int(py), fx = px - Float(ix), fy = py - Float(iy), i = iy * w + ix
                    @inline(__always) func bil(_ j: Int) -> Float {
                        (bv[j] * (1 - fx) + bv[j + 1] * fx) * (1 - fy) + (bv[j + w] * (1 - fx) + bv[j + w + 1] * fx) * fy
                    }
                    let gx = (bil(i + 1) - bil(i - 1)) * 0.5, gy = (bil(i + w) - bil(i - w)) * 0.5
                    let r = bil(i) - av[y * a.w + x], ar = abs(r)
                    let wt = Double(ar < huber ? 1 : huber / ar)
                    let j0 = Double(gx), j1 = Double(gy)
                    let j2 = Double((gx * u + gy * v) * norm), j3 = Double((gy * u - gx * v) * norm)
                    let R = Double(r) * wt
                    g[0] += j0 * R; g[1] += j1 * R; g[2] += j2 * R; g[3] += j3 * R
                    H[0] += wt * j0 * j0; H[1] += wt * j0 * j1; H[2] += wt * j0 * j2; H[3] += wt * j0 * j3
                    H[5] += wt * j1 * j1; H[6] += wt * j1 * j2; H[7] += wt * j1 * j3
                    H[10] += wt * j2 * j2; H[11] += wt * j2 * j3; H[15] += wt * j3 * j3
                    used += 1
                }
            }
        } }
        guard used > 60 else { return false }
        for i in 0..<4 { H[i * 4 + i] += 1e-3 * Double(used) * 0.01 + 1e-6; for j in 0..<i { H[i * 4 + j] = H[j * 4 + i] } }
        guard let d = solve4(H, g) else { return false }
        m.tx -= d[0]; m.ty -= d[1]
        let na = Double(c) - d[2] * Double(norm), nb = Double(s) - d[3] * Double(norm)
        guard na > 0.2 else { return false }
        m.logScale = 0.5 * log(na * na + nb * nb)
        m.rotation = atan2(nb, na)
        return abs(d[0]) + abs(d[1]) + abs(d[2]) + abs(d[3]) > 0.004
    }

    private static func solve4(_ Hin: [Double], _ gin: [Double]) -> [Double]? {
        var A = Hin, b = gin
        for i in 0..<4 {
            var p = i
            for r in i..<4 where abs(A[r * 4 + i]) > abs(A[p * 4 + i]) { p = r }
            guard abs(A[p * 4 + i]) > 1e-12 else { return nil }
            if p != i { for c in 0..<4 { A.swapAt(i * 4 + c, p * 4 + c) }; b.swapAt(i, p) }
            for r in 0..<4 where r != i {
                let f = A[r * 4 + i] / A[i * 4 + i]
                for c in i..<4 { A[r * 4 + c] -= f * A[i * 4 + c] }
                b[r] -= f * b[i]
            }
        }
        return (0..<4).map { b[$0] / A[$0 * 4 + $0] }
    }
}
