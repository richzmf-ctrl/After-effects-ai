import Foundation

/// A colour lookup table read from an Adobe/Resolve `.cube` file.
public struct CubeLUT: Equatable, Sendable {
    public var title = ""
    /// Entries per side of the cube.
    public var size: Int
    public var domainMin: [Double], domainMax: [Double]
    /// RGB triples, red changing fastest.
    public var values: [Float]

    public enum ParseError: Error, Equatable, LocalizedError {
        case notACube, badLine(Int), wrongCount(found: Int, expected: Int)
        public var errorDescription: String? {
            switch self {
            case .notACube: "This is not a .cube lookup table."
            case .badLine(let n): "Line \(n) of the lookup table can't be read."
            case .wrongCount(let f, let e): "The lookup table is incomplete: \(f) of \(e) colours."
            }
        }
    }

    /// 1D tables are expanded into a cube, so there is one way to apply either kind.
    public init(_ text: String) throws {
        var n1 = 0, n3 = 0, rows: [Float] = []
        var lo = [0.0, 0, 0], hi = [1.0, 1, 1], name = ""
        for (i, raw) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let w = line.split(whereSeparator: \.isWhitespace).map(String.init)
            func numbers(_ from: Int, _ count: Int) throws -> [Double] {
                let v = w.dropFirst(from).compactMap { Double($0) }
                guard v.count == count, v.allSatisfy(\.isFinite) else { throw ParseError.badLine(i + 1) }
                return v
            }
            switch w[0].uppercased() {
            case "TITLE": name = line.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
            case "LUT_1D_SIZE": n1 = Int(try numbers(1, 1)[0])
            case "LUT_3D_SIZE": n3 = Int(try numbers(1, 1)[0])
            case "DOMAIN_MIN": lo = try numbers(1, 3)
            case "DOMAIN_MAX": hi = try numbers(1, 3)
            case "LUT_1D_INPUT_RANGE", "LUT_3D_INPUT_RANGE": let r = try numbers(1, 2); lo = [r[0], r[0], r[0]]; hi = [r[1], r[1], r[1]]
            default:
                guard n1 > 0 || n3 > 0 else { throw ParseError.notACube }
                rows += try numbers(0, 3).map(Float.init)
            }
        }
        title = name; domainMin = lo; domainMax = hi
        guard zip(lo, hi).allSatisfy({ $0 < $1 }) else { throw ParseError.notACube }
        if n3 > 0 {
            guard (2...129).contains(n3) else { throw ParseError.notACube }
            guard rows.count == n3 * n3 * n3 * 3 else { throw ParseError.wrongCount(found: rows.count / 3, expected: n3 * n3 * n3) }
            size = n3; values = rows
        } else {
            guard (2...65536).contains(n1) else { throw ParseError.notACube }
            guard rows.count == n1 * 3 else { throw ParseError.wrongCount(found: rows.count / 3, expected: n1) }
            size = 33
            func curve(_ c: Int, _ i: Int) -> Float {
                let p = Double(i) / 32 * Double(n1 - 1), k = min(Int(p), n1 - 2), f = Float(p - Double(k))
                return rows[k * 3 + c] * (1 - f) + rows[(k + 1) * 3 + c] * f
            }
            values = []
            values.reserveCapacity(33 * 33 * 33 * 3)
            for b in 0..<33 { for g in 0..<33 { for r in 0..<33 { values += [curve(0, r), curve(1, g), curve(2, b)] } } }
        }
    }

    /// Trilinear lookup, as the GPU does it.
    public func color(_ r: Double, _ g: Double, _ b: Double) -> [Double] {
        let v = [r, g, b]
        let p: [Double] = (0..<3).map { c in
            let t = (v[c] - domainMin[c]) / (domainMax[c] - domainMin[c])
            return min(max(t, 0), 1) * Double(size - 1)
        }
        let i: [Int] = p.map { min(Int($0), size - 2) }
        let f: [Double] = (0..<3).map { p[$0] - Double(i[$0]) }
        var out = [0.0, 0, 0]
        for k in 0..<8 {
            let d = [k & 1, (k >> 1) & 1, k >> 2]
            var w = 1.0
            for a in 0..<3 { w *= d[a] == 1 ? f[a] : 1 - f[a] }
            let row = (i[2] + d[2]) * size + i[1] + d[1]
            let at = (row * size + i[0] + d[0]) * 3
            for c in 0..<3 { out[c] += w * Double(values[at + c]) }
        }
        return out
    }
}
