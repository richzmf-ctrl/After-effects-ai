import Foundation

public struct ParameterSpec: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var range: ClosedRange<Double>
    public var defaultValue: Double
    /// Lengths in composition pixels must be scaled for reduced-size previews.
    public var isLength: Bool
    init(_ id: String, _ title: String, _ range: ClosedRange<Double>, _ value: Double, length: Bool = false) {
        self.id = id; self.title = title; self.range = range; defaultValue = value; isLength = length
    }
}

public struct EffectDescriptor: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var suite: String
    public var category: String
    /// One sentence for the browser: what it does, and what it needs.
    public var summary: String
    public var parameters: [ParameterSpec]
    /// Extra input besides the picture itself.
    public var needs: Input
    public enum Input: String, Sendable, Codable {
        case nothing
        /// Motion between frames, estimated from the clip. Only video layers have it.
        case motion
        /// The clip's neighbouring frames. Only video layers have them.
        case neighbours
        /// A .cube file.
        case lut
    }
    /// 0 → 1 hides the layer: meant to be animated for transitions.
    public var isTransition: Bool { category == "Transition" }
    public func spec(_ id: String) -> ParameterSpec? { parameters.first { $0.id == id } }

    public func make(_ overrides: [String: Double] = [:], confidence: Double? = nil) -> Effect {
        var values = Dictionary(uniqueKeysWithValues: parameters.map { ($0.id, $0.defaultValue) })
        for (k, v) in overrides where values[k] != nil { values[k] = v }
        return Effect(id, values, confidence: confidence)
    }
}

/// Every effect listed here has a Metal kernel in the app; tests assert the
/// two stay in step and that each one changes the picture. Presets reference
/// effects by id and carry data only.
public enum EffectCatalog {
    public static let all: [EffectDescriptor] = EffectSuites.all
    /// In the order the browser shows them.
    public static let suites: [String] = all.reduce(into: []) { if !$0.contains($1.suite) { $0.append($1.suite) } }
    public static let categories: [String] = all.reduce(into: []) { if !$0.contains($1.category) { $0.append($1.category) } }

    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    public static subscript(_ id: String) -> EffectDescriptor? { byID[id] }
}

/// A reusable, data-only stack of effects.
public struct EffectPreset: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var name: String
    public var category: String
    public var effects: [Effect]
    public init(name: String, category: String, effects: [Effect]) { self.name = name; self.category = category; self.effects = effects }

    /// Unknown effect types come from newer versions or bad files.
    public var unsupportedEffects: [String] { effects.map(\.type).filter { EffectCatalog[$0] == nil } }

    public static let builtIn: [EffectPreset] = [
        EffectPreset(name: "Silver-Blue Cinematic", category: "Color", effects: [
            Effect("colorGrade", ["contrast": 0.18, "saturation": -0.25, "temperature": -0.35, "highlights": 0.1, "shadows": -0.1]),
            Effect("splitTone", ["shadowHue": 0.6, "highlightHue": 0.55, "amount": 0.2]), Effect("vignette", ["amount": 0.35])]),
        EffectPreset(name: "Warm Romantic", category: "Color", effects: [
            Effect("colorGrade", ["exposure": 0.15, "temperature": 0.3, "saturation": 0.08, "shadows": 0.12]),
            Effect("glow", ["intensity": 0.5, "threshold": 0.55, "radius": 70])]),
        EffectPreset(name: "Dark Fantasy", category: "Color", effects: [
            Effect("colorGrade", ["exposure": -0.35, "contrast": 0.3, "saturation": -0.15, "tint": 0.05]),
            Effect("splitTone", ["shadowHue": 0.72, "highlightHue": 0.08, "amount": 0.3]), Effect("vignette", ["amount": 0.6]),
            Effect("filmGrain", ["amount": 0.06])]),
        EffectPreset(name: "Velocity Punch", category: "Edit", effects: [
            Effect("glow", ["intensity": 0.7, "threshold": 0.65]), Effect("chromaticAberration", ["amount": 0.008]),
            Effect("sharpen", ["amount": 0.5])]),
        EffectPreset(name: "Christmas Glow", category: "Color", effects: [
            Effect("colorGrade", ["temperature": 0.25, "saturation": 0.2]),
            Effect("glow", ["intensity": 1.1, "threshold": 0.5, "radius": 90, "tintR": 1.2, "tintG": 1.0, "tintB": 0.8])]),
    ]
}
