import Foundation

/// Root document. All composition-side times are in frames of the owning
/// composition; all source-media times are in seconds.
public struct Project: Codable, Equatable, Sendable, Identifiable {
    public static let currentSchemaVersion = 2

    public var schemaVersion = Project.currentSchemaVersion
    public var id = UUID()
    public var name: String
    public var created: Date
    public var modified: Date
    public var compositions: [Composition]
    public var mainCompositionID: UUID
    public var assets: [MediaAsset] = []
    /// Asset holding the reference edit, when this project came from one.
    public var referenceAssetID: UUID?
    public var blueprint: ReferenceBlueprint?
    /// Beats and events of analysed music, by asset id.
    public var audioAnalysis: [String: AudioBlueprint] = [:]

    public init(name: String, composition: Composition, date: Date = Date()) {
        self.name = name
        created = date
        modified = date
        compositions = [composition]
        mainCompositionID = composition.id
    }

    public var main: Composition {
        get { compositions.first { $0.id == mainCompositionID } ?? compositions[0] }
        set {
            if let i = compositions.firstIndex(where: { $0.id == mainCompositionID }) { compositions[i] = newValue }
        }
    }

    public func asset(_ id: UUID?) -> MediaAsset? { id.flatMap { id in assets.first { $0.id == id } } }
    public func composition(_ id: UUID) -> Composition? { compositions.first { $0.id == id } }
}

public enum MediaKind: String, Codable, Sendable, CaseIterable { case video, image, audio, model }

public struct MediaAsset: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var name: String
    public var kind: MediaKind
    /// File name inside the project's `media` folder. Originals are copied in
    /// and never modified.
    public var fileName: String
    public var duration: Double
    public var width: Int
    public var height: Int
    public var frameRate: Double
    public var hasAudio: Bool
    /// Visual samples used by media matching. Empty until analysed.
    public var descriptors: [ShotDescriptor] = []

    public init(name: String, kind: MediaKind, fileName: String, duration: Double = 0, width: Int = 0,
                height: Int = 0, frameRate: Double = 0, hasAudio: Bool = false) {
        self.name = name
        self.kind = kind
        self.fileName = fileName
        self.duration = duration
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.hasAudio = hasAudio
    }
}

public struct RGBA: Codable, Equatable, Sendable, Hashable {
    public var r, g, b, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    public static let black = RGBA(0, 0, 0)
    public static let white = RGBA(1, 1, 1)
    public static let purple = RGBA(0.55, 0.36, 0.96)
}

public struct Marker: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case user, beat, drop, cut }
    public var id = UUID()
    public var frame: Int
    public var label: String
    public var kind: Kind
    public init(frame: Int, label: String = "", kind: Kind = .user) { self.frame = frame; self.label = label; self.kind = kind }
}

public struct Composition: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var name: String
    public var width: Int
    public var height: Int
    public var frameRate: Double
    public var durationFrames: Int
    public var background: RGBA = .black
    /// Bottom-most layer first: drawing order.
    public var layers: [Layer] = []
    public var markers: [Marker] = []
    /// Loudness per frame, 0…1, measured from the soundtrack. Expressions read
    /// these as `audio` and `bass`; particles can react to them.
    public var audioLevels: [Float]?
    public var bassLevels: [Float]?

    public init(name: String, width: Int = 1080, height: Int = 1920, frameRate: Double = 30, durationFrames: Int = 300) {
        self.name = name
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.durationFrames = durationFrames
    }

    public var duration: Double { Double(durationFrames) / frameRate }
    public func seconds(_ frame: Double) -> Double { frame / frameRate }
    public func frame(_ seconds: Double) -> Int { Int((seconds * frameRate).rounded()) }
    public func index(of layerID: UUID) -> Int? { layers.firstIndex { $0.id == layerID } }
    public func layer(_ id: UUID?) -> Layer? { id.flatMap { id in layers.first { $0.id == id } } }
}

public struct TextSpec: Codable, Equatable, Sendable, Hashable {
    public var string: String
    public var fontName = "HelveticaNeue-Bold"
    public var size = 96.0
    public var color = RGBA.white
    public var strokeColor = RGBA.black
    public var strokeWidth = 0.0
    /// Extra space between characters, thousandths of the font size.
    public var tracking = 0.0
    /// Multiple of the font's natural line height.
    public var lineSpacing = 1.0
    public var alignment = Alignment.center
    /// Per-character, word or line animation.
    public var animator: TextAnimator?
    /// Depth of real 3D text in pixels; 0 is flat.
    public var extrusion = 0.0
    public enum Alignment: String, Codable, Sendable, CaseIterable { case left, center, right }
    public init(_ string: String) { self.string = string }
}

/// A camera's pose is its layer transform: position is an offset from the
/// default viewpoint (where the z = 0 plane fills the frame 1:1) and scale is zoom.
public struct CameraSpec: Codable, Equatable, Sendable, Hashable {
    /// Vertical field of view in degrees.
    public var fieldOfView = 39.6
    public var depthOfField = false
    /// Pixels in front of (−) or behind (+) the z = 0 plane.
    public var focus = 0.0
    /// Blur in pixels for a layer 1000 px away from the focus plane.
    public var aperture = 20.0
    public init() {}
}

public struct LightSpec: Codable, Equatable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case ambient, point }
    public var kind: Kind
    public var color = RGBA.white
    /// 1 = full strength.
    public var intensity = 1.0
    /// Distance in pixels at which a point light has faded to half; 0 never fades.
    public var falloff = 0.0
    public init(_ kind: Kind) { self.kind = kind }
}

public struct ShapeSpec: Codable, Equatable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case rectangle, ellipse, triangle, star }
    public var kind: Kind
    public var width = 400.0
    public var height = 400.0
    public var cornerRadius = 0.0
    public var fill = RGBA.purple
    public init(_ kind: Kind) { self.kind = kind }
}

public enum LayerContent: Codable, Equatable, Sendable {
    case video(assetID: UUID)
    case image(assetID: UUID)
    case audio(assetID: UUID)
    case text(TextSpec)
    case shape(ShapeSpec)
    case solid(RGBA)
    case null
    case adjustment
    case composition(id: UUID)
    /// A reference clip slot with no footage yet. Renders as a labelled card.
    case placeholder(label: String)
    case particles(ParticleSpec)
    case camera(CameraSpec)
    case light(LightSpec)
    /// USDZ, OBJ or similar, drawn by SceneKit.
    case model(assetID: UUID)

    public var assetID: UUID? {
        switch self {
        case .video(let id), .image(let id), .audio(let id), .model(let id): return id
        default: return nil
        }
    }
    /// Drawn as a solid 3D object rather than a flat picture.
    public var isObject: Bool {
        switch self {
        case .model: return true
        case .text(let t): return t.extrusion > 0
        default: return false
        }
    }
    public var isTimeBased: Bool {
        switch self {
        case .video, .audio, .composition: return true
        default: return false
        }
    }
}

public enum BlendMode: String, Codable, Sendable, CaseIterable {
    // Order matches the switch in Shaders.metal.
    case normal, add, screen, multiply, overlay, softLight, hardLight, difference, darken, lighten, colorDodge, colorBurn
    case exclusion, subtract, divide, linearBurn, linearLight, vividLight, pinLight, hue, saturation, color, luminosity
    public var shaderIndex: Int { BlendMode.allCases.firstIndex(of: self)! }
}

public enum MatteMode: String, Codable, Sendable, CaseIterable { case alpha, alphaInverted, luma, lumaInverted }

public struct TrackMatte: Codable, Equatable, Sendable {
    public var layerID: UUID
    public var mode: MatteMode
    public init(layerID: UUID, mode: MatteMode) { self.layerID = layerID; self.mode = mode }
}

/// Geometry is normalised to the layer (0…1).
public struct Mask: Codable, Equatable, Sendable, Identifiable {
    public enum Shape: String, Codable, Sendable, CaseIterable { case rectangle, ellipse, path }
    /// How this mask combines with the ones above it in the list.
    public enum Mode: String, Codable, Sendable, CaseIterable { case add, subtract, intersect }
    public enum Property: String, Codable, Sendable, CaseIterable {
        case centerX, centerY, width, height, feather, expansion, opacity
        public var title: String {
            switch self {
            case .centerX: "Centre X"
            case .centerY: "Centre Y"
            case .width: "Width"
            case .height: "Height"
            case .feather: "Feather"
            case .expansion: "Expansion"
            case .opacity: "Opacity"
            }
        }
        public var range: ClosedRange<Double> {
            switch self { case .width, .height: 0...2; case .expansion: -0.5...0.5; default: 0...1 }
        }
    }
    public var id = UUID()
    public var shape: Shape
    public var mode = Mode.add
    public var centerX = AnimatedValue(0.5), centerY = AnimatedValue(0.5), width = AnimatedValue(0.6), height = AnimatedValue(0.6)
    public var feather = AnimatedValue(0.05), expansion = AnimatedValue(0), opacity = AnimatedValue(1)
    public var inverted = false
    /// Outline of a drawn mask as x, y pairs around (0.5, 0.5) at 100% size.
    public var points: [Double] = []
    public init(shape: Shape) { self.shape = shape }

    /// A closed outline drawn by hand, thinned to at most `limit` corners.
    public init(path raw: [(x: Double, y: Double)], limit: Int = 48) {
        shape = .path
        let step = max(1, Int((Double(raw.count) / Double(limit)).rounded(.up)))
        points = stride(from: 0, to: raw.count, by: step).flatMap { [raw[$0].x, raw[$0].y] }
        // Size is a multiplier of the drawn outline.
        width = AnimatedValue(1); height = AnimatedValue(1); feather = AnimatedValue(0.01)
    }

    public subscript(_ p: Property) -> AnimatedValue {
        get {
            switch p { case .centerX: centerX; case .centerY: centerY; case .width: width; case .height: height; case .feather: feather; case .expansion: expansion; case .opacity: opacity }
        }
        set {
            switch p { case .centerX: centerX = newValue; case .centerY: centerY = newValue; case .width: width = newValue; case .height: height = newValue; case .feather: feather = newValue; case .expansion: expansion = newValue; case .opacity: opacity = newValue }
        }
    }
}

public enum FrameInterpolationMode: String, Codable, Sendable, CaseIterable {
    case nearest, blend, opticalFlow
    public var title: String {
        switch self {
        case .nearest: "Nearest frame"
        case .blend: "Frame blending"
        case .opticalFlow: "MotionFlow (optical flow)"
        }
    }
}

public struct Effect: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    /// Key into `EffectCatalog`.
    public var type: String
    public var enabled = true
    public var parameters: [String: AnimatedValue]
    /// 0…1 when produced by reference analysis.
    public var confidence: Double?
    /// File in the project's media folder, for effects that need one (LUTs).
    public var resource: String?

    public init(type: String, parameters: [String: AnimatedValue] = [:], confidence: Double? = nil) {
        self.type = type
        self.parameters = parameters
        self.confidence = confidence
    }

    public init(_ type: String, _ values: [String: Double], confidence: Double? = nil) {
        self.init(type: type, parameters: values.mapValues { AnimatedValue($0) }, confidence: confidence)
    }
}

public enum TransformProperty: String, Codable, Sendable, CaseIterable, Hashable {
    case anchorX, anchorY, positionX, positionY, scale, scaleX, scaleY, rotation, opacity
    case skewX, skewY, positionZ, rotationX, rotationY

    /// Only meaningful on 3D layers, cameras and lights.
    public var is3D: Bool { self == .positionZ || self == .rotationX || self == .rotationY }

    public var title: String {
        switch self {
        case .anchorX: "Anchor X"
        case .anchorY: "Anchor Y"
        case .positionX: "Position X"
        case .positionY: "Position Y"
        case .scale: "Scale"
        case .scaleX: "Stretch X"
        case .scaleY: "Stretch Y"
        case .rotation: "Rotation"
        case .opacity: "Opacity"
        case .skewX: "Skew X"
        case .skewY: "Skew Y"
        case .positionZ: "Position Z"
        case .rotationX: "Rotation X"
        case .rotationY: "Rotation Y"
        }
    }
    public var unit: String {
        switch self {
        case .scale, .scaleX, .scaleY, .opacity: "%"
        case .rotation, .rotationX, .rotationY, .skewX, .skewY: "°"
        default: "px"
        }
    }
}

/// Position is an offset from the composition centre and anchor an offset from
/// the layer centre, so a default transform centres any layer in any comp.
public struct Transform: Codable, Equatable, Sendable {
    public var anchorX = AnimatedValue(0), anchorY = AnimatedValue(0)
    public var positionX = AnimatedValue(0), positionY = AnimatedValue(0)
    public var scale = AnimatedValue(100), scaleX = AnimatedValue(100), scaleY = AnimatedValue(100)
    public var rotation = AnimatedValue(0)
    public var opacity = AnimatedValue(100)
    public var skewX = AnimatedValue(0), skewY = AnimatedValue(0)
    /// Positive is away from the viewer.
    public var positionZ = AnimatedValue(0)
    public var rotationX = AnimatedValue(0), rotationY = AnimatedValue(0)
    public init() {}

    public subscript(_ p: TransformProperty) -> AnimatedValue {
        get {
            switch p {
            case .anchorX: anchorX
            case .anchorY: anchorY
            case .positionX: positionX
            case .positionY: positionY
            case .scale: scale
            case .scaleX: scaleX
            case .scaleY: scaleY
            case .rotation: rotation
            case .opacity: opacity
            case .skewX: skewX
            case .skewY: skewY
            case .positionZ: positionZ
            case .rotationX: rotationX
            case .rotationY: rotationY
            }
        }
        set {
            switch p {
            case .anchorX: anchorX = newValue
            case .anchorY: anchorY = newValue
            case .positionX: positionX = newValue
            case .positionY: positionY = newValue
            case .scale: scale = newValue
            case .scaleX: scaleX = newValue
            case .scaleY: scaleY = newValue
            case .rotation: rotation = newValue
            case .opacity: opacity = newValue
            case .skewX: skewX = newValue
            case .skewY: skewY = newValue
            case .positionZ: positionZ = newValue
            case .rotationX: rotationX = newValue
            case .rotationY: rotationY = newValue
            }
        }
    }
}

public enum FitMode: String, Codable, Sendable, CaseIterable { case fill, fit, none }

public struct Layer: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var name: String
    public var content: LayerContent
    /// Composition frame at which the layer starts showing.
    public var startFrame: Int
    public var durationFrames: Int
    /// Source time in seconds shown at `startFrame` when there is no time remap.
    public var sourceStart = 0.0
    /// Constant playback rate; negative plays backwards from `sourceStart`.
    public var speed = 1.0
    /// Source seconds by layer-local frame. Overrides `sourceStart`/`speed`.
    public var timeRemap: AnimatedValue?
    public var interpolation = FrameInterpolationMode.nearest
    public var fit = FitMode.fill
    /// Normalised point of the source to keep in view when filling (0.5 = centre).
    public var focusX = 0.5, focusY = 0.5

    public var transform = Transform()
    public var effects: [Effect] = []
    public var masks: [Mask] = []
    public var blendMode = BlendMode.normal
    public var parentID: UUID?
    public var trackMatte: TrackMatte?

    public var isVisible = true
    public var isLocked = false
    public var isSolo = false
    /// Hidden from the timeline while "hide shy layers" is on.
    public var isShy = false
    /// Colour tag in the timeline; 0 follows the layer type.
    public var label = 0
    /// Placed in 3D space and seen through the camera.
    public var is3D = false
    /// Keyed by `PropertyPath.key`.
    public var expressions: [String: String] = [:]
    /// A locked section survives "regenerate from reference".
    public var isReconstructionLocked = false
    public var motionBlur = false
    /// Degrees; 180 is film-standard.
    public var shutterAngle = 180.0
    /// Shifts the shutter against the frame, in degrees; 0 is centred.
    public var shutterPhase = 0.0

    public var volume = AnimatedValue(100)
    public var isMuted = false
    public var fadeInFrames = 0
    public var fadeOutFrames = 0
    /// Lower this layer's volume while voiceover layers are speaking.
    public var ducksUnderVoice = false
    public var isVoiceover = false
    public var audioEffects: AudioEffects?

    /// Index into `ReferenceBlueprint.shots` this layer reconstructs.
    public var referenceShot: Int?

    public init(name: String, content: LayerContent, startFrame: Int = 0, durationFrames: Int) {
        self.name = name
        self.content = content
        self.startFrame = startFrame
        self.durationFrames = durationFrames
    }

    /// Exclusive.
    public var endFrame: Int { startFrame + durationFrames }
    public func contains(_ frame: Double) -> Bool { frame >= Double(startFrame) && frame < Double(endFrame) }

    /// Source time in seconds for a (possibly fractional) composition frame.
    public func sourceTime(atCompFrame frame: Double, frameRate: Double) -> Double {
        let local = frame - Double(startFrame)
        if let timeRemap { return timeRemap.value(at: local) }
        return sourceStart + local / frameRate * speed
    }
}
