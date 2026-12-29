import Foundation

/// 2D affine transform: x' = a·x + c·y + tx, y' = b·x + d·y + ty.
public struct Affine: Equatable, Sendable {
    public var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0
    public init() {}
    public init(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ tx: Double, _ ty: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }
    public static func translate(_ x: Double, _ y: Double) -> Affine { Affine(1, 0, 0, 1, x, y) }
    public static func scale(_ x: Double, _ y: Double) -> Affine { Affine(x, 0, 0, y, 0, 0) }
    public static func rotate(degrees: Double) -> Affine {
        let r = degrees * .pi / 180
        return Affine(cos(r), sin(r), -sin(r), cos(r), 0, 0)
    }
    /// `self` applied first, then `o`.
    public func then(_ o: Affine) -> Affine {
        Affine(o.a * a + o.c * b, o.b * a + o.d * b, o.a * c + o.c * d, o.b * c + o.d * d,
               o.a * tx + o.c * ty + o.tx, o.b * tx + o.d * ty + o.ty)
    }
    public var determinant: Double { a * d - b * c }
    public func inverted() -> Affine? {
        let det = determinant
        guard abs(det) > 1e-12 else { return nil }
        return Affine(d / det, -b / det, -c / det, a / det, (c * ty - d * tx) / det, (b * tx - a * ty) / det)
    }
    public func apply(_ x: Double, _ y: Double) -> (x: Double, y: Double) { (a * x + c * y + tx, b * x + d * y + ty) }
}
