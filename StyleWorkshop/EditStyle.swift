import Foundation

/// Reusable editing habits. Contains parameters only, never reference footage.
public struct EditStyle: Codable, Equatable, Sendable, Identifiable {
    public static let fileExtension = "zmfstyle"
    public static let readableExtensions: Set = [fileExtension, "zmstyle"]
    public static let currentVersion = 1

    public struct EffectHabit: Codable, Equatable, Sendable {
        public var type: String
        public var parameters: [String: Double]
        /// Share of clips that use it.
        public var frequency: Double
    }
    /// One clip's movement with time normalised to 0…1.
    public struct MotionTemplate: Codable, Equatable, Sendable {
        public var x, y, scale, rotation: AnimatedValue
    }

    public var version = EditStyle.currentVersion
    public var id = UUID()
    public var name: String
    public var category: String
    public var notes = ""
    /// Seconds, in the order seen.
    public var clipLengths: [Double]
    public var transitions: [String: Double]
    public var transitionLength = 0.3
    public var speedProfiles: [[Double]] = []
    public var motions: [MotionTemplate] = []
    public var effects: [EffectHabit] = []
    public var color: ColorStats?
    /// Share of cuts on a beat.
    public var beatSync = 1.0
    public var frameRate = 30.0
    public var width = 1080
    public var height = 1920

    public init(name: String, category: String, clipLengths: [Double], transitions: [String: Double]) {
        self.name = name; self.category = category; self.clipLengths = clipLengths; self.transitions = transitions
    }

    public static let categories = ["TikTok velocity edits", "Minecraft SMP edits", "Marvel-inspired edits", "Percy Jackson-inspired edits",
                                    "Emotional character edits", "Friendship edits", "Cinematic edits", "Christmas edits", "Romantic edits",
                                    "Fan edits", "Dark fantasy edits", "YouTube intros", "YouTube trailers"]

    public init(from bp: ReferenceBlueprint, name: String, category: String) {
        let kinds = bp.transitions.reduce(into: [String: Double]()) { $0[$1.kind.rawValue, default: 0] += 1 / Double(bp.transitions.count) }
        self.init(name: name, category: category, clipLengths: bp.shots.map { Double($0.length) / bp.frameRate }, transitions: kinds.isEmpty ? ["cut": 1] : kinds)
        let timed = bp.transitions.filter { $0.kind != .cut }
        if !timed.isEmpty { transitionLength = median(timed.map { Double($0.length) / bp.frameRate }) }
        speedProfiles = bp.shots.compactMap(\.speed).prefix(12).map { s in
            (0..<32).map { s.profile[min(s.profile.count - 1, $0 * s.profile.count / 32)] }
        }
        motions = bp.shots.filter { !$0.motion.isStatic && $0.motion.confidence > 0.4 && $0.length > 1 }.prefix(24).map { s in
            let k = 1 / Double(s.length - 1), m = s.motion
            return MotionTemplate(x: m.x.scaledTime(by: k), y: m.y.scaledTime(by: k), scale: m.scale.scaledTime(by: k), rotation: m.rotation.scaledTime(by: k))
        }
        for (type, group) in Dictionary(grouping: bp.shots.flatMap(\.effects).filter { $0.confidence >= 0.3 && $0.type != "exposureFlash" }, by: \.type).sorted(by: { $0.key < $1.key }) {
            let keys = Set(group.flatMap(\.parameters.keys))
            let mean = Dictionary(uniqueKeysWithValues: keys.map { k in (k, median(group.compactMap { $0.parameters[k] })) })
            effects.append(.init(type: type, parameters: mean, frequency: Double(group.count) / Double(bp.shots.count)))
        }
        color = bp.color
        color?.histogram = []
        if let beats = bp.audio?.beats, beats.count > 3, !bp.transitions.isEmpty {
            let hit = bp.transitions.filter { t in beats.contains { abs($0 - Double(t.frame) / bp.frameRate) < 0.07 } }.count
            beatSync = Double(hit) / Double(bp.transitions.count)
        }
        frameRate = bp.frameRate
        (width, height) = Reconstructor.outputSize(bp)
    }

    /// Weighted equally; the first style sets the output format.
    public static func hybrid(_ s: [EditStyle], name: String) -> EditStyle? {
        guard var out = s.first else { return nil }
        let n = Double(s.count)
        out.id = UUID(); out.name = name; out.notes = "Blend of " + s.map(\.name).joined(separator: ", ")
        // Interleave so both rhythms appear throughout.
        func weave<T>(_ lists: [[T]]) -> [T] { (0..<(lists.map(\.count).max() ?? 0)).flatMap { i in lists.compactMap { i < $0.count ? $0[i] : nil } } }
        out.clipLengths = weave(s.map(\.clipLengths)); out.motions = weave(s.map(\.motions)); out.speedProfiles = weave(s.map(\.speedProfiles))
        out.transitions = s.reduce(into: [:]) { acc, x in for (k, v) in x.transitions { acc[k, default: 0] += v / n } }
        out.transitionLength = s.reduce(0) { $0 + $1.transitionLength } / n
        out.beatSync = s.reduce(0) { $0 + $1.beatSync } / n
        out.effects = Dictionary(grouping: s.flatMap(\.effects), by: \.type).sorted { $0.key < $1.key }.map { t, g in
            EffectHabit(type: t, parameters: g[0].parameters, frequency: g.reduce(0) { $0 + $1.frequency } / n)
        }
        let colors = s.compactMap(\.color)
        out.color = colors.isEmpty ? nil : ColorStats.average(colors.map { ($0, 1) })
        return out
    }

    /// Keyword-based; every recognised word maps to concrete parameters.
    public static func fromPrompt(_ prompt: String, name: String? = nil) -> EditStyle {
        let p = prompt.lowercased()
        func has(_ w: String...) -> Bool { w.contains { p.contains($0) } }
        var s = EditStyle(name: name ?? "Prompt style", category: "Fan edits", clipLengths: [1.2, 0.9, 1.6], transitions: ["cut": 0.6, "zoom": 0.4])
        s.notes = prompt
        func motion(_ zoom: Double, _ curve: SegmentCurve = .easyEase) -> MotionTemplate {
            MotionTemplate(x: AnimatedValue(0), y: AnimatedValue(0), scale: AnimatedValue(keyframes: [Keyframe(0, 1, curve), Keyframe(1, zoom, .linear)]), rotation: AnimatedValue(0))
        }
        func habit(_ t: String, _ v: [String: Double], _ f: Double = 1) { s.effects.append(.init(type: t, parameters: v, frequency: f)) }
        s.motions = [motion(1.12), motion(0.9)]
        var c = ColorStats()

        if has("velocity", "speed ramp", "tiktok") {
            s.speedProfiles = [VelocityPreset.montage, .hero].map { v in (0..<32).map { v.speed(Double($0) / 31) } }
            s.category = "TikTok velocity edits"
            habit("motionBlur", ["shutterAngle": 220])
        }
        if has("cinematic", "trailer", "film") { s.clipLengths = [2.2, 1.6, 2.8]; s.category = "Cinematic edits"; habit("vignette", ["amount": 0.35, "size": 0.6, "softness": 0.6]) }
        if has("fast", "hype", "energetic", "aggressive") { s.clipLengths = [0.5, 0.4, 0.8]; s.transitions = ["cut": 0.4, "zoom": 0.3, "whip": 0.2, "flash": 0.1] }
        if has("slow", "emotional", "sad", "romantic") { s.clipLengths = [2.4, 3.0, 2.0]; s.transitions = ["crossfade": 0.7, "cut": 0.3]; s.transitionLength = 0.6; s.category = has("romantic") ? "Romantic edits" : "Emotional character edits" }
        if has("dramatic zoom", "zoom") { s.motions = [motion(1.35, .velocitySnap), motion(1.2), motion(0.78, .velocitySnap)]; s.transitions["zoom", default: 0] += 0.4 }
        if has("shake") { habit("shake", ["amplitude": 0.012, "frequency": 9, "rotation": 0.6], 0.6) }
        if has("glow", "dreamy", "magic", "christmas") { habit("glow", ["intensity": 0.8, "threshold": 0.6, "radius": 0.06]) }
        if has("glitch") { s.transitions["glitch", default: 0] += 0.5; habit("rgbSplit", ["amount": 0.006, "angle": 0], 0.5) }
        if has("flash") { s.transitions["flash", default: 0] += 0.4 }
        if has("whip") { s.transitions["whip", default: 0] += 0.5 }
        if has("silver", "blue", "cold", "ocean", "percy") { c.mean = [0.36, 0.42, 0.50]; c.std = [0.21, 0.21, 0.22] }
        else if has("warm", "gold", "sunset", "christmas", "romantic") { c.mean = [0.52, 0.44, 0.36]; c.std = [0.22, 0.20, 0.18] }
        else if has("dark", "fantasy", "horror") { c.mean = [0.24, 0.23, 0.27]; c.std = [0.19, 0.18, 0.20] }
        else if has("black and white", "monochrome", "noir") { habit("colorGrade", ["saturation": -1, "contrast": 0.2]) }
        s.color = c == ColorStats() ? nil : c
        if has("percy") { s.category = "Percy Jackson-inspired edits" } else if has("minecraft") { s.category = "Minecraft SMP edits" } else if has("christmas") { s.category = "Christmas edits" }
        if has("landscape", "youtube", "widescreen", "16:9") { s.width = 1920; s.height = 1080 }
        let total = s.transitions.values.reduce(0, +)
        s.transitions = s.transitions.mapValues { $0 / total }
        return s
    }

    /// Lays the style out over new music and length. The result is a normal
    /// blueprint, so it goes through the same reconstruction path.
    public func plan(duration: Double, audio: AudioBlueprint?, seed: UInt64 = 1) -> ReferenceBlueprint {
        var rng = SplitMix(seed: seed)
        var bp = ReferenceBlueprint(width: width, height: height, frameRate: frameRate, frameCount: max(2, Int(duration * frameRate)))
        bp.audio = audio
        bp.limitations = ["Planned from the style “\(name)”, not measured from a video."]
        if let color { bp.color = color }
        let lengths = clipLengths.filter { $0 > 0.1 }.isEmpty ? [1.0] : clipLengths.filter { $0 > 0.1 }
        let beats = audio?.beats ?? [], strong = Set((audio?.drops ?? []).map { Int($0.time * frameRate) })

        var cuts: [Int] = [], t = 0.0, i = 0
        while true {
            var next = t + lengths[i % lengths.count]
            if let d = strong.map({ Double($0) / frameRate }).first(where: { $0 > t + 0.2 && $0 < next + 0.4 }) { next = d }
            else if rng.unit() < beatSync, let b = beats.filter({ $0 > t + 0.15 }).min(by: { abs($0 - next) < abs($1 - next) }), abs(b - next) < 0.75 { next = b }
            guard next < duration - 0.2 else { break }
            cuts.append(Int((next * frameRate).rounded())); t = next; i += 1
        }
        let edges = [0] + cuts + [bp.frameCount]
        for k in 0..<(edges.count - 1) where edges[k + 1] > edges[k] {
            var s = ReferenceBlueprint.Shot(startFrame: edges[k], endFrame: edges[k + 1])
            let n = Double(s.length - 1)
            if !motions.isEmpty {
                let m = motions[k % motions.count]
                s.motion.x = m.x.scaledTime(by: n); s.motion.y = m.y.scaledTime(by: n); s.motion.scale = m.scale.scaledTime(by: n); s.motion.rotation = m.rotation.scaledTime(by: n)
                s.motion.confidence = 1
            }
            if !speedProfiles.isEmpty, s.length >= Int(frameRate * 0.5) {
                let p = speedProfiles[k % speedProfiles.count]
                s.speed = .init(profile: (0..<s.length).map { p[min(p.count - 1, $0 * p.count / s.length)] }, confidence: 1)
            }
            for e in effects where rng.unit() < e.frequency { s.effects.append(.init(type: e.type, parameters: e.parameters, confidence: 1)) }
            if let color { s.color = color }
            bp.shots.append(s)
        }
        let ordered = transitions.sorted { $0.key < $1.key }
        for k in bp.shots.indices.dropLast() {
            var r = rng.unit() * max(ordered.reduce(0) { $0 + $1.value }, 1e-9), kind = TransitionKind.cut
            for (n, w) in ordered { r -= w; if r <= 0 { kind = TransitionKind(rawValue: n) ?? .cut; break } }
            let f = bp.shots[k].endFrame, half = max(1, Int(transitionLength * frameRate / 2))
            bp.transitions.append(.init(frame: f, kind: kind, startFrame: kind == .cut ? f : f - half, endFrame: kind == .cut ? f : f + half,
                                        angle: kind == .whip ? (rng.unit() < 0.5 ? 0 : 180) : 0, confidence: 1))
        }
        return bp
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try e.encode(self)
    }
    public static func decode(_ d: Data) throws -> EditStyle {
        struct Header: Decodable { var version: Int }
        let v = try JSONDecoder().decode(Header.self, from: d).version
        guard v <= currentVersion else { throw ProjectArchiveError.newerSchema(found: v, supported: currentVersion) }
        let s = try JSONDecoder().decode(EditStyle.self, from: d)
        guard s.width > 0, s.height > 0, s.width <= 16384, s.height <= 16384, s.frameRate > 0, s.frameRate <= 240, s.speedProfiles.allSatisfy({ !$0.isEmpty }) else {
            throw ProjectArchiveError.invalid("bad style values")
        }
        return s
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
