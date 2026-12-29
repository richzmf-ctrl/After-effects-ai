import Foundation

/// 4×4 matrix acting on column vectors, stored by rows. x is right, y is down, z is away from the viewer.
public struct Matrix4: Equatable, Sendable {
    public var m: [Double]
    public init(_ m: [Double]) { self.m = m }
    public static let identity = Matrix4([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])
    public static func translate(_ x: Double, _ y: Double, _ z: Double) -> Matrix4 { Matrix4([1, 0, 0, x, 0, 1, 0, y, 0, 0, 1, z, 0, 0, 0, 1]) }
    public static func scale(_ x: Double, _ y: Double, _ z: Double) -> Matrix4 { Matrix4([x, 0, 0, 0, 0, y, 0, 0, 0, 0, z, 0, 0, 0, 0, 1]) }
    public static func rotateX(_ degrees: Double) -> Matrix4 {
        let r = degrees * .pi / 180
        return Matrix4([1, 0, 0, 0, 0, cos(r), -sin(r), 0, 0, sin(r), cos(r), 0, 0, 0, 0, 1])
    }
    public static func rotateY(_ degrees: Double) -> Matrix4 {
        let r = degrees * .pi / 180
        return Matrix4([cos(r), 0, sin(r), 0, 0, 1, 0, 0, -sin(r), 0, cos(r), 0, 0, 0, 0, 1])
    }
    public static func rotateZ(_ degrees: Double) -> Matrix4 {
        let r = degrees * .pi / 180
        return Matrix4([cos(r), -sin(r), 0, 0, sin(r), cos(r), 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])
    }
    public init(_ a: Affine) { m = [a.a, a.c, 0, a.tx, a.b, a.d, 0, a.ty, 0, 0, 1, 0, 0, 0, 0, 1] }

    /// `self` applied first, then `o`.
    public func then(_ o: Matrix4) -> Matrix4 {
        var r = [Double](repeating: 0, count: 16)
        for i in 0..<4 { for j in 0..<4 { for k in 0..<4 { r[i * 4 + j] += o.m[i * 4 + k] * m[k * 4 + j] } } }
        return Matrix4(r)
    }
    public func apply(_ x: Double, _ y: Double, _ z: Double) -> (x: Double, y: Double, z: Double) {
        (m[0] * x + m[1] * y + m[2] * z + m[3], m[4] * x + m[5] * y + m[6] * z + m[7], m[8] * x + m[9] * y + m[10] * z + m[11])
    }
    /// Inverse of a matrix whose last row is 0 0 0 1.
    public func inverted() -> Matrix4? {
        let a = m[0], b = m[1], c = m[2], d = m[4], e = m[5], f = m[6], g = m[8], h = m[9], i = m[10]
        let det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        guard abs(det) > 1e-12 else { return nil }
        let r = [(e * i - f * h) / det, (c * h - b * i) / det, (b * f - c * e) / det,
                 (f * g - d * i) / det, (a * i - c * g) / det, (c * d - a * f) / det,
                 (d * h - e * g) / det, (b * g - a * h) / det, (a * e - b * d) / det]
        func t(_ k: Int) -> Double { -(r[k] * m[3] + r[k + 1] * m[7] + r[k + 2] * m[11]) }
        return Matrix4([r[0], r[1], r[2], t(0), r[3], r[4], r[5], t(3), r[6], r[7], r[8], t(6), 0, 0, 0, 1])
    }
}

/// Plane-to-plane perspective mapping. With p = q = 0 and r = 1 it is an ordinary affine transform:
/// x' = (a·x + c·y + tx) / w, y' = (b·x + d·y + ty) / w, w = p·x + q·y + r.
public struct Homography: Equatable, Sendable {
    public var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0
    public var p = 0.0, q = 0.0, r = 1.0
    public init(_ m: Affine) { a = m.a; b = m.b; c = m.c; d = m.d; tx = m.tx; ty = m.ty }

    /// A layer plane (z = 0) placed by `m` in camera space, seen from the origin with
    /// `focal` pixels to the image plane and the image centred on (cx, cy).
    public init(plane m: Matrix4, focal: Double, cx: Double, cy: Double) {
        let v = m.m
        a = focal * v[0] + cx * v[8]; c = focal * v[1] + cx * v[9]; tx = focal * v[3] + cx * v[11]
        b = focal * v[4] + cy * v[8]; d = focal * v[5] + cy * v[9]; ty = focal * v[7] + cy * v[11]
        p = v[8]; q = v[9]; r = v[11]
        // Homographies are equal up to scale; fixing it keeps comparisons meaningful.
        // The sign is kept, because w > 0 means "in front of the camera".
        if abs(r) > 1e-9 { let k = 1 / abs(r); a *= k; b *= k; c *= k; d *= k; tx *= k; ty *= k; p *= k; q *= k; r = r > 0 ? 1 : -1 }
    }
    public var isAffine: Bool { p == 0 && q == 0 && r == 1 }

    public func w(_ x: Double, _ y: Double) -> Double { p * x + q * y + r }
    public func apply(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        let k = w(x, y)
        return ((a * x + c * y + tx) / k, (b * x + d * y + ty) / k)
    }
    /// The inverse, scaled so that `w` stays positive wherever the plane is in front of the camera.
    public func inverted() -> Homography? {
        let A = d * r - ty * q, B = tx * q - c * r, C = c * ty - tx * d
        let D = ty * p - b * r, E = a * r - tx * p, F = tx * b - a * ty
        let G = b * q - d * p, H = c * p - a * q, I = a * d - c * b
        let det = a * A + c * D + tx * G
        guard det.isFinite, abs(det) > 1e-12 else { return nil }
        var o = self
        o.a = A / det; o.c = B / det; o.tx = C / det; o.b = D / det; o.d = E / det; o.ty = F / det; o.p = G / det; o.q = H / det; o.r = I / det
        return o
    }
    /// Moves the layer-space origin: the point (x, y) of the new space is (x + dx, y + dy) of the old one.
    public func preTranslated(_ dx: Double, _ dy: Double) -> Homography {
        var o = self
        o.tx += a * dx + c * dy; o.ty += b * dx + d * dy; o.r += p * dx + q * dy
        return o
    }
}
