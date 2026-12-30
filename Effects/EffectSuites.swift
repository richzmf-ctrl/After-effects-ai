import Foundation

/// Parameter order here is the order of `p[]` in `fx_<id>` (MetalShaders).
enum EffectSuites {
    static let all: [EffectDescriptor] = deepBloom + sapphireFX + continuumFX + motionBlurPro + timeWarpPro + cinematicLooks + filmLab + analogSignal + glitchFX + twitchFX + opticalLights + transitionStudio + enhance

    private typealias P = ParameterSpec
    private static func e(_ id: String, _ title: String, _ suite: String, _ category: String, _ summary: String, needs: EffectDescriptor.Input = .nothing, _ p: [ParameterSpec]) -> EffectDescriptor {
        EffectDescriptor(id: id, title: title, suite: suite, category: category, summary: summary, parameters: p, needs: needs)
    }

    private static let deepBloom: [EffectDescriptor] = {
        let s = "ZMF Deep Bloom"
        return [
            e("deepBloom", "Deep Bloom", s, "Light", "Multi-scale bloom in linear light. Highlights brighter than white keep their energy and roll off instead of clipping.", [
                P("exposure", "Exposure", -4...4, 0), P("intensity", "Intensity", 0...4, 0.7), P("threshold", "Threshold", 0...2, 0.65), P("radius", "Radius", 0...600, 180, length: true),
                P("falloff", "Falloff", 0...1, 0.5), P("tintR", "Tint red", 0...2, 1), P("tintG", "Tint green", 0...2, 1), P("tintB", "Tint blue", 0...2, 1),
                P("quality", "Quality (levels)", 3...8, 6)]),
            e("glow", "Glow", s, "Light", "Three-scale glow with threshold and tint; faster than Deep Bloom.", [
                P("intensity", "Intensity", 0...4, 0.8), P("threshold", "Threshold", 0...1, 0.6), P("radius", "Radius", 0...300, 60, length: true), P("falloff", "Falloff", 0...1, 0.5),
                P("tintR", "Tint red", 0...2, 1), P("tintG", "Tint green", 0...2, 1), P("tintB", "Tint blue", 0...2, 1)]),
            e("edgeGlow", "Edge Glow", s, "Light", "Lights up the outlines in the picture.", [
                P("intensity", "Intensity", 0...4, 1), P("radius", "Width", 0.5...8, 1.5, length: true), P("tintR", "Red", 0...2, 0.7), P("tintG", "Green", 0...2, 0.4),
                P("tintB", "Blue", 0...2, 1.6)]),
        ]
    }()

    private static let sapphireFX: [EffectDescriptor] = {
        let s = "ZMF SapphireFX"
        return [
            e("shake", "Camera Shake", s, "Motion", "Handheld or impact shake with mirrored edges.", [
                P("amplitude", "Amplitude", 0...300, 30, length: true), P("frequency", "Frequency (Hz)", 0...30, 9), P("rotation", "Rotation", 0...20, 1), P("seed", "Seed", 0...100, 1)]),
            e("flicker", "Flicker", s, "Light", "Irregular brightness changes.", [
                P("amount", "Amount", 0...1, 0.2), P("rate", "Rate (Hz)", 0...30, 12)]),
            e("exposureFlash", "Flash", s, "Light", "Burns to white, or to black with negative amounts.", [
                P("amount", "Amount", -1...1, 0.5)]),
            e("strobe", "Strobe", s, "Light", "Regular on/off flashes of a colour. May affect people with photosensitive epilepsy.", [
                P("amount", "Amount", 0...1, 0.8), P("rate", "Rate (Hz)", 0.5...12, 4), P("duty", "On time", 0.05...0.95, 0.3), P("r", "Red", 0...1, 1), P("g", "Green", 0...1, 1),
                P("b", "Blue", 0...1, 1)]),
            e("zoomBlur", "Zoom Blur", s, "Blur", "Radial blur towards a point.", [
                P("amount", "Amount", 0...1, 0.2), P("x", "Centre X", 0...1, 0.5), P("y", "Centre Y", 0...1, 0.5)]),
            e("spinBlur", "Spin Blur", s, "Blur", "Rotational blur around the centre.", [
                P("angle", "Angle", 0...90, 10)]),
            e("lensBlur", "Lens Blur", s, "Blur", "Round out-of-focus blur whose highlights bloom into discs.", [
                P("radius", "Radius", 0...150, 24, length: true), P("highlights", "Highlights", 0...2, 0.6)]),
            e("motionStreaks", "Motion Streaks", s, "Light", "Drags highlights along a direction.", [
                P("intensity", "Intensity", 0...4, 1.2), P("threshold", "Threshold", 0...1, 0.6), P("length", "Length", 0...1200, 320, length: true), P("angle", "Angle", -180...180, 0),
                P("tintR", "Tint red", 0...2, 1), P("tintG", "Tint green", 0...2, 1), P("tintB", "Tint blue", 0...2, 1)]),
            e("starGlow", "Star Glow", s, "Light", "Star-shaped glints on highlights.", [
                P("intensity", "Intensity", 0...4, 1), P("threshold", "Threshold", 0...1, 0.7), P("length", "Length", 0...600, 140, length: true), P("points", "Lines", 2...8, 3),
                P("angle", "Angle", -180...180, 20), P("tintR", "Tint red", 0...2, 1), P("tintG", "Tint green", 0...2, 0.95), P("tintB", "Tint blue", 0...2, 0.9)]),
            e("ripple", "Ripple", s, "Distort", "Water rings spreading from a point.", [
                P("amplitude", "Amplitude", 0...200, 28, length: true), P("wavelength", "Wavelength", 10...800, 170, length: true), P("speed", "Speed", -6...6, 1.5),
                P("decay", "Fade with distance", 0...2, 0.5), P("x", "Centre X", 0...1, 0.5), P("y", "Centre Y", 0...1, 0.5)]),
            e("waveWarp", "Wave Warp", s, "Distort", "Travelling sine wave.", [
                P("amplitude", "Amplitude", 0...200, 20, length: true), P("wavelength", "Wavelength", 10...1500, 300, length: true), P("speed", "Speed", -6...6, 1),
                P("angle", "Angle", -180...180, 90)]),
            e("turbulentDisplace", "Turbulent Displace", s, "Distort", "Organic, boiling distortion.", [
                P("amount", "Amount", 0...400, 60, length: true), P("size", "Size", 10...1000, 220, length: true), P("speed", "Evolution", 0...5, 0.6),
                P("complexity", "Complexity", 1...6, 3)]),
            e("swirl", "Swirl", s, "Distort", "Twists the picture inside a circle.", [
                P("angle", "Angle", -720...720, 120), P("radius", "Radius", 0.05...1.5, 0.5), P("x", "Centre X", 0...1, 0.5), P("y", "Centre Y", 0...1, 0.5)]),
            e("vortex", "Vortex", s, "Distort", "A spinning drain that pulls the picture in.", [
                P("angle", "Twist", -1080...1080, 200), P("pull", "Pull", -1...3, 0.6), P("speed", "Speed", -10...10, 0), P("x", "Centre X", 0...1, 0.5), P("y", "Centre Y", 0...1, 0.5)]),
            e("bulge", "Bulge", s, "Distort", "Magnifies or pinches a round area.", [
                P("amount", "Amount", -2...2, 0.6), P("radius", "Radius", 0.05...1.5, 0.6), P("x", "Centre X", 0...1, 0.5), P("y", "Centre Y", 0...1, 0.5)]),
            e("lumaDisplace", "Luma Displace", s, "Distort", "Bright and dark areas slide in opposite directions.", [
                P("amount", "Amount", 0...400, 60, length: true), P("angle", "Angle", -180...180, 0)]),
            e("polar", "Polar Coordinates", s, "Distort", "Bends the picture around its centre.", [
                P("amount", "Amount", 0...1, 1)]),
            e("mirror", "Mirror", s, "Distort", "Reflects one side onto the other.", [
                P("angle", "Angle", -180...180, 0), P("offset", "Offset", -0.5...0.5, 0)]),
            e("prism", "Prism", s, "Distort", "Overlapping copies as if seen through cut glass.", [
                P("amount", "Spread", 0...0.5, 0.1), P("facets", "Copies", 3...8, 3), P("rotation", "Rotation", -180...180, 0), P("clear", "Clear centre", 0...1, 0.15)]),
            e("kaleidoscope", "Kaleidoscope", s, "Distort", "Repeats a wedge around the centre.", [
                P("segments", "Segments", 2...16, 6), P("rotation", "Rotation", -180...180, 0), P("mix", "Amount", 0...1, 1)]),
            e("motionTile", "Motion Tile", s, "Distort", "Mirrored tiling, so moves never reveal an edge.", [
                P("scale", "Zoom out", 1...8, 1), P("offsetX", "Offset X", -4...4, 0), P("offsetY", "Offset Y", -4...4, 0), P("rotation", "Rotation", -360...360, 0)]),
            e("chromaticAberration", "Chromatic Aberration", s, "Distort", "Colour fringes that grow towards the edges.", [
                P("amount", "Amount", 0...0.1, 0.01)]),
            e("rgbSplit", "RGB Separation", s, "Distort", "Slides red and blue apart.", [
                P("amount", "Amount", 0...150, 12, length: true), P("angle", "Angle", -180...180, 0)]),
            e("filmDamage", "Film Damage", s, "Stylize", "Scratches, dust, flicker, gate weave and jumping frames together.", [
                P("scratches", "Scratches", 0...1, 0.6), P("dust", "Dust", 0...1, 0.5), P("flicker", "Flicker", 0...1, 0.3), P("weave", "Gate weave", 0...30, 4, length: true),
                P("jumps", "Frame jumps", 0...1, 0.3)]),
        ]
    }()

    private static let continuumFX: [EffectDescriptor] = {
        let s = "ZMF ContinuumFX"
        return [
            e("gaussianBlur", "Soft Blur", s, "Blur", "Smooth Gaussian blur.", [
                P("radius", "Radius", 0...200, 20, length: true)]),
            e("beauty", "Beauty", s, "Retouch", "Smooths skin and keeps edges. Conventional image processing, not a face model.", [
                P("smooth", "Smoothing", 0...1, 0.6), P("radius", "Radius", 1...30, 9, length: true), P("brighten", "Brighten", 0...1, 0.15), P("skinOnly", "Skin only", 0...1, 1)]),
            e("chromaKey", "Chroma Key", s, "Keying", "Removes a green or blue screen and its colour spill.", [
                P("keyR", "Key red", 0...1, 0.1), P("keyG", "Key green", 0...1, 0.8), P("keyB", "Key blue", 0...1, 0.2), P("tolerance", "Tolerance", 0...1, 0.22),
                P("softness", "Softness", 0...1, 0.12), P("spill", "Spill removal", 0...1, 0.8)]),
            e("lumaKey", "Luma Key", s, "Keying", "Removes dark or bright parts.", [
                P("threshold", "Threshold", 0...1, 0.35), P("softness", "Softness", 0...1, 0.15), P("invert", "Remove bright parts", 0...1, 0)]),
            e("lensDistortion", "Lens Distortion", s, "Distort", "Barrel or pincushion bending.", [
                P("amount", "Amount", -1...1, 0.2)]),
            e("lightLeak", "Light Leak", s, "Light", "Soft coloured light drifting across the frame.", [
                P("intensity", "Intensity", 0...2, 0.6), P("position", "Position", -0.5...1.5, 0.2), P("hue", "Hue", 0...1, 0.07)]),
            e("dropShadow", "Drop Shadow", s, "Perspective", "Soft shadow behind text, shapes or keyed footage.", [
                P("opacity", "Opacity", 0...1, 0.6), P("distance", "Distance", 0...300, 22, length: true), P("angle", "Angle", -180...180, 60),
                P("softness", "Softness", 0...200, 24, length: true), P("r", "Red", 0...1, 0), P("g", "Green", 0...1, 0), P("b", "Blue", 0...1, 0)]),
            e("outline", "Outline", s, "Stylize", "A coloured edge around whatever is not transparent.", [
                P("width", "Width", 0...60, 8, length: true), P("r", "Red", 0...1, 1), P("g", "Green", 0...1, 1), P("b", "Blue", 0...1, 1), P("opacity", "Opacity", 0...1, 1)]),
            e("clarity", "Clarity", s, "Stylize", "Local contrast in the midtones.", [
                P("amount", "Amount", -1...2, 0.6), P("radius", "Radius", 5...150, 50, length: true)]),
            e("emboss", "Emboss", s, "Stylize", "Grey relief.", [
                P("amount", "Amount", 0...1, 1), P("angle", "Angle", -180...180, 45), P("size", "Size", 0.5...12, 2, length: true)]),
            e("halftone", "Halftone", s, "Stylize", "Printed dots.", [
                P("size", "Dot size", 4...80, 16, length: true), P("angle", "Angle", -90...90, 30), P("amount", "Amount", 0...1, 1), P("color", "Keep colour", 0...1, 1)]),
            e("cartoon", "Cartoon", s, "Stylize", "Flat tones with ink lines.", [
                P("levels", "Levels", 2...12, 5), P("ink", "Ink", 0...1, 0.8), P("lines", "Line width", 0.5...6, 1.5, length: true), P("smooth", "Smoothing", 0...8, 2.5, length: true)]),
            e("oilPaint", "Oil Paint", s, "Stylize", "Brush-like patches.", [
                P("radius", "Brush size", 1...30, 9, length: true), P("amount", "Amount", 0...1, 1)]),
            e("sketch", "Sketch", s, "Stylize", "Pencil lines and hatching on paper.", [
                P("amount", "Amount", 0...1, 1), P("lines", "Line width", 0.5...6, 1.5, length: true)]),
            e("pixelate", "Pixelate", s, "Stylize", "Square blocks.", [
                P("size", "Block size", 1...200, 24, length: true)]),
            e("hexPixelate", "Hexagon Mosaic", s, "Stylize", "Hexagonal blocks.", [
                P("size", "Block size", 2...200, 28, length: true)]),
            e("posterize", "Posterize", s, "Stylize", "Limits the number of tones.", [
                P("levels", "Levels", 2...32, 6)]),
            e("invert", "Invert", s, "Stylize", "Negative.", [
                P("amount", "Amount", 0...1, 1)]),
            e("linearWipe", "Linear Wipe", s, "Transition", "Wipes the layer away along a direction.", [
                P("progress", "Progress", 0...1, 0), P("angle", "Angle", -180...180, 0), P("softness", "Softness", 0...1, 0.08)]),
            e("radialWipe", "Clock Wipe", s, "Transition", "Wipes around the centre like a clock hand.", [
                P("progress", "Progress", 0...1, 0), P("start", "Start angle", -180...180, 0), P("softness", "Softness", 0...1, 0.03)]),
            e("irisWipe", "Iris Wipe", s, "Transition", "Closes towards a point.", [
                P("progress", "Progress", 0...1, 0), P("softness", "Softness", 0...1, 0.05), P("x", "Centre X", 0...1, 0.5), P("y", "Centre Y", 0...1, 0.5)]),
            e("blindsWipe", "Blinds", s, "Transition", "Slats that close.", [
                P("progress", "Progress", 0...1, 0), P("count", "Slats", 1...40, 10), P("angle", "Angle", -180...180, 0), P("softness", "Softness", 0...1, 0.05)]),
            e("gridWipe", "Grid Wipe", s, "Transition", "Tiles vanish at random or row by row.", [
                P("progress", "Progress", 0...1, 0), P("tiles", "Tiles", 2...40, 8), P("order", "Row by row", 0...1, 0)]),
            e("noiseDissolve", "Dissolve", s, "Transition", "Dissolves through a cloud pattern.", [
                P("progress", "Progress", 0...1, 0), P("size", "Size", 2...800, 160, length: true), P("softness", "Softness", 0...1, 0.25)]),
            e("burnDissolve", "Burn Away", s, "Transition", "Dissolves with a glowing edge.", [
                P("progress", "Progress", 0...1, 0), P("size", "Size", 10...1000, 260, length: true), P("hue", "Edge hue", 0...1, 0.05)]),
            e("lumaDissolve", "Luma Dissolve", s, "Transition", "Dark parts go first, bright parts last.", [
                P("progress", "Progress", 0...1, 0), P("softness", "Softness", 0...1, 0.25), P("invert", "Bright first", 0...1, 0)]),
            e("displaceDissolve", "Displace Dissolve", s, "Transition", "Melts away while it dissolves.", [
                P("progress", "Progress", 0...1, 0), P("amount", "Amount", 0...800, 260, length: true), P("size", "Size", 10...1000, 200, length: true)]),
        ]
    }()

    private static let motionBlurPro: [EffectDescriptor] = {
        let s = "ZMF Motion Blur Pro"
        return [
            e("vectorBlur", "Vector Motion Blur", s, "Blur", "Blurs along the motion measured in the clip. Works on video layers; other layers use their transform motion blur.", needs: .motion, [
                P("shutter", "Shutter angle", 0...720, 180), P("samples", "Samples", 4...48, 20), P("phase", "Shutter phase", -180...180, 0),
                P("limit", "Longest blur", 10...400, 160, length: true)]),
            e("directionalBlur", "Directional Blur", s, "Blur", "Blur along one direction.", [
                P("length", "Length", 0...600, 80, length: true), P("angle", "Angle", -180...180, 0)]),
        ]
    }()

    private static let timeWarpPro: [EffectDescriptor] = {
        let s = "ZMF TimeWarp Pro"
        return [
            e("motionVectors", "Motion Vectors", s, "Utility", "Shows the measured motion as colour: hue is direction, brightness is speed. Video layers only.", needs: .motion, [
                P("amount", "Amount", 0...1, 0.85), P("gain", "Gain", 0...8, 1.5)]),
        ]
    }()

    private static let cinematicLooks: [EffectDescriptor] = {
        let s = "ZMF Cinematic Looks"
        return [
            e("colorGrade", "Color Grade", s, "Color", "Exposure, contrast, tone, temperature and skin protection.", [
                P("exposure", "Exposure", -4...4, 0), P("contrast", "Contrast", -1...1, 0), P("saturation", "Saturation", -1...2, 0), P("vibrance", "Vibrance", -1...1, 0),
                P("temperature", "Temperature", -1...1, 0), P("tint", "Tint", -1...1, 0), P("highlights", "Highlights", -1...1, 0), P("shadows", "Shadows", -1...1, 0),
                P("whites", "Whites", -1...1, 0), P("blacks", "Blacks", -1...1, 0), P("hue", "Hue", -180...180, 0), P("skinProtect", "Skin protection", 0...1, 0)]),
            e("curves", "Curves", s, "Color", "Master curve with five points and three offsets per colour.", [
                P("black", "Black point", 0...1, 0), P("shadows", "Shadows", 0...1, 0.25), P("mids", "Midtones", 0...1, 0.5), P("highlights", "Highlights", 0...1, 0.75),
                P("white", "White point", 0...1, 1), P("rLow", "Red shadows", -0.25...0.25, 0), P("rMid", "Red midtones", -0.25...0.25, 0), P("rHigh", "Red highlights", -0.25...0.25, 0),
                P("gLow", "Green shadows", -0.25...0.25, 0), P("gMid", "Green midtones", -0.25...0.25, 0), P("gHigh", "Green highlights", -0.25...0.25, 0),
                P("bLow", "Blue shadows", -0.25...0.25, 0), P("bMid", "Blue midtones", -0.25...0.25, 0), P("bHigh", "Blue highlights", -0.25...0.25, 0)]),
            e("colorWheels", "Color Wheels", s, "Color", "Lift, gamma and gain per colour.", [
                P("liftR", "Lift red", -0.5...0.5, 0), P("liftG", "Lift green", -0.5...0.5, 0), P("liftB", "Lift blue", -0.5...0.5, 0), P("gammaR", "Gamma red", 0.2...3, 1),
                P("gammaG", "Gamma green", 0.2...3, 1), P("gammaB", "Gamma blue", 0.2...3, 1), P("gainR", "Gain red", 0...3, 1), P("gainG", "Gain green", 0...3, 1),
                P("gainB", "Gain blue", 0...3, 1)]),
            e("hslSelective", "HSL Selective", s, "Color", "Changes one range of colours only.", [
                P("hue", "Target hue", 0...1, 0.6), P("range", "Range", 0...0.5, 0.07), P("softness", "Softness", 0...0.5, 0.06), P("shift", "Hue shift", -180...180, 0),
                P("saturation", "Saturation", -1...2, 0.4), P("lightness", "Lightness", -1...1, 0)]),
            e("skinTone", "Skin Tone", s, "Color", "Evens and adjusts skin colours. Finds skin by hue, not by recognising faces.", [
                P("warmth", "Warmth", -1...1, 0.1), P("saturation", "Saturation", -1...1, 0), P("brightness", "Brightness", -1...1, 0.1), P("even", "Even out", 0...1, 0.4)]),
            e("lut", "LUT", s, "Color", "Applies a .cube lookup table that you import.", needs: .lut, [
                P("intensity", "Intensity", 0...1, 1)]),
            e("splitTone", "Split Tone", s, "Color", "Different tints for shadows and highlights.", [
                P("shadowHue", "Shadow hue", 0...1, 0.6), P("highlightHue", "Highlight hue", 0...1, 0.1), P("amount", "Amount", 0...1, 0.25), P("balance", "Balance", -1...1, 0)]),
            e("tealOrange", "Teal & Orange", s, "Color", "Cool shadows, warm skin.", [
                P("amount", "Amount", 0...2, 0.8), P("balance", "Balance", -1...1, 0)]),
            e("bleachBypass", "Bleach Bypass", s, "Color", "Silvery, hard contrast.", [
                P("amount", "Amount", 0...1, 0.6)]),
            e("blackAndWhite", "Black & White", s, "Color", "Monochrome with adjustable colour response.", [
                P("amount", "Amount", 0...1, 1), P("red", "Red response", 0...2, 0.6), P("green", "Green response", 0...2, 0.8), P("blue", "Blue response", 0...2, 0.3)]),
            e("duotone", "Duotone", s, "Color", "Two colours for dark and light.", [
                P("amount", "Amount", 0...1, 1), P("darkR", "Dark red", 0...1, 0.13), P("darkG", "Dark green", 0...1, 0.05), P("darkB", "Dark blue", 0...1, 0.35),
                P("lightR", "Light red", 0...1, 1), P("lightG", "Light green", 0...1, 0.75), P("lightB", "Light blue", 0...1, 0.55)]),
            e("gradientMap", "Gradient Map", s, "Color", "Three colours for shadows, midtones and highlights.", [
                P("amount", "Amount", 0...1, 0.8), P("lowR", "Shadow red", 0...1, 0.05), P("lowG", "Shadow green", 0...1, 0.03), P("lowB", "Shadow blue", 0...1, 0.2),
                P("midR", "Midtone red", 0...1, 0.75), P("midG", "Midtone green", 0...1, 0.2), P("midB", "Midtone blue", 0...1, 0.45), P("highR", "Highlight red", 0...1, 1),
                P("highG", "Highlight green", 0...1, 0.9), P("highB", "Highlight blue", 0...1, 0.65)]),
            e("channelMixer", "Channel Mixer", s, "Color", "Builds each colour channel from the others.", [
                P("rR", "Red from red", -2...2, 1), P("rG", "Red from green", -2...2, 0), P("rB", "Red from blue", -2...2, 0), P("gR", "Green from red", -2...2, 0),
                P("gG", "Green from green", -2...2, 1), P("gB", "Green from blue", -2...2, 0), P("bR", "Blue from red", -2...2, 0), P("bG", "Blue from green", -2...2, 0),
                P("bB", "Blue from blue", -2...2, 1)]),
            e("colorMatch", "Color Match", s, "Color", "Gain and offset per colour, set by brightness matching and EditDNA.", [
                P("gainR", "Gain red", 0...4, 1), P("gainG", "Gain green", 0...4, 1), P("gainB", "Gain blue", 0...4, 1), P("offsetR", "Offset red", -1...1, 0),
                P("offsetG", "Offset green", -1...1, 0), P("offsetB", "Offset blue", -1...1, 0), P("saturation", "Saturation", 0...3, 1), P("amount", "Amount", 0...1, 1)]),
            e("vignette", "Vignette", s, "Stylize", "Darkens the corners.", [
                P("amount", "Amount", 0...1, 0.4), P("size", "Size", 0...1, 0.6), P("softness", "Softness", 0.01...1, 0.5)]),
        ]
    }()

    private static let filmLab: [EffectDescriptor] = {
        let s = "ZMF Film Lab"
        return [
            e("filmStock", "Film Response", s, "Color", "Eight original film-like colour responses: 0 daylight, 1 golden portrait, 2 tungsten night, 3 green negative, 4 faded seventies, 5 punchy slide, 6 pale documentary, 7 silver black and white.", [
                P("profile", "Profile", 0...7, 1), P("amount", "Amount", 0...1, 1), P("fade", "Extra fade", 0...0.4, 0)]),
            e("halation", "Halation", s, "Light", "Red-orange glow around highlights, as light scatters inside film.", [
                P("intensity", "Intensity", 0...2, 0.6), P("radius", "Radius", 0...200, 45, length: true), P("threshold", "Threshold", 0...1, 0.45), P("hue", "Hue", 0...1, 0.03)]),
            e("filmGrain", "Film Grain", s, "Stylize", "Animated grain, stronger in the shadows.", [
                P("amount", "Amount", 0...0.5, 0.08), P("size", "Size", 1...8, 1.5, length: true)]),
            e("filmScratches", "Film Scratches", s, "Stylize", "Vertical scratches that wander.", [
                P("amount", "Amount", 0...1, 0.6), P("count", "Count", 1...24, 6), P("speed", "Speed", 0...3, 1)]),
            e("filmDust", "Dust & Hair", s, "Stylize", "Specks that change every frame.", [
                P("amount", "Amount", 0...1, 0.5), P("size", "Size", 0.3...4, 1)]),
            e("gateWeave", "Gate Weave", s, "Motion", "The slight wandering of film in a projector.", [
                P("amount", "Amount", 0...40, 5, length: true), P("speed", "Speed", 0...3, 1)]),
            e("filmBurn", "Film Burn", s, "Light", "Glowing burns creeping in from the edges.", [
                P("intensity", "Intensity", 0...2, 1), P("speed", "Speed", 0...3, 0.6), P("hue", "Hue", 0...1, 0.05)]),
        ]
    }()

    private static let analogSignal: [EffectDescriptor] = {
        let s = "ZMF Analog Signal"
        return [
            e("vhs", "VHS", s, "Stylize", "Soft picture, late colour, jitter, tracking bar and head-switching noise.", [
                P("tracking", "Tracking", 0...1, 0.5), P("bleed", "Colour bleed", 0...3, 1), P("jitter", "Jitter", 0...3, 1), P("noise", "Noise", 0...1, 0.25),
                P("amount", "Amount", 0...1, 1)]),
            e("crt", "CRT Screen", s, "Stylize", "Curved glass, scan lines and a phosphor mask.", [
                P("curve", "Curvature", 0...1, 0.35), P("lines", "Scan lines", 0...1, 0.5), P("mask", "Phosphor mask", 0...1, 0.35), P("glow", "Glow", 0...1, 0.4),
                P("pitch", "Line pitch", 2...24, 7, length: true)]),
            e("scanLines", "Scan Lines", s, "Stylize", "Moving horizontal lines.", [
                P("amount", "Amount", 0...1, 0.35), P("pitch", "Pitch", 2...60, 8, length: true), P("speed", "Speed", -10...10, 1)]),
            e("analogNoise", "Analog Noise", s, "Stylize", "Streaky television noise.", [
                P("amount", "Amount", 0...1, 0.25), P("size", "Size", 1...12, 2, length: true), P("color", "Colour", 0...1, 0.4)]),
            e("analogInterference", "Interference", s, "Distort", "Wavy bands from another signal.", [
                P("amount", "Amount", 0...1, 0.5), P("speed", "Speed", 0...5, 1), P("bands", "Bands", 0.5...12, 3)]),
            e("trackingDistortion", "Tracking Error", s, "Distort", "A torn band that rolls through the picture.", [
                P("amount", "Amount", 0...1, 0.6), P("speed", "Speed", -3...3, 1), P("height", "Height", 0.02...0.6, 0.18)]),
            e("tapeDamage", "Tape Damage", s, "Stylize", "Creases and dropouts.", [
                P("amount", "Amount", 0...1, 0.5), P("rate", "Rate (Hz)", 1...30, 10)]),
            e("signalLoss", "Signal Loss", s, "Distort", "The picture rolls and drops into static.", [
                P("amount", "How often", 0...1, 0.4), P("rate", "Rate (Hz)", 1...24, 8)]),
            e("oldTV", "Old Television", s, "Stylize", "Rolling picture, ghosting, static and faded colour.", [
                P("roll", "Vertical roll", 0...1, 0.6), P("ghost", "Ghosting", 0...1, 0.5), P("noise", "Static", 0...1, 0.3), P("mono", "Black and white", 0...1, 0.7)]),
            e("rgbDisplacement", "RGB Displacement", s, "Distort", "Colour lines slip sideways independently.", [
                P("amount", "Amount", 0...300, 40, length: true), P("height", "Line height", 1...80, 8, length: true), P("rate", "Rate (Hz)", 1...30, 15)]),
            e("camcorder", "Camcorder Overlay", s, "Stylize", "Recording light, running timecode, battery and frame corners.", [
                P("opacity", "Opacity", 0...1, 0.9), P("size", "Size", 0.4...2, 1)]),
        ]
    }()

    private static let glitchFX: [EffectDescriptor] = {
        let s = "ZMF GlitchFX"
        return [
            e("glitch", "Digital Glitch", s, "Glitch", "Torn rows with colour separation.", [
                P("amount", "Amount", 0...1, 0.4), P("blockSize", "Block size", 4...200, 40, length: true), P("rate", "Rate (Hz)", 0...30, 12)]),
            e("digitalTear", "Digital Tearing", s, "Glitch", "Horizontal strips jump sideways.", [
                P("amount", "Amount", 0...1, 0.3), P("count", "Strips", 1...24, 8), P("rate", "Rate (Hz)", 1...30, 12)]),
            e("pixelDisplacement", "Pixel Displacement", s, "Glitch", "Square blocks land in the wrong place.", [
                P("amount", "Amount", 0...1, 0.4), P("size", "Block size", 4...300, 60, length: true), P("rate", "Rate (Hz)", 1...30, 10)]),
            e("channelShift", "Channel Shift", s, "Glitch", "Moves each colour channel on its own.", [
                P("rX", "Red X", -200...200, 14, length: true), P("rY", "Red Y", -200...200, 0, length: true), P("gX", "Green X", -200...200, 0, length: true),
                P("gY", "Green Y", -200...200, 0, length: true), P("bX", "Blue X", -200...200, -14, length: true), P("bY", "Blue Y", -200...200, 4, length: true)]),
            e("pixelStretch", "Pixel Stretch", s, "Glitch", "Drags bright pixels into streaks.", [
                P("length", "Length", 0...800, 180, length: true), P("threshold", "Threshold", 0...1, 0.45), P("angle", "Angle", -180...180, 90)]),
            e("glitchBars", "Glitch Bars", s, "Glitch", "Blocks of false colour.", [
                P("amount", "Amount", 0...1, 0.5), P("size", "Size", 0.2...3, 1), P("rate", "Rate (Hz)", 1...30, 12)]),
        ]
    }()

    private static let twitchFX: [EffectDescriptor] = {
        let s = "ZMF TwitchFX"
        return [
            e("twitchZoom", "Twitch Zoom", s, "Motion", "Random zoom jolts that settle.", [
                P("amount", "Amount", 0...1, 0.18), P("rate", "Rate (Hz)", 0.5...20, 4), P("seed", "Seed", 0...100, 1), P("chance", "How often", 0...1, 0.7)]),
            e("twitchSlide", "Twitch Slide", s, "Motion", "Random slides that settle.", [
                P("amount", "Amount", 0...800, 120, length: true), P("rate", "Rate (Hz)", 0.5...20, 4), P("seed", "Seed", 0...100, 1), P("chance", "How often", 0...1, 0.7)]),
            e("twitchRotate", "Twitch Rotate", s, "Motion", "Random tilts that settle.", [
                P("amount", "Amount", 0...45, 6), P("rate", "Rate (Hz)", 0.5...20, 4), P("seed", "Seed", 0...100, 1), P("chance", "How often", 0...1, 0.7)]),
            e("twitchBlur", "Twitch Blur", s, "Blur", "Random sideways blur bursts.", [
                P("amount", "Amount", 0...600, 120, length: true), P("rate", "Rate (Hz)", 0.5...20, 4), P("seed", "Seed", 0...100, 1), P("chance", "How often", 0...1, 0.7)]),
            e("exposurePulse", "Exposure Pulse", s, "Light", "Rhythmic brightness hits; set the rate from the tempo.", [
                P("amount", "Amount (stops)", -4...4, 1), P("rate", "Rate (Hz)", 0.1...12, 2), P("decay", "Decay", 0.5...20, 5), P("phase", "Phase", 0...1, 0)]),
        ]
    }()

    private static let opticalLights: [EffectDescriptor] = {
        let s = "ZMF Optical Lights"
        return [
            e("opticalFlare", "Optical Flare", s, "Light", "Core, starburst, halo ring, anamorphic streak and lens ghosts in your colour. Animate X and Y to move the source.", [
                P("intensity", "Intensity", 0...3, 1), P("x", "Light X", -0.5...1.5, 0.3), P("y", "Light Y", -0.5...1.5, 0.28), P("size", "Size", 0.1...3, 1),
                P("streak", "Streak", 0...2, 0.6), P("ghosts", "Ghosts", 0...2, 0.7), P("halo", "Halo", 0...2, 0.6), P("tintR", "Tint red", 0...2, 1), P("tintG", "Tint green", 0...2, 0.85),
                P("tintB", "Tint blue", 0...2, 0.65), P("flicker", "Flicker", 0...1, 0.1)]),
            e("lensFlare", "Simple Flare", s, "Light", "Lightweight flare with streak and ghosts.", [
                P("intensity", "Intensity", 0...3, 1), P("x", "Light X", 0...1, 0.3), P("y", "Light Y", 0...1, 0.3), P("streak", "Anamorphic streak", 0...2, 0.8),
                P("ghosts", "Ghosts", 0...2, 0.6)]),
            e("anamorphicFlare", "Anamorphic Streaks", s, "Light", "Horizontal streaks on the picture’s own highlights.", [
                P("intensity", "Intensity", 0...4, 1.2), P("threshold", "Threshold", 0...1, 0.72), P("length", "Length", 0...1600, 600, length: true), P("tintR", "Tint red", 0...2, 0.45),
                P("tintG", "Tint green", 0...2, 0.7), P("tintB", "Tint blue", 0...2, 1.6)]),
            e("lightRays", "Light Rays", s, "Light", "Rays that stream from the picture’s highlights.", [
                P("intensity", "Intensity", 0...4, 1), P("length", "Length", 0...1, 0.6), P("threshold", "Threshold", 0...1, 0.5), P("x", "Source X", -0.5...1.5, 0.5),
                P("y", "Source Y", -0.5...1.5, 0.1), P("tintR", "Tint red", 0...2, 1), P("tintG", "Tint green", 0...2, 0.92), P("tintB", "Tint blue", 0...2, 0.8)]),
            e("volumetricBeams", "Volumetric Beams", s, "Light", "Drifting beams of light from a point. Drawn, not calculated from depth.", [
                P("intensity", "Intensity", 0...3, 0.8), P("x", "Source X", -0.5...1.5, 0.2), P("y", "Source Y", -0.5...1.5, -0.05), P("density", "Beams", 1...30, 9),
                P("speed", "Speed", 0...2, 0.25), P("tintR", "Tint red", 0...2, 1), P("tintG", "Tint green", 0...2, 0.93), P("tintB", "Tint blue", 0...2, 0.8)]),
            e("lightBurst", "Light Burst", s, "Light", "A round burst with rotating rays.", [
                P("intensity", "Intensity", 0...3, 1), P("x", "X", -0.5...1.5, 0.5), P("y", "Y", -0.5...1.5, 0.5), P("size", "Size", 0.05...3, 0.7), P("rays", "Rays", 2...40, 12),
                P("spin", "Spin", -3...3, 0.2), P("tintR", "Tint red", 0...2, 1), P("tintG", "Tint green", 0...2, 0.85), P("tintB", "Tint blue", 0...2, 0.6)]),
            e("energyBeam", "Energy Beam", s, "Light", "A crackling beam between two points.", [
                P("intensity", "Intensity", 0...3, 1), P("x1", "Start X", -0.5...1.5, 0.05), P("y1", "Start Y", -0.5...1.5, 0.55), P("x2", "End X", -0.5...1.5, 0.95),
                P("y2", "End Y", -0.5...1.5, 0.4), P("width", "Width", 1...80, 9, length: true), P("crackle", "Crackle", 0...4, 1), P("tintR", "Tint red", 0...2, 0.4),
                P("tintG", "Tint green", 0...2, 0.7), P("tintB", "Tint blue", 0...2, 1.8)]),
        ]
    }()

    private static let transitionStudio: [EffectDescriptor] = {
        let s = "ZMF Transition Studio", t = "Transition"
        func progress() -> ParameterSpec { P("progress", "Progress", 0...1, 0) }
        return [
            e("frameCrop", "Crop to Frame", s, "Perspective", "Cuts a clip to the visible frame before its other effects, so wipes, tiles and 3D turns line up with the edges of the picture. Can add bars at the sides or at top and bottom.", [
                P("toFrame", "Crop to frame", 0...1, 1), P("sides", "Side bars", 0...0.5, 0.12), P("ends", "Top and bottom bars", 0...0.5, 0), P("softness", "Softness", 0...1, 0), P("fill", "Black bars", 0...1, 1)]),
            e("slantedPanel", "Slanted Panel", s, "Perspective", "Shows a slanted strip of the layer with bright edges, for split screens.", [
                P("width", "Width", 0...1, 0.5), P("angle", "Slant", -90...90, 12), P("position", "Position", -2...2, 0), P("line", "Edge line", 0...40, 6, length: true), P("shine", "Edge brightness", 0...1, 0.9)]),
            e("liquidWipe", "Liquid Reveal", s, t, "Drops of ink grow and merge until they fill the frame.", [
                progress(), P("size", "Drop size", 40...1200, 420, length: true), P("softness", "Edge softness", 0...1, 0.05), P("sheen", "Edge light", 0...1, 0.7)]),
            e("shapeWipe", "Shape Wipe", s, t, "Closes to a star, heart, hexagon or diamond.", [
                progress(), P("shape", "Shape (0 star, 1 heart, 2 hexagon, 3 diamond)", 0...3, 0), P("turn", "Turn", -360...360, 60), P("softness", "Softness", 0...1, 0.02)]),
            e("lightWipe", "Light Sweep", s, t, "A bar of light passes and takes the picture with it.", [
                progress(), P("angle", "Angle", -180...180, 0), P("width", "Glow width", 0...0.5, 0.09), P("glow", "Glow", 0...2, 1), P("hue", "Hue", 0...1, 0.08)]),
            e("panelSlide", "Sliding Strips", s, t, "Strips slide away in alternating directions.", [
                progress(), P("count", "Strips", 1...24, 6), P("angle", "Angle", -180...180, 90), P("stagger", "One after another", 0...3, 0.8)]),
            e("paperRip", "Paper Tear", s, t, "The picture tears in two; the halves drift apart.", [
                progress(), P("angle", "Angle", -180...180, 70), P("roughness", "Roughness", 0...1, 0.35), P("edge", "Paper edge", 0...120, 26, length: true)]),
            e("pageCurl", "Page Curl", s, t, "The layer rolls up like a page.", [
                progress(), P("angle", "Angle", -180...180, 25), P("radius", "Roll size", 0.02...0.6, 0.2)]),
            e("doorSwing", "Swinging Doors", s, t, "Two halves swing open in 3D.", [
                progress(), P("vertical", "Top and bottom", 0...1, 0), P("depth", "Lens distance", 0.6...6, 1.4)]),
            e("tileTurn", "Turning Tiles", s, t, "Tiles or strips turn in 3D, one after another.", [
                progress(), P("columns", "Columns", 1...24, 5), P("rows", "Rows", 1...24, 8), P("order", "Order", -180...180, 45), P("arrives", "Second half of the turn", 0...1, 0)]),
            e("shatter", "Shatter", s, t, "Breaks like glass; the pieces fly towards the viewer.", [
                progress(), P("pieces", "Pieces across", 2...9, 6), P("force", "Force", 0...4, 1.2), P("spin", "Spin", 0...720, 160), P("x", "Impact X", 0...1, 0.5), P("y", "Impact Y", 0...1, 0.45)]),
            e("tunnel", "Tunnel", s, "Distort", "Opens the picture into a rushing tunnel lined with itself.", [
                P("amount", "Amount", 0...1, 0.8), P("speed", "Speed", -6...6, 1.5), P("twist", "Twist", -4...4, 1)]),
        ]
    }()

    private static let enhance: [EffectDescriptor] = {
        let s = "ZMF Enhance"
        return [
            e("denoise", "Denoise", s, "Enhance", "Edge-preserving noise reduction. Conventional image processing, not AI.", [
                P("amount", "Amount", 0...1, 0.4), P("radius", "Radius", 1...12, 3, length: true), P("detail", "Keep detail", 0...1, 0.3)]),
            e("temporalDenoise", "Video Denoise", s, "Enhance", "Averages the still parts of neighbouring frames. Video layers only; conventional image processing, not AI.", needs: .neighbours, [
                P("amount", "Amount", 0...1, 0.8), P("ghosting", "Ghost protection", 0...1, 0.5)]),
            e("sharpen", "Sharpen", s, "Enhance", "Unsharp mask, limited so edges don’t ring.", [
                P("amount", "Amount", 0...4, 0.8), P("radius", "Radius", 0.5...8, 1.2, length: true)]),
            e("deblock", "Compression Cleanup", s, "Enhance", "Softens 8×8 blocks and mosquito noise from low bitrates. Conventional image processing, not AI.", [
                P("amount", "Amount", 0...1, 0.6), P("block", "Block size", 4...32, 8, length: true)]),
            e("edgeUpscale", "Edge Upscale", s, "Enhance", "Doubles the working resolution along edges, for small clips shown large. Conventional image processing, not AI.", [
                P("sharpness", "Sharpness", 0...1, 0.5)]),
        ]
    }()
}
