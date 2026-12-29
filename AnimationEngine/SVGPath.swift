import Foundation

/// Reads the outline from an SVG file or a bare path string (`M10 10 L…`).
public enum SVGPath {
    public typealias Point = (x: Double, y: Double)

    public enum ParseError: Error, Equatable, LocalizedError {
        case noPath, bad(String)
        public var errorDescription: String? {
            switch self {
            case .noPath: "No <path>, <polygon> or <polyline> was found in this SVG."
            case .bad(let c): "The SVG path contains something unreadable near “\(c)”."
            }
        }
    }

    /// The outline with the most points. Curves are flattened.
    public static func outline(_ text: String) throws -> [Point] {
        guard text.contains("<") else { return try parse(text).max { $0.count < $1.count } ?? [] }
        var all: [[Point]] = []
        for d in attribute("d", of: "path", in: text) { all += try parse(d) }
        for tag in ["polygon", "polyline"] {
            for p in attribute("points", of: tag, in: text) {
                let v = p.split { $0 == "," || $0.isWhitespace }.compactMap { Double($0) }
                all.append(stride(from: 0, to: v.count - 1, by: 2).map { (v[$0], v[$0 + 1]) })
            }
        }
        guard let best = all.max(by: { $0.count < $1.count }), best.count > 1 else { throw ParseError.noPath }
        return best
    }

    /// Outline scaled into 0…1, keeping its proportions within a frame of the given shape.
    public static func fitted(_ p: [Point], width: Double, height: Double) -> [Point] {
        guard let x0 = p.map(\.x).min(), let x1 = p.map(\.x).max(), let y0 = p.map(\.y).min(), let y1 = p.map(\.y).max(), x1 > x0 || y1 > y0 else { return p }
        let k = min(width / max(x1 - x0, 1e-9), height / max(y1 - y0, 1e-9)) * 0.8
        return p.map { (0.5 + ($0.x - (x0 + x1) / 2) * k / width, 0.5 + ($0.y - (y0 + y1) / 2) * k / height) }
    }

    private static func attribute(_ name: String, of tag: String, in s: String) -> [String] {
        var out: [String] = [], rest = s[...]
        while let r = rest.range(of: "<\(tag)") {
            rest = rest[r.upperBound...]
            guard let end = rest.firstIndex(of: ">") else { break }
            let body = " " + rest[..<end].replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
            if let a = body.range(of: " \(name)=") {
                let v = body[a.upperBound...]
                if let q = v.first, q == "\"" || q == "'", let close = v.dropFirst().firstIndex(of: q) { out.append(String(v[v.index(after: v.startIndex)..<close])) }
            }
            rest = rest[end...]
        }
        return out
    }

    static func parse(_ d: String) throws -> [[Point]] {
        var paths: [[Point]] = [], cur: [Point] = []
        var p: Point = (0, 0), start: Point = (0, 0), control: Point?, last: Character = " "
        let c = Array(d.unicodeScalars)
        var i = 0
        func skip() { while i < c.count, c[i] == "," || c[i].properties.isWhitespace { i += 1 } }
        func number() throws -> Double {
            skip()
            let from = i
            if i < c.count, c[i] == "-" || c[i] == "+" { i += 1 }
            var dot = false
            while i < c.count {
                if ("0"..."9").contains(c[i]) { i += 1 } else if c[i] == ".", !dot { dot = true; i += 1 }
                else if c[i] == "e" || c[i] == "E", i > from { i += 1; if i < c.count, c[i] == "-" || c[i] == "+" { i += 1 } }
                else { break }
            }
            var s = ""; s.unicodeScalars.append(contentsOf: c[from..<i])
            guard let v = Double(s), v.isFinite else { throw ParseError.bad(String(String.UnicodeScalarView(c[from..<min(c.count, from + 12)]))) }
            return v
        }
        func flag() throws -> Bool { skip(); guard i < c.count, c[i] == "0" || c[i] == "1" else { throw ParseError.bad("arc") }; i += 1; return c[i - 1] == "1" }
        func more() -> Bool { skip(); return i < c.count && (("0"..."9").contains(c[i]) || c[i] == "-" || c[i] == "+" || c[i] == ".") }
        func cubic(_ a: Point, _ b: Point, _ e: Point) {
            let s = p
            for k in 1...12 {
                let t = Double(k) / 12, u = 1 - t
                cur.append((u * u * u * s.x + 3 * u * u * t * a.x + 3 * u * t * t * b.x + t * t * t * e.x, u * u * u * s.y + 3 * u * u * t * a.y + 3 * u * t * t * b.y + t * t * t * e.y))
            }
            p = e
        }
        while true {
            skip()
            guard i < c.count else { break }
            let ch = Character(c[i])
            guard "MmLlHhVvCcSsQqTtAaZz".contains(ch) else { throw ParseError.bad(String(ch)) }
            i += 1
            if ch == "Z" || ch == "z" { p = start; control = nil; last = ch; continue }
            let rel = ch.isLowercase, op = Character(ch.uppercased())
            var first = true
            repeat {
                func point() throws -> Point { let x = try number(), y = try number(); return rel ? (p.x + x, p.y + y) : (x, y) }
                switch op {
                case "M":
                    p = try point()
                    if first { if cur.count > 1 { paths.append(cur) }; cur = []; start = p }
                    cur.append(p)
                case "L": p = try point(); cur.append(p)
                case "H": let x = try number(); p.x = rel ? p.x + x : x; cur.append(p)
                case "V": let y = try number(); p.y = rel ? p.y + y : y; cur.append(p)
                case "C": let a = try point(), b = try point(), e = try point(); cubic(a, b, e); control = b
                case "S":
                    let a = "CS".contains(last) && control != nil ? (2 * p.x - control!.x, 2 * p.y - control!.y) : p
                    let b = try point(), e = try point(); cubic(a, b, e); control = b
                case "Q", "T":
                    let q: Point = op == "Q" ? try point() : ("QT".contains(last) && control != nil ? (2 * p.x - control!.x, 2 * p.y - control!.y) : p)
                    let e = try point(), s = p
                    cubic((s.x + 2 / 3 * (q.x - s.x), s.y + 2 / 3 * (q.y - s.y)), (e.x + 2 / 3 * (q.x - e.x), e.y + 2 / 3 * (q.y - e.y)), e); control = q
                default:
                    let rx = try number(), ry = try number(), turn = try number() * .pi / 180, large = try flag(), sweep = try flag(), e = try point()
                    arc(rx, ry, turn, large, sweep, from: p, to: e, &cur); p = e
                }
                last = op; first = false
            } while more()
        }
        if cur.count > 1 { paths.append(cur) }
        return paths
    }

    /// Endpoint to centre conversion from the SVG specification, appendix B.2.4.
    private static func arc(_ rx: Double, _ ry: Double, _ phi: Double, _ large: Bool, _ sweep: Bool, from a: Point, to b: Point, _ out: inout [Point]) {
        var rx = abs(rx), ry = abs(ry)
        guard rx > 0, ry > 0, a.x != b.x || a.y != b.y else { out.append(b); return }
        let cp = cos(phi), sp = sin(phi), dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let x = cp * dx + sp * dy, y = -sp * dx + cp * dy
        let grow = x * x / (rx * rx) + y * y / (ry * ry)
        if grow > 1 { rx *= grow.squareRoot(); ry *= grow.squareRoot() }
        let top = max(0, rx * rx * ry * ry - rx * rx * y * y - ry * ry * x * x), k = (top / (rx * rx * y * y + ry * ry * x * x)).squareRoot() * (large == sweep ? -1 : 1)
        let cx = k * rx * y / ry, cy = -k * ry * x / rx
        let mx = cp * cx - sp * cy + (a.x + b.x) / 2, my = sp * cx + cp * cy + (a.y + b.y) / 2
        let t0 = atan2((y - cy) / ry, (x - cx) / rx)
        var sweepAngle = atan2((-y - cy) / ry, (-x - cx) / rx) - t0
        if sweep, sweepAngle < 0 { sweepAngle += 2 * .pi } else if !sweep, sweepAngle > 0 { sweepAngle -= 2 * .pi }
        for i in 1...16 {
            let t = t0 + sweepAngle * Double(i) / 16
            out.append((mx + rx * cos(t) * cp - ry * sin(t) * sp, my + rx * cos(t) * sp + ry * sin(t) * cp))
        }
    }
}

extension Layer {
    /// Moves the layer along an outline over its whole length, at constant speed.
    public mutating func followPath(_ p: [SVGPath.Point], compWidth w: Double, compHeight h: Double, curve: SegmentCurve = .easyEase) {
        guard p.count > 1, durationFrames > 1 else { return }
        var along = [0.0]
        for i in 1..<p.count { along.append(along[i - 1] + (((p[i].x - p[i - 1].x) * w).magnitudeSquared + ((p[i].y - p[i - 1].y) * h).magnitudeSquared).squareRoot()) }
        let total = max(along.last!, 1e-9)
        var xs: [Double] = [], ys: [Double] = [], k = 0
        for f in 0..<durationFrames {
            let d = curve.progress(Double(f) / Double(durationFrames - 1)) * total
            while k < p.count - 2, along[k + 1] < d { k += 1 }
            while k > 0, along[k] > d { k -= 1 }
            let t = min(max((d - along[k]) / max(along[k + 1] - along[k], 1e-9), 0), 1)
            xs.append((p[k].x + (p[k + 1].x - p[k].x) * t - 0.5) * w); ys.append((p[k].y + (p[k + 1].y - p[k].y) * t - 0.5) * h)
        }
        transform.positionX = CurveFitting.fit(xs, tolerance: 1, maxKeys: 40)
        transform.positionY = CurveFitting.fit(ys, tolerance: 1, maxKeys: 40)
    }
}
private extension Double { var magnitudeSquared: Double { self * self } }
