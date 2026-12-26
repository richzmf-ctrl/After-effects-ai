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
    public var parameters: [ParameterSpec]
    public func spec(_ id: String) -> ParameterSpec? { parameters.first { $0.id == id } }

    public func make(_ overrides: [String: Double] = [:], confidence: Double? = nil) -> Effect {
        var values = Dictionary(uniqueKeysWithValues: parameters.map { ($0.id, $0.defaultValue) })
        for (k, v) in overrides where values[k] != nil { values[k] = v }
        return Effect(id, values, confidence: confidence)
    }
}

/// Every effect listed here has a Metal kernel in the app; a test asserts the
/// two stay in step. Presets reference effects by id and carry data only.
public enum EffectCatalog {
    public static let all: [EffectDescriptor] = {
        typealias P = ParameterSpec
        func e(_ id: String, _ title: String, _ suite: String, _ category: String, _ p: [P]) -> EffectDescriptor {
            EffectDescriptor(id: id, title: title, suite: suite, category: category, parameters: p)
        }
        let crystal = "Crystal FX Suite", grade = "CinemaGrade", cine = "Cinematic FX Suite"
        return [
            e("glow", "Infinite Glow", "Infinite Glow", "Light", [
                P("intensity", "Intensity", 0...4, 0.8), P("threshold", "Threshold", 0...1, 0.6),
                P("radius", "Radius", 0...300, 60, length: true), P("falloff", "Falloff", 0...1, 0.5),
                P("tintR", "Tint red", 0...2, 1), P("tintG", "Tint green", 0...2, 1), P("tintB", "Tint blue", 0...2, 1)]),
            e("edgeGlow", "Edge Glow", crystal, "Light", [
                P("intensity", "Intensity", 0...4, 1), P("radius", "Width", 0.5...8, 1.5, length: true),
                P("tintR", "Red", 0...2, 0.7), P("tintG", "Green", 0...2, 0.4), P("tintB", "Blue", 0...2, 1.6)]),
            e("lightLeak", "Light Leak", crystal, "Light", [
                P("intensity", "Intensity", 0...2, 0.6), P("position", "Position", -0.5...1.5, 0.2), P("hue", "Hue", 0...1, 0.07)]),
            e("lensFlare", "LensLight Flare", "LensLight Pro", "Light", [
                P("intensity", "Intensity", 0...3, 1), P("x", "Light X", 0...1, 0.3), P("y", "Light Y", 0...1, 0.3),
                P("streak", "Anamorphic streak", 0...2, 0.8), P("ghosts", "Ghosts", 0...2, 0.6)]),
            e("gaussianBlur", "Soft Blur", cine, "Blur", [P("radius", "Radius", 0...200, 20, length: true)]),
            e("directionalBlur", "Directional Blur", "RealMotion Blur", "Blur", [
                P("length", "Length", 0...600, 80, length: true), P("angle", "Angle", -180...180, 0)]),
            e("zoomBlur", "Zoom Blur", crystal, "Blur", [
                P("amount", "Amount", 0...1, 0.2), P("x", "Centre X", 0...1, 0.5), P("y", "Centre Y", 0...1, 0.5)]),
            e("spinBlur", "Spin Blur", crystal, "Blur", [P("angle", "Angle", 0...90, 10)]),
            e("rgbSplit", "RGB Separation", crystal, "Distort", [
                P("amount", "Amount", 0...150, 12, length: true), P("angle", "Angle", -180...180, 0)]),
            e("chromaticAberration", "Chromatic Aberration", crystal, "Distort", [P("amount", "Amount", 0...0.1, 0.01)]),
            e("lensDistortion", "Lens Distortion", crystal, "Distort", [P("amount", "Amount", -1...1, 0.2)]),
            e("shake", "Camera Shake", crystal, "Distort", [
                P("amplitude", "Amplitude", 0...300, 30, length: true), P("frequency", "Frequency (Hz)", 0...30, 9),
                P("rotation", "Rotation", 0...20, 1), P("seed", "Seed", 0...100, 1)]),
            e("glitch", "Digital Glitch", crystal, "Distort", [
                P("amount", "Amount", 0...1, 0.4), P("blockSize", "Block size", 4...200, 40, length: true), P("rate", "Rate (Hz)", 0...30, 12)]),
            e("kaleidoscope", "Kaleidoscope", crystal, "Distort", [P("segments", "Segments", 2...16, 6), P("rotation", "Rotation", -180...180, 0)]),
            e("motionTile", "Motion Tile", cine, "Distort", [
                P("scale", "Zoom out", 1...8, 1), P("offsetX", "Offset X", -4...4, 0), P("offsetY", "Offset Y", -4...4, 0)]),
            e("exposureFlash", "Flash", crystal, "Light", [P("amount", "Amount", -1...1, 0.5)]),
            e("flicker", "Flicker", crystal, "Light", [P("amount", "Amount", 0...1, 0.2), P("rate", "Rate (Hz)", 0...30, 12)]),
            e("colorGrade", "CinemaGrade", grade, "Color", [
                P("exposure", "Exposure", -4...4, 0), P("contrast", "Contrast", -1...1, 0), P("saturation", "Saturation", -1...2, 0),
                P("vibrance", "Vibrance", -1...1, 0), P("temperature", "Temperature", -1...1, 0), P("tint", "Tint", -1...1, 0),
                P("highlights", "Highlights", -1...1, 0), P("shadows", "Shadows", -1...1, 0),
                P("whites", "Whites", -1...1, 0), P("blacks", "Blacks", -1...1, 0), P("hue", "Hue", -180...180, 0),
                P("skinProtect", "Skin protection", 0...1, 0)]),
            e("colorWheels", "Color Wheels", grade, "Color", [
                P("liftR", "Lift red", -0.5...0.5, 0), P("liftG", "Lift green", -0.5...0.5, 0), P("liftB", "Lift blue", -0.5...0.5, 0),
                P("gammaR", "Gamma red", 0.2...3, 1), P("gammaG", "Gamma green", 0.2...3, 1), P("gammaB", "Gamma blue", 0.2...3, 1),
                P("gainR", "Gain red", 0...3, 1), P("gainG", "Gain green", 0...3, 1), P("gainB", "Gain blue", 0...3, 1)]),
            e("colorMatch", "Reference Color Match", grade, "Color", [
                P("gainR", "Gain red", 0...4, 1), P("gainG", "Gain green", 0...4, 1), P("gainB", "Gain blue", 0...4, 1),
                P("offsetR", "Offset red", -1...1, 0), P("offsetG", "Offset green", -1...1, 0), P("offsetB", "Offset blue", -1...1, 0),
                P("saturation", "Saturation", 0...3, 1), P("amount", "Amount", 0...1, 1)]),
            e("splitTone", "Split Tone", grade, "Color", [
                P("shadowHue", "Shadow hue", 0...1, 0.6), P("highlightHue", "Highlight hue", 0...1, 0.1),
                P("amount", "Amount", 0...1, 0.25), P("balance", "Balance", -1...1, 0)]),
            e("vignette", "Vignette", cine, "Stylize", [P("amount", "Amount", 0...1, 0.4), P("size", "Size", 0...1, 0.6), P("softness", "Softness", 0.01...1, 0.5)]),
            e("filmGrain", "Film Grain", cine, "Stylize", [P("amount", "Amount", 0...0.5, 0.08), P("size", "Size", 1...8, 1.5, length: true)]),
            e("sharpen", "Sharpen", "AI CleanFrame", "Stylize", [P("amount", "Amount", 0...4, 0.8), P("radius", "Radius", 0.5...8, 1.2, length: true)]),
            e("pixelate", "Pixelate", cine, "Stylize", [P("size", "Block size", 1...200, 24, length: true)]),
            e("posterize", "Posterize", cine, "Stylize", [P("levels", "Levels", 2...32, 6)]),
            e("invert", "Invert", cine, "Stylize", [P("amount", "Amount", 0...1, 1)]),
        ]
    }()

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
