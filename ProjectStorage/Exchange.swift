import Foundation

/// Open interchange formats. The layouts are specified in `Documentation/EXCHANGE.md`.
public enum Exchange {
    public enum ExchangeError: Error, Equatable, LocalizedError {
        case wrongFormat(expected: String), newer(Int), badRow(Int, String), empty
        public var errorDescription: String? {
            switch self {
            case .wrongFormat(let e): "This file is not a \(e) file."
            case .newer(let v): "This file uses format version \(v), which is newer than this app."
            case .badRow(let n, let why): "Row \(n) can't be read: \(why)"
            case .empty: "This file contains no keyframes."
            }
        }
    }

    // MARK: Small packages (.zmfpreset, .zmfdna)

    private struct Envelope<T: Codable>: Codable { var format: String; var version: Int; var content: T }
    private struct Head: Decodable { var format: String?; var version: Int? }

    private static func pack<T: Codable>(_ v: T, _ format: String, version: Int = 1) throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try e.encode(Envelope(format: format, version: version, content: v))
    }
    private static func unpack<T: Codable>(_ d: Data, _ format: String, max: Int = 1) throws -> T {
        guard let h = try? JSONDecoder().decode(Head.self, from: d), h.format == format else { throw ExchangeError.wrongFormat(expected: format) }
        guard h.version ?? 1 <= max else { throw ExchangeError.newer(h.version ?? 0) }
        return try JSONDecoder().decode(Envelope<T>.self, from: d).content
    }

    public static func encode(preset: EffectPreset) throws -> Data { try pack(preset, "zmfpreset") }
    /// Effects from newer versions are kept in the preset; `unsupportedEffects` lists them.
    public static func decodePreset(_ d: Data) throws -> EffectPreset {
        var p: EffectPreset = try unpack(d, "zmfpreset")
        p.id = UUID(); p.effects = p.effects.map { var e = $0; e.id = UUID(); return e }
        return p
    }
    public static func encode(dna: ReferenceBlueprint) throws -> Data { try pack(dna, "zmfdna") }
    public static func decodeDNA(_ d: Data) throws -> ReferenceBlueprint {
        let b: ReferenceBlueprint = try unpack(d, "zmfdna")
        guard b.version <= ReferenceBlueprint.currentVersion else { throw ExchangeError.newer(b.version) }
        guard b.frameRate > 0, b.frameRate <= 240, b.width > 0, b.height > 0, b.shots.allSatisfy({ $0.endFrame > $0.startFrame && $0.startFrame >= 0 }) else { throw ExchangeError.badRow(0, "impossible shot timing") }
        return b
    }

    // MARK: Keyframe CSV

    /// Names that survive a trip to another project: effects by type and order, not by id.
    static func label(_ p: PropertyPath, _ l: Layer) -> String {
        switch p {
        case .effect(let id, let key):
            guard let i = l.effects.firstIndex(where: { $0.id == id }) else { return p.key }
            let type = l.effects[i].type, n = l.effects[..<i].filter { $0.type == type }.count
            return "effect.\(type)\(n == 0 ? "" : "#\(n + 1)").\(key)"
        case .mask(let id, let q): return "mask.\((l.masks.firstIndex { $0.id == id } ?? 0) + 1).\(q.rawValue)"
        default: return p.key
        }
    }
    /// Finds the property, adding a missing effect when `adding` is set.
    static func path(_ label: String, _ l: inout Layer, adding: Bool) -> PropertyPath? {
        let s = label.split(separator: ".").map(String.init)
        switch s.first {
        case "timeRemap": return .timeRemap
        case "volume": return .volume
        case "transform" where s.count == 2: return TransformProperty(rawValue: s[1]).map { .transform($0) }
        case "mask" where s.count == 3:
            guard let n = Int(s[1]), l.masks.indices.contains(n - 1), let q = Mask.Property(rawValue: s[2]) else { return nil }
            return .mask(l.masks[n - 1].id, q)
        case "effect" where s.count == 3:
            let t = s[1].split(separator: "#").map(String.init), n = t.count > 1 ? Int(t[1]) ?? 1 : 1
            guard let d = EffectCatalog[t[0]], d.spec(s[2]) != nil, n >= 1, n <= 16 else { return nil }
            while l.effects.filter({ $0.type == t[0] }).count < n { guard adding else { return nil }; l.effects.append(d.make()) }
            return .effect(l.effects.filter { $0.type == t[0] }[n - 1].id, s[2])
        default: return nil
        }
    }

    public static let csvHeader = "property,seconds,value,curve,x1,y1,x2,y2"

    static func curveFields(_ c: SegmentCurve) -> [String] {
        switch c {
        case .linear: ["linear"]
        case .hold: ["hold"]
        case .bezier(let a, let b, let c, let d): ["bezier"] + [a, b, c, d].map(text)
        case .exponentialIn: ["exponentialIn"]
        case .exponentialOut: ["exponentialOut"]
        case .elasticOut: ["elasticOut"]
        case .bounceOut: ["bounceOut"]
        }
    }
    static func curve(_ f: [String]) -> SegmentCurve? {
        switch f.first ?? "" {
        case "", "linear": return .linear
        case "hold": return .hold
        case "bezier":
            let v = f.dropFirst().prefix(4).compactMap { Double($0) }
            guard v.count == 4, v.allSatisfy(\.isFinite) else { return nil }
            return .bezier(x1: min(max(v[0], 0), 1), y1: v[1], x2: min(max(v[2], 0), 1), y2: v[3])
        case "exponentialIn": return .exponentialIn
        case "exponentialOut": return .exponentialOut
        case "elasticOut": return .elasticOut
        case "bounceOut": return .bounceOut
        default: return nil
        }
    }
    private static func text(_ v: Double) -> String {
        let r = (v * 1e9).rounded() / 1e9
        return r == r.rounded() && abs(r) < 1e15 ? String(Int(r)) : String(r)
    }

    /// Times are seconds from the start of the layer.
    public static func csv(_ l: Layer, frameRate: Double) -> String {
        var rows = [csvHeader]
        for p in l.animatedPaths {
            for k in l[p]!.keyframes { rows.append(([label(p, l), text(k.frame / frameRate), text(k.value)] + curveFields(k.curve)).joined(separator: ",")) }
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// Replaces the listed properties. Returns names that don't exist here.
    public static func importCSV(_ s: String, into l: inout Layer, frameRate: Double) throws -> (properties: Int, skipped: [String]) {
        var copy = l, found: [(String, [Keyframe])] = [], skipped: [String] = []
        for (n, line) in s.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let f = line.split(separator: line.contains(";") && !line.contains(",") ? ";" : ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"\u{FEFF}")) }
            if f.allSatisfy(\.isEmpty) || f[0].hasPrefix("#") || f[0].lowercased() == "property" { continue }
            guard f.count >= 3 else { throw ExchangeError.badRow(n + 1, "expected at least property, seconds and value") }
            guard let t = Double(f[1]), let v = Double(f[2]), t.isFinite, v.isFinite, abs(t) < 86400 else { throw ExchangeError.badRow(n + 1, "“\(f[1])”, “\(f[2])” are not numbers") }
            guard let c = curve(Array(f.dropFirst(3))) else { throw ExchangeError.badRow(n + 1, "unknown curve “\(f[3])”") }
            let k = Keyframe(t * frameRate, v, c)
            if let i = found.firstIndex(where: { $0.0 == f[0] }) { found[i].1.append(k) } else { found.append((f[0], [k])) }
        }
        guard !found.isEmpty else { throw ExchangeError.empty }
        var count = 0
        for (name, keys) in found {
            guard let p = path(name, &copy, adding: true) else { skipped.append(name); continue }
            copy[p] = AnimatedValue(keyframes: keys.sorted { $0.frame < $1.frame }); count += 1
        }
        l = copy
        return (count, skipped)
    }

    // MARK: JSON animation

    struct Animation: Codable {
        struct Key: Codable { var t: Double; var v: Double; var curve: String?; var bezier: [Double]? }
        struct Track: Codable { var property: String; var keys: [Key] }
        struct Item: Codable { var name: String; var start: Double; var duration: Double; var tracks: [Track] }
        var width: Int, height: Int, frameRate: Double, layers: [Item]
    }

    /// All keyframes of a composition in seconds and pixels, without media.
    public static func animationJSON(_ c: Composition) throws -> Data {
        try pack(Animation(width: c.width, height: c.height, frameRate: c.frameRate, layers: c.layers.map { l in
            .init(name: l.name, start: Double(l.startFrame) / c.frameRate, duration: Double(l.durationFrames) / c.frameRate, tracks: l.animatedPaths.map { p in
                .init(property: label(p, l), keys: l[p]!.keyframes.map { k in
                    let f = curveFields(k.curve)
                    return .init(t: k.frame / c.frameRate, v: k.value, curve: f[0], bezier: f.count == 5 ? f.dropFirst().compactMap { Double($0) } : nil)
                })
            })
        }), "zmf-animation")
    }

    /// Applies tracks to layers with the same name; the rest arrive as null objects.
    /// Returns a line for everything that could not be used.
    public static func importAnimation(_ d: Data, into c: inout Composition) throws -> [String] {
        let a: Animation = try unpack(d, "zmf-animation")
        guard a.width > 0, a.height > 0 else { throw ExchangeError.wrongFormat(expected: "zmf-animation") }
        var problems: [String] = [], next = c
        let sx = Double(c.width) / Double(a.width), sy = Double(c.height) / Double(a.height)
        for item in a.layers where !item.tracks.isEmpty {
            guard item.start.isFinite, item.duration.isFinite, item.duration > 0, abs(item.start) < 86400, item.duration < 86400 else { problems.append("“\(item.name)” has impossible timing."); continue }
            let i: Int
            if let k = next.layers.firstIndex(where: { $0.name == item.name && !$0.isLocked }) { i = k } else {
                next.layers.append(Layer(name: item.name, content: .null, startFrame: next.frame(item.start), durationFrames: max(1, next.frame(item.duration)))); i = next.layers.count - 1
                problems.append("“\(item.name)” isn't in this composition, so its movement was added as a null object.")
            }
            for t in item.tracks {
                guard let p = path(t.property, &next.layers[i], adding: true) else { problems.append("“\(t.property)” on “\(item.name)” is not supported."); continue }
                let k = t.property.hasSuffix("positionX") || t.property.hasSuffix("anchorX") ? sx : t.property.hasSuffix("positionY") || t.property.hasSuffix("anchorY") ? sy : 1
                var keys: [Keyframe] = []
                for key in t.keys where key.t.isFinite && key.v.isFinite {
                    guard let cv = curve([key.curve ?? "linear"] + (key.bezier ?? []).map { String($0) }) else { problems.append("Curve “\(key.curve ?? "")” is not supported."); continue }
                    keys.append(Keyframe(key.t * next.frameRate, key.v * k, cv))
                }
                if !keys.isEmpty { next.layers[i][p] = AnimatedValue(keyframes: keys.sorted { $0.frame < $1.frame }) }
            }
        }
        c = next
        return problems
    }
}
