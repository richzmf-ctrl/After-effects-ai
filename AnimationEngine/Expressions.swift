import Foundation

public enum ExpressionError: Error, Equatable, LocalizedError {
    case syntax(String), unknown(String), badArguments(String), tooComplex, notANumber
    public var errorDescription: String? {
        switch self {
        case .syntax(let s): "Syntax error: \(s)."
        case .unknown(let s): "“\(s)” isn't supported here."
        case .badArguments(let s): "\(s) was given the wrong values."
        case .tooComplex: "This expression does too much work."
        case .notANumber: "The result isn't a number."
        }
    }
}

/// What an expression can see while it runs. It can only read the project.
struct ExpressionContext {
    let evaluator: FrameEvaluator
    let comp: Composition
    let layer: Layer
    let path: PropertyPath
    let value: AnimatedValue
    /// Layer-local.
    let frame: Double
    let depth: Int
    var compFrame: Double { frame + Double(layer.startFrame) }
    /// Different layers and properties wiggle independently.
    var seed: Double {
        var h = (comp.index(of: layer.id) ?? 0) * 131
        for u in path.key.unicodeScalars { h = (h &* 31 &+ Int(u.value)) % 9973 }
        return Double(h)
    }
}

/// A small, safe subset of the After Effects expression language: numbers, arithmetic, comparison,
/// `var` assignments, `? :`, `if / else`, and the functions in `Expression.functions`.
/// There are no loops, no objects and no way to write anything, so an expression always ends.
public struct Expression: Equatable, Sendable {
    indirect enum Node: Equatable, Sendable {
        case number(Double), text(String), variable(String)
        case unary(String, Node), binary(String, Node, Node), ternary(Node, Node, Node)
        case call(String, [Node])
        /// layer reference (nil = this layer), property key, time argument
        case property(Node?, PropertyRef, Node?)
        case assign(String, Node), block([Node])
    }
    struct PropertyRef: Equatable, Sendable { var transform: TransformProperty }

    let root: Node
    public let source: String

    public static let functions = ["wiggle(freq, amp, octaves, ampMult)", "loopOut(\"cycle\" | \"pingpong\" | \"offset\" | \"continue\")", "loopIn(…)", "valueAtTime(t)",
                                   "linear(t, tMin, tMax, a, b)", "ease(…)", "easeIn(…)", "easeOut(…)", "clamp(x, min, max)", "random(min, max)", "noise(x)", "posterizeTime(fps)",
                                   "degreesToRadians(x)", "radiansToDegrees(x)", "Math.sin cos tan asin acos atan atan2 abs min max pow sqrt floor ceil round exp log sign"]
    public static let variables = ["time", "value", "index", "inPoint", "outPoint", "audio", "bass", "thisComp.width", "thisComp.height", "thisComp.duration", "thisComp.frameDuration",
                                   "transform.rotation, .opacity, .scale[0], .position[0]", "thisComp.layer(\"Name\").transform.…"]

    public static let presets: [(name: String, source: String)] = [
        ("Wiggle", "wiggle(3, 30)"), ("Soft drift", "wiggle(0.6, 24, 2)"), ("Loop", "loopOut(\"cycle\")"), ("Ping-pong loop", "loopOut(\"pingpong\")"), ("Keep going", "loopOut(\"continue\")"),
        ("Pulse", "value + Math.sin(time * Math.PI * 2) * 10"), ("Spin", "value + time * 90"), ("Heartbeat", "value * (1 + 0.12 * Math.exp(-6 * (time % 0.8)))"),
        ("React to audio", "value + audio * 40"), ("React to bass", "value * (1 + bass * 0.3)"), ("Flicker", "value * random(0.7, 1)"), ("Stop motion", "posterizeTime(12); value"),
        ("Bounce in", "value * (1 - Math.exp(-6 * (time - inPoint)) * Math.cos((time - inPoint) * 16))"),
    ]

    // MARK: Compiling

    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var items: [String: Expression?] = [:]
    }
    private static let cache = Cache()

    /// nil when the text doesn't parse.
    static func compiled(_ s: String) -> Expression? {
        cache.lock.lock(); defer { cache.lock.unlock() }
        if let hit = cache.items[s] { return hit }
        if cache.items.count > 500 { cache.items.removeAll() }
        let e = try? Expression(s)
        cache.items[s] = .some(e)
        return e
    }

    public init(_ source: String) throws {
        guard source.count <= 4000 else { throw ExpressionError.tooComplex }
        self.source = source
        var p = Parser(tokens: try Self.tokenize(source))
        root = try p.program()
    }

    /// Runs the text once on a layer so that mistakes show up while typing.
    public static func check(_ source: String, on layer: Layer, path: PropertyPath, comp: Composition, project: Project, frame: Double) throws -> Double {
        try Expression(source).evaluate(ExpressionContext(evaluator: FrameEvaluator(project: project), comp: comp, layer: layer, path: path, value: layer[path] ?? AnimatedValue(0), frame: frame, depth: 0))
    }

    enum Token: Equatable { case number(Double), text(String), name(String), op(String) }

    static func tokenize(_ s: String) throws -> [Token] {
        var out: [Token] = []
        let c = Array(s)
        var i = 0
        while i < c.count {
            let ch = c[i]
            if ch.isWhitespace { i += 1; continue }
            if ch == "/", i + 1 < c.count, c[i + 1] == "/" { while i < c.count, c[i] != "\n" { i += 1 }; continue }
            if ch.isASCII, ch.isNumber || (ch == "." && i + 1 < c.count && c[i + 1].isNumber) {
                var j = i
                func exponent(_ k: Int) -> Bool { k < c.count && (c[k] == "e" || c[k] == "E") }
                while j < c.count, c[j].isASCII {
                    if c[j].isNumber || c[j] == "." { j += 1; continue }
                    if exponent(j), j + 1 < c.count, c[j + 1].isNumber || c[j + 1] == "-" { j += 2; continue }
                    break
                }
                guard let v = Double(String(c[i..<j])) else { throw ExpressionError.syntax("bad number “\(String(c[i..<j]))”") }
                out.append(.number(v)); i = j; continue
            }
            if ch.isLetter || ch == "_" || ch == "$" {
                var j = i
                while j < c.count, c[j].isLetter || c[j].isNumber || c[j] == "_" || c[j] == "$" { j += 1 }
                out.append(.name(String(c[i..<j]))); i = j; continue
            }
            if ch == "\"" || ch == "'" {
                guard let j = c[(i + 1)...].firstIndex(of: ch) else { throw ExpressionError.syntax("a quote is never closed") }
                out.append(.text(String(c[(i + 1)..<j]))); i = j + 1; continue
            }
            let two = i + 1 < c.count ? String(c[i...(i + 1)]) : ""
            if i + 2 < c.count, ["===", "!=="].contains(String(c[i...(i + 2)])) { out.append(.op(c[i] == "=" ? "==" : "!=")); i += 3; continue }
            if ["==", "!=", "<=", ">=", "&&", "||", "**"].contains(two) { out.append(.op(two)); i += 2; continue }
            guard "+-*/%()[]{},;.<>!?:=".contains(ch) else { throw ExpressionError.syntax("unexpected “\(ch)”") }
            out.append(.op(String(ch))); i += 1
        }
        return out
    }

    struct Parser {
        var tokens: [Token]
        var i = 0
        var nesting = 0
        init(tokens: [Token]) { self.tokens = tokens }

        var peek: Token? { i < tokens.count ? tokens[i] : nil }
        mutating func take(_ op: String) -> Bool { if peek == .op(op) { i += 1; return true }; return false }
        mutating func need(_ op: String) throws { if !take(op) { throw ExpressionError.syntax("expected “\(op)”") } }
        mutating func name(_ n: String) -> Bool { if peek == .name(n) { i += 1; return true }; return false }

        mutating func program() throws -> Node {
            let b = try statements(until: nil)
            guard case .block(let s) = b, !s.isEmpty else { throw ExpressionError.syntax("nothing to calculate") }
            return b
        }
        mutating func statements(until end: String?) throws -> Node {
            var out: [Node] = []
            while let t = peek {
                if let end, t == .op(end) { break }
                if take(";") { continue }
                out.append(try statement())
            }
            return .block(out)
        }
        mutating func statement() throws -> Node {
            nesting += 1; defer { nesting -= 1 }
            guard nesting < 60 else { throw ExpressionError.tooComplex }
            if name("if") {
                try need("("); let c = try expression(); try need(")")
                let a = try body()
                let b = name("else") ? try body() : Node.block([])
                return .ternary(c, a, b)
            }
            let declared = name("var") || name("let") || name("const")
            if case .name(let n)? = peek, i + 1 < tokens.count, tokens[i + 1] == .op("=") { i += 2; return .assign(n, try expression()) }
            if declared { throw ExpressionError.syntax("expected a name and “=”") }
            _ = name("return")
            return try expression()
        }
        mutating func body() throws -> Node {
            if take("{") { let b = try statements(until: "}"); try need("}"); return b }
            let s = try statement(); _ = take(";"); return s
        }

        static let levels: [[String]] = [["||"], ["&&"], ["==", "!="], ["<", ">", "<=", ">="], ["+", "-"], ["*", "/", "%"]]
        mutating func expression() throws -> Node {
            nesting += 1; defer { nesting -= 1 }
            guard nesting < 60 else { throw ExpressionError.tooComplex }
            let c = try level(0)
            guard take("?") else { return c }
            let a = try expression(); try need(":")
            return .ternary(c, a, try expression())
        }
        mutating func level(_ n: Int) throws -> Node {
            guard n < Self.levels.count else { return try unary() }
            var l = try level(n + 1)
            while case .op(let o)? = peek, Self.levels[n].contains(o) { i += 1; l = .binary(o, l, try level(n + 1)) }
            return l
        }
        mutating func unary() throws -> Node {
            nesting += 1; defer { nesting -= 1 }
            guard nesting < 60 else { throw ExpressionError.tooComplex }
            if take("-") { return .unary("-", try unary()) }
            if take("+") { return try unary() }
            if take("!") { return .unary("!", try unary()) }
            let b = try primary()
            return take("**") ? .binary("**", b, try unary()) : b
        }
        mutating func arguments() throws -> [Node] {
            try need("(")
            var a: [Node] = []
            if take(")") { return a }
            repeat { a.append(try expression()) } while take(",")
            try need(")")
            return a
        }
        mutating func member() throws -> String {
            try need(".")
            guard case .name(let n)? = peek else { throw ExpressionError.syntax("expected a name after “.”") }
            i += 1; return n
        }
        /// `transform.position[1]`, `rotation`, `scale` … after an optional layer reference.
        mutating func property(_ layer: Node?, first: String) throws -> Node {
            var n = first
            if n == "transform" { n = try member() }
            func pick(_ axes: [TransformProperty]) throws -> TransformProperty {
                guard take("[") else { return axes[0] }
                guard case .number(let k)? = peek, k >= 0, Int(k) < axes.count else { throw ExpressionError.syntax("bad axis") }
                i += 1; try need("]"); return axes[Int(k)]
            }
            let p: TransformProperty
            switch n {
            case "position": p = try pick([.positionX, .positionY, .positionZ])
            case "anchorPoint": p = try pick([.anchorX, .anchorY])
            case "scale": p = take("[") ? try { () -> TransformProperty in
                guard case .number(let k)? = peek, k == 0 || k == 1 else { throw ExpressionError.syntax("bad axis") }
                i += 1; try need("]"); return .scale }() : .scale
            case "rotation", "zRotation": p = .rotation
            case "xRotation": p = .rotationX
            case "yRotation": p = .rotationY
            default:
                guard let t = TransformProperty(rawValue: n) else { throw ExpressionError.unknown(n) }
                p = t
            }
            if peek == .op("."), i + 1 < tokens.count, tokens[i + 1] == .name("valueAtTime") {
                i += 2
                let a = try arguments()
                guard a.count == 1 else { throw ExpressionError.badArguments("valueAtTime") }
                return .property(layer, PropertyRef(transform: p), a[0])
            }
            return .property(layer, PropertyRef(transform: p), nil)
        }
        mutating func primary() throws -> Node {
            guard let t = peek else { throw ExpressionError.syntax("it ends too early") }
            i += 1
            switch t {
            case .number(let v): return .number(v)
            case .text(let s): return .text(s)
            case .op("("): let e = try expression(); try need(")"); return e
            case .op(let o): throw ExpressionError.syntax("unexpected “\(o)”")
            case .name(let n):
                switch n {
                case "true": return .number(1)
                case "false": return .number(0)
                case "Math":
                    let m = try member()
                    if m == "PI" { return .number(.pi) }
                    if m == "E" { return .number(M_E) }
                    return .call("Math." + m, try arguments())
                case "thisComp":
                    let m = try member()
                    if m == "layer" { return try layerReference() }
                    return .variable("thisComp." + m)
                case "layer": i -= 1; i += 1; return try layerReference()
                case "thisLayer":
                    let m = try member()
                    return ["index", "inPoint", "outPoint", "width", "height"].contains(m) ? .variable(m) : try property(nil, first: m)
                case "transform": return try property(nil, first: n)
                default:
                    if peek == .op("(") { return .call(n, try arguments()) }
                    if ["position", "anchorPoint", "scale", "rotation", "opacity"].contains(n) || TransformProperty(rawValue: n) != nil { return try property(nil, first: n) }
                    return .variable(n)
                }
            }
        }
        mutating func layerReference() throws -> Node {
            let a = try arguments()
            guard a.count == 1 else { throw ExpressionError.badArguments("layer") }
            return try property(a[0], first: try member())
        }
    }

    // MARK: Running

    private struct Machine {
        var ctx: ExpressionContext
        var variables: [String: Double] = [:]
        var steps = 0
        /// Set by posterizeTime.
        var frame: Double
        var fps: Double { ctx.comp.frameRate }
        var time: Double { (frame + Double(ctx.layer.startFrame)) / fps }

        mutating func run(_ n: Node) throws -> Double {
            steps += 1
            guard steps < 5000 else { throw ExpressionError.tooComplex }
            switch n {
            case .number(let v): return v
            case .text(let s): throw ExpressionError.badArguments("“\(s)”")
            case .block(let s): var last = 0.0; for x in s { last = try run(x) }; return last
            case .assign(let name, let e): let v = try run(e); variables[name] = v; return v
            case .unary(let o, let e): let v = try run(e); return o == "-" ? -v : v == 0 ? 1 : 0
            case .ternary(let c, let a, let b): return try run(run(c) != 0 ? a : b)
            case .binary(let o, let l, let r):
                let a = try run(l)
                if o == "&&" { return a == 0 ? 0 : try run(r) }
                if o == "||" { return a != 0 ? a : try run(r) }
                let b = try run(r)
                switch o {
                case "+": return a + b
                case "-": return a - b
                case "*": return a * b
                case "/": return a / b
                case "%": return a.truncatingRemainder(dividingBy: b)
                case "**": return pow(a, b)
                case "<": return a < b ? 1 : 0
                case ">": return a > b ? 1 : 0
                case "<=": return a <= b ? 1 : 0
                case ">=": return a >= b ? 1 : 0
                case "==": return a == b ? 1 : 0
                default: return a != b ? 1 : 0
                }
            case .variable(let v): return try variable(v)
            case .property(let l, let p, let at):
                let layer = try l.map { try self.layer($0) } ?? ctx.layer
                let t = try at.map { try run($0) * fps } ?? frame + Double(ctx.layer.startFrame)
                return ctx.evaluator.value(layer, .transform(p.transform), at: t - Double(layer.startFrame), in: ctx.comp, depth: layer.id == ctx.layer.id && ctx.path == .transform(p.transform) ? 8 : ctx.depth + 1)
            case .call(let f, let a): return try call(f, a)
            }
        }

        mutating func layer(_ n: Node) throws -> Layer {
            if case .text(let name) = n {
                guard let l = ctx.comp.layers.first(where: { $0.name == name }) else { throw ExpressionError.unknown("layer \(name)") }
                return l
            }
            // Numbered from the top, as in the timeline.
            let i = Int(try run(n))
            guard i >= 1, i <= ctx.comp.layers.count else { throw ExpressionError.unknown("layer \(i)") }
            return ctx.comp.layers[ctx.comp.layers.count - i]
        }

        func level(_ l: [Float]?) -> Double {
            guard let l, !l.isEmpty else { return 0 }
            let f = min(max(frame + Double(ctx.layer.startFrame), 0), Double(l.count - 1)), i = Int(f), j = min(i + 1, l.count - 1)
            return Double(l[i]) + Double(l[j] - l[i]) * (f - Double(i))
        }

        mutating func variable(_ v: String) throws -> Double {
            if let x = variables[v] { return x }
            let c = ctx.comp
            switch v {
            case "time": return time
            case "value": return ctx.value.value(at: frame)
            case "index": return Double(c.layers.count - (c.index(of: ctx.layer.id) ?? 0))
            case "inPoint": return Double(ctx.layer.startFrame) / fps
            case "outPoint": return Double(ctx.layer.endFrame) / fps
            case "audio": return level(c.audioLevels)
            case "bass": return level(c.bassLevels)
            case "width", "thisComp.width": return Double(c.width)
            case "height", "thisComp.height": return Double(c.height)
            case "thisComp.duration": return c.duration
            case "thisComp.frameDuration": return 1 / fps
            case "thisComp.numLayers": return Double(c.layers.count)
            default: throw ExpressionError.unknown(v)
            }
        }

        mutating func call(_ f: String, _ nodes: [Node]) throws -> Double {
            if f == "loopOut" || f == "loopIn" {
                var kind = "cycle"
                if let first = nodes.first { guard case .text(let s) = first else { throw ExpressionError.badArguments(f) }; kind = s }
                guard let k = LoopKind(rawValue: kind) else { throw ExpressionError.badArguments(f) }
                return ctx.value.looped(k, at: frame, before: f == "loopIn")
            }
            let a = try nodes.map { try run($0) }
            func need(_ r: ClosedRange<Int>) throws { guard r.contains(a.count) else { throw ExpressionError.badArguments(f) } }
            func ramp(_ shape: (Double) -> Double) throws -> Double {
                guard a.count == 3 || a.count == 5 else { throw ExpressionError.badArguments(f) }
                let (lo, hi, x, y) = a.count == 5 ? (a[1], a[2], a[3], a[4]) : (0, 1, a[1], a[2])
                let t = lo == hi ? (a[0] < lo ? 0 : 1) : min(max((a[0] - lo) / (hi - lo), 0), 1)
                return x + (y - x) * shape(t)
            }
            switch f {
            case "wiggle":
                try need(2...5)
                let octaves = min(max(Int(a.count > 2 ? a[2] : 1), 1), 8), falloff = a.count > 3 ? a[3] : 0.5, t = a.count > 4 ? a[4] : time
                var sum = 0.0, amp = a[1], freq = a[0]
                for o in 0..<octaves { sum += Noise.smooth(t * freq, seed: ctx.seed + Double(o) * 17) * amp; amp *= falloff; freq *= 2 }
                return ctx.value.value(at: frame) + sum
            case "valueAtTime": try need(1...1); return ctx.value.value(at: a[0] * fps - Double(ctx.layer.startFrame))
            case "linear": return try ramp { $0 }
            case "ease": return try ramp { $0 * $0 * (3 - 2 * $0) }
            case "easeIn": return try ramp { $0 * $0 }
            case "easeOut": return try ramp { 1 - (1 - $0) * (1 - $0) }
            case "clamp": try need(3...3); return min(max(a[0], min(a[1], a[2])), max(a[1], a[2]))
            case "random":
                try need(0...2)
                let u = Noise.hash(frame.rounded(.down), ctx.seed + Double(steps))
                return a.isEmpty ? u : a.count == 1 ? u * a[0] : a[0] + u * (a[1] - a[0])
            case "noise": try need(1...1); return Noise.smooth(a[0], seed: 1)
            case "posterizeTime":
                try need(1...1)
                guard a[0] > 0 else { throw ExpressionError.badArguments(f) }
                frame = (time * a[0]).rounded(.down) / a[0] * fps - Double(ctx.layer.startFrame)
                return 0
            case "degreesToRadians": try need(1...1); return a[0] * .pi / 180
            case "radiansToDegrees": try need(1...1); return a[0] * 180 / .pi
            default: break
            }
            let one: [String: (Double) -> Double] = ["sin": { sin($0) }, "cos": { cos($0) }, "tan": { tan($0) }, "asin": { asin($0) }, "acos": { acos($0) }, "atan": { atan($0) }, "abs": { abs($0) }, "sqrt": { sqrt($0) },
                                                     "floor": { floor($0) }, "ceil": { ceil($0) }, "round": { floor($0 + 0.5) }, "exp": { exp($0) }, "log": { log($0) }, "sign": { $0 > 0 ? 1 : $0 < 0 ? -1 : 0 }]
            guard f.hasPrefix("Math.") else { throw ExpressionError.unknown(f) }
            let m = String(f.dropFirst(5))
            if let g = one[m] { try need(1...1); return g(a[0]) }
            switch m {
            case "atan2": try need(2...2); return atan2(a[0], a[1])
            case "pow": try need(2...2); return pow(a[0], a[1])
            case "min": try need(1...20); return a.min()!
            case "max": try need(1...20); return a.max()!
            case "random": try need(0...0); return Noise.hash(frame.rounded(.down), ctx.seed + Double(steps))
            default: throw ExpressionError.unknown(f)
            }
        }
    }

    func evaluate(_ ctx: ExpressionContext) throws -> Double {
        var m = Machine(ctx: ctx, frame: ctx.frame)
        let v = try m.run(root)
        guard v.isFinite else { throw ExpressionError.notANumber }
        return v
    }
}

/// Repeatable randomness: the same input always gives the same number.
public enum Noise {
    public static func hash(_ a: Double, _ b: Double) -> Double {
        var g = SplitMix(seed: a.bitPattern &* 0x9E3779B97F4A7C15 ^ b.bitPattern)
        _ = g.next()
        return g.unit()
    }
    /// −1…1, continuous, about one bump per unit.
    public static func smooth(_ x: Double, seed: Double) -> Double {
        let i = x.rounded(.down), f = x - i, u = f * f * f * (f * (f * 6 - 15) + 10)
        // Gradient noise: zero at the lattice, so it drifts instead of stepping.
        let g0 = hash(i, seed) * 2 - 1, g1 = hash(i + 1, seed) * 2 - 1
        let v0 = hash(i, seed + 0.5) * 2 - 1, v1 = hash(i + 1, seed + 0.5) * 2 - 1
        return min(max((v0 + g0 * f * 0.5) * (1 - u) + (v1 + g1 * (f - 1) * 0.5) * u, -1), 1)
    }
}
