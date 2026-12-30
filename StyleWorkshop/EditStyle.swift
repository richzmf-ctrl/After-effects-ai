import Foundation

/// Reusable editing habits. Contains parameters only, never reference footage.
public struct EditStyle: Codable, Equatable, Sendable, Identifiable {
    public static let fileExtension = "zmfstyle"
    public static let readableExtensions: Set = [fileExtension, "zmstyle"]
    public static let currentVersion = 3

    public struct EffectHabit: Codable, Equatable, Sendable {
        public var type: String
        public var parameters: [String: Double]
        /// Share of clips that use it.
        public var frequency: Double
        public init(type: String, parameters: [String: Double], frequency: Double = 1) { self.type = type; self.parameters = parameters; self.frequency = frequency }
    }
    /// Something that happens on beats, for the whole picture.
    public struct BeatHit: Codable, Equatable, Sendable {
        public enum Move: String, Codable, Sendable, CaseIterable { case zoom, slideX, slideY, rotate, skew, shake, flash, glow, rgb, glitch, ripple, zoomBlur }
        public var move: Move
        /// 1 is a normal hit.
        public var amount: Double
        /// 1 = every beat, 2 = every other, 4 = once a bar.
        public var every = 1
        /// Seconds until it has settled.
        public var decay = 0.35
        /// Flip direction from hit to hit.
        public var alternate = false
        public init(_ move: Move, _ amount: Double = 1, every: Int = 1, decay: Double = 0.35, alternate: Bool = false) {
            self.move = move; self.amount = amount; self.every = every; self.decay = decay; self.alternate = alternate
        }
    }
    public struct Overlay: Codable, Equatable, Sendable {
        /// Name in `ParticleSpec.presets`.
        public var particles: String
        public var opacity: Double
        public init(_ particles: String, _ opacity: Double) { self.particles = particles; self.opacity = opacity }
    }
    public struct Framing: Codable, Equatable, Sendable {
        /// Keep the subject or face in view when cropping.
        public var centersSubject = true
        /// Zoom towards the subject instead of the middle.
        public var zoomsToSubject = false
        public init(centersSubject: Bool = true, zoomsToSubject: Bool = false) { self.centersSubject = centersSubject; self.zoomsToSubject = zoomsToSubject }
    }
    /// One clip's movement with time normalised to 0…1.
    public struct MotionTemplate: Codable, Equatable, Sendable {
        public var x, y, scale, rotation: AnimatedValue
        public init(x: AnimatedValue = AnimatedValue(0), y: AnimatedValue = AnimatedValue(0), scale: AnimatedValue = AnimatedValue(1), rotation: AnimatedValue = AnimatedValue(0)) {
            self.x = x; self.y = y; self.scale = scale; self.rotation = rotation
        }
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

    // Version 2: used by the automatic editor.
    /// Average playback speed; below 1 is slow motion.
    public var averageSpeed = 1.0
    /// Share of clips that play backwards, and whether forward and reverse simply alternate.
    public var reverseShare = 0.0
    public var alternatesDirection = false
    /// Clips turn around once inside the clip (push and pull through time).
    public var boomerang = false
    public var beatHits: [BeatHit] = []
    /// Repeat the speed curve between every two beats instead of once per clip.
    public var rampsEachBeat = false
    /// Degrees of slant that eases in and out during a clip.
    public var skew = 0.0
    /// 0 leaves motion blur off.
    public var shutterAngle = 0.0
    public var interpolation = FrameInterpolationMode.nearest
    /// Effects on one adjustment layer above all clips.
    public var look: [EffectHabit] = []
    /// Effects on an adjustment layer that only touches the edges of the frame.
    public var edges: [EffectHabit] = []
    public var overlays: [Overlay] = []
    public var framing = Framing()
    public var transitionStrength = 1.0
    public var letterbox = 0.0
    public var fadeIn = 0.0, fadeOut = 0.0
    public var defaultDuration = 15.0

    // Version 3.
    /// Transitions on fixed beats after the drop. The clip lengths and shares above then apply to the opening only.
    public var phrase: Phrase?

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
        if let p = Phrase(learnedFrom: bp) {
            phrase = p
            // What came before the pattern becomes the opening.
            let begins = Int(p.intro * Double(bp.frameCount)) + 1
            let calm = bp.shots.filter { $0.endFrame <= begins }, joins = bp.transitions.filter { $0.frame < begins }
            if calm.count > 1 {
                clipLengths = calm.map { Double($0.length) / bp.frameRate }
                transitions = joins.reduce(into: [:]) { $0[$1.kind.rawValue, default: 0] += 1 / Double(joins.count) }
            }
        }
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
        out.averageSpeed = s.reduce(0) { $0 + $1.averageSpeed } / n
        out.reverseShare = s.reduce(0) { $0 + $1.reverseShare } / n
        out.skew = s.reduce(0) { $0 + $1.skew } / n
        out.shutterAngle = s.reduce(0) { $0 + $1.shutterAngle } / n
        out.beatHits = weave(s.map(\.beatHits)).reduce(into: []) { acc, h in if !acc.contains(where: { $0.move == h.move }) { acc.append(h) } }
        out.look = weave(s.map(\.look)).reduce(into: []) { acc, h in if !acc.contains(where: { $0.type == h.type }) { acc.append(h) } }
        out.edges = weave(s.map(\.edges)).reduce(into: []) { acc, h in if !acc.contains(where: { $0.type == h.type }) { acc.append(h) } }
        out.overlays = weave(s.map(\.overlays)).reduce(into: []) { acc, h in if !acc.contains(where: { $0.particles == h.particles }) { acc.append(h) } }
        out.phrase = s.lazy.compactMap(\.phrase).first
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
        if has("fan edit", "recreation", "beat drop", "on the drop", "instagram") { s.phrase = EditStyle.dropPattern; s.defaultDuration = 22 }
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

        // With a beat pattern, the free part ends where the pattern takes over.
        let cues = phrase?.cues(duration: duration, audio: audio, frameRate: frameRate) ?? []
        let limit = min(duration - 0.2, (cues.first?.time ?? .infinity) - 0.35)
        var cuts: [Int] = [], t = 0.0, i = 0
        while true {
            var next = t + lengths[i % lengths.count]
            if let d = strong.map({ Double($0) / frameRate }).first(where: { $0 > t + 0.2 && $0 < next + 0.4 }) { next = d }
            else if rng.unit() < beatSync, let b = beats.filter({ $0 > t + 0.15 }).min(by: { abs($0 - next) < abs($1 - next) }), abs(b - next) < 0.75 { next = b }
            guard next < limit else { break }
            cuts.append(Int((next * frameRate).rounded())); t = next; i += 1
        }
        let free = cuts.count
        cuts += cues.map { Int(($0.time * frameRate).rounded()) }
        let edges = [0] + cuts + [bp.frameCount]
        for k in 0..<(edges.count - 1) where edges[k + 1] > edges[k] {
            var s = ReferenceBlueprint.Shot(startFrame: edges[k], endFrame: edges[k + 1])
            let n = Double(s.length - 1), cue = k > free ? cues[k - free - 1] : nil
            // A picture between bars holds still, or the bars would move too.
            if !motions.isEmpty, (cue?.step.bars ?? 0) == 0, (cue?.step.split ?? 0) == 0 {
                let m = motions[k % motions.count]
                s.motion.x = m.x.scaledTime(by: n); s.motion.y = m.y.scaledTime(by: n); s.motion.scale = m.scale.scaledTime(by: n); s.motion.rotation = m.rotation.scaledTime(by: n)
                s.motion.confidence = 1
            }
            if !speedProfiles.isEmpty, s.length >= Int(frameRate * 0.5) {
                let p = speedProfiles[k % speedProfiles.count]
                s.speed = .init(profile: (0..<s.length).map { p[min(p.count - 1, $0 * p.count / s.length)] }, confidence: 1)
            }
            for e in effects where rng.unit() < e.frequency { s.effects.append(.init(type: e.type, parameters: e.parameters, confidence: 1)) }
            if let q = cue?.step {
                if q.split > 0.02 { s.effects.append(.init(type: Reconstructor.splitType, parameters: ["share": q.split, "wash": q.wash, "beat": cue!.beat * frameRate], confidence: 1)) }
                if q.bars > 0 { s.effects.append(.init(type: "frameCrop", parameters: ["toFrame": 1, "sides": q.bars, "ends": 0], confidence: 1)) }
                if q.flash > 0 { s.effects.append(.init(type: "exposureFlash", parameters: ["frame": 0, "amount": q.flash, "length": 1.3 * cue!.beat * frameRate], confidence: 1)) }
            }
            if let color { s.color = color }
            bp.shots.append(s)
        }
        // Low-discrepancy pick: shares come out as asked, and equal weights
        // go through every kind once before any repeats.
        let ordered = transitions.filter { $0.value > 0 }.sorted { $0.key < $1.key }, total = max(ordered.reduce(0) { $0 + $1.value }, 1e-9)
        var used: [String: Double] = [:]
        for k in bp.shots.indices.dropLast() {
            if k >= free, k - free < cues.count {
                let c = cues[k - free], f = bp.shots[k].endFrame, kind = c.step.split > 0.02 ? .cut : c.step.kind
                // Neighbouring transitions may touch but not cross.
                let room = min(k > free ? bp.shots[k].length / 2 : bp.shots[k].length - 1, k - free + 1 < cues.count ? bp.shots[k + 1].length / 2 : bp.shots[k + 1].length - 1)
                let half = max(1, min(Int((c.step.length * c.beat * frameRate / 2).rounded()), room))
                bp.transitions.append(.init(frame: f, kind: kind, startFrame: kind == .cut ? f : f - half, endFrame: kind == .cut ? f : f + half, angle: c.step.angle, confidence: 1))
                continue
            }
            let pick = ordered.map { ($0.key, $0.value / total * Double(k + 1) - used[$0.key, default: 0] + rng.unit() * 0.6) }.max { $0.1 < $1.1 }?.0 ?? "cut"
            used[pick, default: 0] += 1
            let kind = TransitionKind(rawValue: pick) ?? .cut
            let f = bp.shots[k].endFrame, half = max(1, Int(transitionLength * frameRate / 2))
            let angles = kind.isDirectional ? kind.directions : [0]
            bp.transitions.append(.init(frame: f, kind: kind, startFrame: kind == .cut ? f : f - half, endFrame: kind == .cut ? f : f + half,
                                        angle: angles.count > 1 ? angles[Int(rng.unit() * Double(angles.count))] : angles[0], confidence: 1))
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
        var data = d
        if v < currentVersion, let old = try JSONSerialization.jsonObject(with: d) as? [String: Any],
           let blank = try JSONSerialization.jsonObject(with: JSONEncoder().encode(EditStyle(name: "", category: "", clipLengths: [], transitions: [:]))) as? [String: Any] {
            var j = old.merging(blank) { mine, _ in mine }
            j["version"] = currentVersion
            data = try JSONSerialization.data(withJSONObject: j)
        }
        let s = try JSONDecoder().decode(EditStyle.self, from: data)
        guard s.width > 0, s.height > 0, s.width <= 16384, s.height <= 16384, s.frameRate > 0, s.frameRate <= 240, s.speedProfiles.allSatisfy({ !$0.isEmpty }),
              s.beatHits.allSatisfy({ $0.every > 0 && $0.decay > 0 }), s.averageSpeed > 0, s.phrase?.isValid ?? true else {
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
