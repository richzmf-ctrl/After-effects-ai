import Foundation

/// Ready-made camera moves, written as ordinary keyframes or expressions.
public enum CameraMove: String, CaseIterable, Sendable {
    case pushIn, pullOut, orbit, dolly, crane, handheld, reset
    public var title: String {
        switch self { case .pushIn: "Push in"; case .pullOut: "Pull out"; case .orbit: "Orbit"; case .dolly: "Dolly"; case .crane: "Crane"; case .handheld: "Handheld"; case .reset: "Reset" }
    }

    /// Runs over the camera's whole length. `compHeight` sets how far away the camera stands.
    public func apply(to l: inout Layer, compHeight: Double) {
        guard case .camera(let spec) = l.content else { return }
        let end = Double(max(1, l.durationFrames - 1)), d = compHeight / 2 / tan(min(max(spec.fieldOfView, 1), 170) * .pi / 360)
        func ramp(_ a: Double, _ b: Double) -> AnimatedValue { AnimatedValue(keyframes: [Keyframe(0, a), Keyframe(end, b)]) }
        /// Circles around the origin while looking at it. Several keys, because position and angle aren't proportional.
        func circle(_ degrees: ClosedRange<Double>) -> [(frame: Double, angle: Double, side: Double, forward: Double)] {
            (0...8).map { i in
                let t = Double(i) / 8, e = t * t * (3 - 2 * t), a = degrees.lowerBound + (degrees.upperBound - degrees.lowerBound) * e
                return (t * end, a, d * sin(a * .pi / 180), d * (1 - cos(a * .pi / 180)))
            }
        }
        func keys(_ v: [(Double, Double)]) -> AnimatedValue { AnimatedValue(keyframes: v.map { Keyframe($0.0, $0.1, .linear) }) }
        switch self {
        case .pushIn: l.transform.positionZ = ramp(0, d * 0.25)
        case .pullOut: l.transform.positionZ = ramp(d * 0.2, -d * 0.12)
        case .orbit:
            let c = circle(-18...18)
            l.transform.rotationY = keys(c.map { ($0.frame, -$0.angle) }); l.transform.positionX = keys(c.map { ($0.frame, $0.side) }); l.transform.positionZ = keys(c.map { ($0.frame, $0.forward) })
        case .dolly: l.transform.positionX = ramp(-d * 0.1, d * 0.1)
        case .crane:
            let c = circle(-8...8)
            l.transform.rotationX = keys(c.map { ($0.frame, $0.angle) }); l.transform.positionY = keys(c.map { ($0.frame, $0.side) }); l.transform.positionZ = keys(c.map { ($0.frame, $0.forward) })
        case .handheld:
            l.expressions[PropertyPath.transform(.positionX).key] = "wiggle(1.2, 14, 2)"
            l.expressions[PropertyPath.transform(.positionY).key] = "wiggle(1.1, 14, 2)"
            l.expressions[PropertyPath.transform(.rotation).key] = "wiggle(0.8, 0.8)"
        case .reset: l.transform = Transform(); l.expressions = [:]
        }
    }
}
