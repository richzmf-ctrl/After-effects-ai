import Foundation

/// Ready-made, data-only settings. The lists are generated from a smaller number
/// of hand-made recipes; the counts in the app say which is which.
public enum PresetLibrary {
    public struct VelocityCurve: Sendable, Equatable, Identifiable {
        public var id: String { name }
        public var name: String
        public var family: String
        /// Relative speed at 33 even steps through the clip.
        public var profile: [Double]
        public func speed(_ t: Double) -> Double {
            let p = min(max(t, 0), 1) * Double(profile.count - 1), i = min(Int(p), profile.count - 2)
            return profile[i] + (profile[i + 1] - profile[i]) * (p - Double(i))
        }
    }

    public static let velocityRecipes: [(name: String, shape: @Sendable (Double, Double) -> Double)] = {
        @Sendable func s(_ x: Double) -> Double { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }
        @Sendable func bump(_ t: Double, _ c: Double, _ w: Double) -> Double { exp(-pow((t - c) / w, 2)) }
        // Each takes clip time and a position 0…1 at which the main event happens.
        return [
            ("Rush then linger", { t, p in 1 - s((t - p + 0.12) / 0.24) }), ("Linger then rush", { t, p in s((t - p + 0.12) / 0.24) }),
            ("Hit", { t, p in bump(t, p, 0.09) }), ("Wide hit", { t, p in bump(t, p, 0.2) }), ("Hold the moment", { t, p in 1 - bump(t, p, 0.2) }),
            ("Double hit", { t, p in max(bump(t, p * 0.6, 0.07), bump(t, p * 0.6 + 0.38, 0.07)) }), ("Triple hit", { t, p in max(bump(t, p - 0.25, 0.05), max(bump(t, p, 0.05), bump(t, p + 0.25, 0.05))) }),
            ("Heartbeat", { t, p in max(bump(t, p, 0.05), 0.7 * bump(t, p + 0.13, 0.05)) }), ("Climb", { t, p in pow(t, 1 + 3 * p) }), ("Fall", { t, p in pow(1 - t, 1 + 3 * (1 - p)) }),
            ("Both ends", { t, p in let a = 0.15 + p * 0.3, b = 0.45 - p * 0.3; return max(1 - s(t / a), s((t - 1 + b) / b)) }), ("Wave", { t, p in 0.5 + 0.5 * sin((t * 2 + p) * 2 * .pi) }), ("Stutter", { t, p in Int((t + p) * 10) % 2 == 0 ? 1 : 0 }),
        ]
    }()
    public static let velocity: [VelocityCurve] = {
        let positions: [(String, Double)] = [("early", 0.25), ("middle", 0.5), ("late", 0.75)]
        let depths: [(String, Double, Double)] = [("gentle", 0.55, 1.6), ("strong", 0.3, 2.6), ("extreme", 0.12, 4.5)]
        var out: [VelocityCurve] = []
        for r in velocityRecipes { for (pn, p) in positions { for (dn, lo, hi) in depths {
            let profile: [Double] = (0...32).map { i in lo + (hi - lo) * min(max(r.shape(Double(i) / 32, p), 0), 1) }
            out.append(VelocityCurve(name: "\(r.name), \(pn), \(dn)", family: r.name, profile: profile))
        } } }
        return out
    }()

    static func stack(_ name: String, _ category: String, _ e: [Effect]) -> EffectPreset { EffectPreset(name: name, category: category, effects: e) }

    public static let shake: [EffectPreset] = {
        let recipes: [(String, Double, Double, Double)] = [("Breathing camera", 10, 0.8, 0.3), ("Handheld", 16, 2.2, 0.5), ("Walking", 26, 3.4, 0.9), ("Running", 48, 6, 2), ("Vehicle", 14, 12, 0.6), ("Engine rumble", 7, 24, 0.2),
                                                         ("Bass hit", 60, 10, 1.6), ("Explosion", 110, 13, 4), ("Earthquake", 85, 7, 2.5), ("Nervous", 12, 17, 0.4), ("Drunk", 70, 0.6, 7), ("Sway", 55, 0.45, 2.5), ("Tremor", 5, 28, 0.1), ("Whirl", 40, 4, 11)]
        return recipes.flatMap { n, a, f, r in
            [("soft", 0.5), ("medium", 1.0), ("hard", 1.8)].flatMap { sn, k in
                [("", 1.0), (", slower", 0.6), (", faster", 1.5)].map { tn, q in stack("\(n), \(sn)\(tn)", "Shake", [Effect("shake", ["amplitude": a * k, "frequency": min(30, f * q), "rotation": min(20, r * k), "seed": 1])]) }
            }
        }
    }()

    /// Name, then the recipe at normal strength.
    public static let colorRecipes: [(name: String, effects: [Effect])] = {
        func g(_ v: [String: Double]) -> Effect { Effect("colorGrade", v) }
        func t(_ s: Double, _ h: Double, _ a: Double) -> Effect { Effect("splitTone", ["shadowHue": s, "highlightHue": h, "amount": a, "balance": 0]) }
        func film(_ p: Double, _ a: Double = 0.8) -> Effect { Effect("filmStock", ["profile": p, "amount": a, "fade": 0]) }
        return [
            ("Blockbuster", [Effect("tealOrange", ["amount": 0.9]), g(["contrast": 0.2])]), ("Desert Epic", [g(["temperature": 0.4, "contrast": 0.22, "saturation": 0.08]), t(0.07, 0.11, 0.25)]),
            ("Silver Blue", [g(["contrast": 0.18, "saturation": -0.25, "temperature": -0.35]), t(0.6, 0.55, 0.2)]), ("Night City", [film(2), g(["exposure": -0.2, "contrast": 0.2, "saturation": 0.15])]),
            ("Neon", [g(["saturation": 0.45, "contrast": 0.25]), t(0.75, 0.9, 0.3)]), ("Moonlight", [g(["exposure": -0.4, "temperature": -0.5, "saturation": -0.3])]), ("Golden Hour", [film(1), g(["temperature": 0.25, "exposure": 0.12])]),
            ("Honey", [g(["temperature": 0.45, "tint": 0.05, "contrast": 0.05, "shadows": 0.15])]), ("Rose", [t(0.93, 0.02, 0.35), g(["exposure": 0.1])]), ("Cotton Candy", [t(0.8, 0.93, 0.4), g(["exposure": 0.2, "contrast": -0.15, "saturation": 0.1])]),
            ("Lavender Haze", [t(0.74, 0.8, 0.4), g(["contrast": -0.12, "blacks": 0.3])]), ("Mint", [t(0.45, 0.4, 0.3), g(["exposure": 0.1, "saturation": -0.1])]), ("Emerald", [t(0.42, 0.13, 0.35), g(["contrast": 0.15])]),
            ("Hero Red", [t(0.62, 0.02, 0.3), g(["contrast": 0.25, "saturation": 0.2])]), ("Villain Green", [t(0.38, 0.3, 0.4), g(["exposure": -0.3, "contrast": 0.3, "saturation": -0.2])]), ("Dark Realm", [t(0.72, 0.08, 0.3), g(["exposure": -0.35, "contrast": 0.3, "saturation": -0.15])]),
            ("Horror", [g(["exposure": -0.45, "contrast": 0.35, "saturation": -0.55, "temperature": -0.15]), t(0.5, 0.45, 0.2)]), ("Bleak", [Effect("bleachBypass", ["amount": 0.7]), g(["saturation": -0.2])]), ("War Film", [Effect("bleachBypass", ["amount": 0.9]), g(["temperature": 0.1])]),
            ("Daylight Print", [film(0)]), ("Portrait Film", [film(1)]), ("Tungsten Film", [film(2)]), ("Green Negative", [film(3)]), ("Seventies", [film(4)]), ("Slide Film", [film(5)]), ("Documentary", [film(6)]), ("Silver Screen", [film(7, 1)]),
            ("Noir", [Effect("blackAndWhite", ["amount": 1, "red": 0.9, "green": 0.6, "blue": 0.2]), g(["contrast": 0.45])]), ("Soft Monochrome", [Effect("blackAndWhite", ["amount": 1]), g(["contrast": -0.15, "blacks": 0.2])]), ("Sepia", [Effect("blackAndWhite", ["amount": 0.9]), t(0.07, 0.11, 0.6)]),
            ("Summer", [g(["exposure": 0.18, "saturation": 0.25, "temperature": 0.15, "contrast": 0.08])]), ("Beach", [g(["exposure": 0.2, "vibrance": 0.4, "highlights": -0.2]), t(0.52, 0.12, 0.15)]), ("Winter", [g(["temperature": -0.4, "exposure": 0.15, "saturation": -0.15])]),
            ("Christmas", [g(["temperature": 0.3, "saturation": 0.25]), t(0.38, 0.05, 0.2)]), ("Autumn", [Effect("hslSelective", ["hue": 0.25, "range": 0.1, "shift": -45, "saturation": 0.2]), g(["temperature": 0.25])]), ("Blockworld", [g(["saturation": 0.35, "contrast": 0.15, "vibrance": 0.2])]),
            ("Faded", [g(["contrast": -0.25, "blacks": 0.6, "saturation": -0.15])]), ("Matte", [Effect("curves", ["black": 0.09, "shadows": 0.27, "white": 0.95])]), ("Crisp", [Effect("curves", ["shadows": 0.18, "highlights": 0.82]), g(["vibrance": 0.2])]),
            ("Skin Glow", [Effect("skinTone", ["brightness": 0.3, "even": 0.5, "warmth": 0.15]), g(["exposure": 0.06])]), ("Duotone Violet", [Effect("duotone", ["amount": 0.85])]), ("Heat Map", [Effect("gradientMap", ["amount": 0.9])]),
        ]
    }()
    public static let color: [EffectPreset] = colorRecipes.flatMap { n, e in
        [("soft", 0.5), ("", 1.0), ("strong", 1.5)].map { sn, k in stack(sn.isEmpty ? n : "\(n), \(sn)", "Color", e.map { scaled($0, k) }) }
    }

    /// Moves every parameter away from its neutral value by `k`.
    public static func scaled(_ e: Effect, _ k: Double) -> Effect {
        guard let d = EffectCatalog[e.type], k != 1 else { return e }
        // Choices, not amounts.
        let fixed: Set = ["profile", "hue", "range", "softness", "shadowHue", "highlightHue", "balance", "angle", "seed", "frequency", "rate", "threshold", "radius", "size", "x", "y", "falloff", "quality", "red", "green", "blue", "tintR", "tintG", "tintB",
                          "darkR", "darkG", "darkB", "lightR", "lightG", "lightB", "lowR", "lowG", "lowB", "midR", "midG", "midB", "highR", "highG", "highB", "count", "speed", "pitch", "skinOnly", "points", "highlightsBoost"]
        var o = e
        for (key, v) in e.parameters where !fixed.contains(key) {
            guard let s = d.spec(key) else { continue }
            let neutral: Double = key == "amount" || key == "intensity" || s.range.lowerBound == 0 && e.type != "curves" && e.type != "colorMatch" ? 0 : s.defaultValue
            o.parameters[key] = v.mapValues { min(max(neutral + ($0 - neutral) * k, s.range.lowerBound), s.range.upperBound) }
        }
        return o
    }

    public static let looks: [EffectPreset] = [
        stack("Dream Bloom", "Light", [Effect("deepBloom", ["intensity": 1.1, "threshold": 0.5, "radius": 260]), Effect("gaussianBlur", ["radius": 1.5])]), stack("Pink Glow", "Light", [Effect("deepBloom", ["intensity": 1, "threshold": 0.55, "tintR": 1.6, "tintG": 0.6, "tintB": 1.1])]),
        stack("Golden Glow", "Light", [Effect("deepBloom", ["intensity": 0.9, "threshold": 0.55, "tintR": 1.4, "tintG": 1, "tintB": 0.55])]), stack("Anamorphic", "Light", [Effect("anamorphicFlare", [:]), Effect("vignette", ["amount": 0.35])]), stack("Sun Beams", "Light", [Effect("volumetricBeams", [:]), Effect("glow", ["intensity": 0.4])]),
        stack("Camcorder 1994", "Analog", [Effect("vhs", [:]), Effect("camcorder", [:])]), stack("Worn Tape", "Analog", [Effect("vhs", ["tracking": 1, "jitter": 2]), Effect("tapeDamage", [:])]), stack("Arcade Screen", "Analog", [Effect("pixelate", ["size": 6]), Effect("crt", [:])]), stack("Broadcast 1965", "Analog", [Effect("oldTV", [:])]),
        stack("Silent Film", "Film", [Effect("filmStock", ["profile": 7, "amount": 1]), Effect("filmDamage", ["scratches": 0.8, "dust": 0.7, "flicker": 0.6]), Effect("vignette", ["amount": 0.6])]), stack("Super 8", "Film", [Effect("filmStock", ["profile": 4]), Effect("filmGrain", ["amount": 0.16, "size": 2.5]), Effect("gateWeave", [:]), Effect("filmDust", ["amount": 0.3])]),
        stack("35 mm", "Film", [Effect("filmStock", ["profile": 0]), Effect("halation", [:]), Effect("filmGrain", [:])]), stack("Data Corruption", "Glitch", [Effect("pixelDisplacement", [:]), Effect("rgbDisplacement", [:]), Effect("glitchBars", [:])]), stack("Twitch Attack", "Glitch", [Effect("twitchZoom", [:]), Effect("twitchSlide", [:]), Effect("exposurePulse", [:])]),
        stack("Comic Book", "Stylize", [Effect("cartoon", [:]), Effect("halftone", ["amount": 0.35, "size": 10])]), stack("Pencil", "Stylize", [Effect("sketch", [:])]), stack("Clean Phone Video", "Enhance", [Effect("deblock", [:]), Effect("denoise", [:]), Effect("sharpen", ["amount": 0.6])]),
    ].map { p in
        // Presets list only what they change; the rest are catalog defaults.
        var p = p; p.effects = p.effects.map(complete); return p
    }
    static func complete(_ e: Effect) -> Effect {
        guard let d = EffectCatalog[e.type] else { return e }
        return d.make(e.parameters.mapValues(\.base))
    }

    public struct Typography: Sendable, Equatable, Identifiable {
        public var id: String { name }
        public var name: String
        public var spec: TextSpec
        public var effects: [Effect]
    }
    public static let typography: [Typography] = {
        let faces: [(String, String, Double, (inout TextSpec) -> Void)] = [
            ("Clean", "HelveticaNeue-Bold", 96, { _ in }), ("Impact", "Impact", 130, { $0.tracking = -10 }), ("Condensed", "AvenirNextCondensed-Heavy", 128, { _ in }), ("Elegant", "Didot-Bold", 100, { $0.tracking = 40 }),
            ("Typewriter", "AmericanTypewriter-Bold", 84, { _ in }), ("Handwritten", "SnellRoundhand-Black", 120, { _ in }), ("Marker", "MarkerFelt-Wide", 104, { _ in }), ("Mono", "Menlo-Bold", 72, { $0.tracking = 20 }),
            ("Wide", "Futura-CondensedExtraBold", 110, { $0.tracking = 120 }), ("Outlined", "AvenirNext-Heavy", 110, { $0.strokeWidth = 6 }),
        ]
        let moves: [(String, TextAnimator)] = [
            ("typewriter", TextAnimator(.typewriter, stagger: 0.06, duration: 0.05)), ("fade by letter", TextAnimator(.fade)), ("rise", TextAnimator(.rise, out: true)), ("drop and bounce", TextAnimator(.drop, duration: 0.6, overshoot: true)),
            ("word slide", TextAnimator(.slideLeft, unit: .word, stagger: 0.1)), ("pop", TextAnimator(.pop, order: .fromCenter, overshoot: true, out: true)), ("word pop", TextAnimator(.pop, unit: .word, stagger: 0.14, overshoot: true)), ("zoom out", TextAnimator(.zoomOut, unit: .word, stagger: 0.08)),
            ("spin in", TextAnimator(.spin, stagger: 0.05)), ("tumble", TextAnimator(.tumble, order: .random)), ("scatter", TextAnimator(.scatter, order: .random, stagger: 0.02, duration: 0.8, out: true)), ("wave", TextAnimator(.wave)),
        ]
        return faces.flatMap { fn, font, size, tweak in
            moves.map { mn, a in
                var t = TextSpec(""); t.fontName = font; t.size = size; t.animator = a; tweak(&t)
                return Typography(name: "\(fn) – \(mn)", spec: t, effects: [])
            }
        }
    }()

    /// Everything the browser lists as effect presets.
    public static let effectStacks: [EffectPreset] = EffectPreset.builtIn + looks + color + shake
}
