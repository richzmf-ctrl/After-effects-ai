import Foundation

public enum ClipTarget: Equatable, Sendable, Codable {
    case all
    /// 1-based position along the timeline.
    case clip(Int)
    case layer(UUID)
}

public enum PulseMoment: String, Equatable, Sendable, Codable { case beats, drops }

/// The closed set of edits the assistant can make. Each is validated on apply.
public enum EditOperation: Equatable, Sendable {
    case addEffect(ClipTarget, type: String, values: [String: Double])
    case removeEffect(ClipTarget, type: String)
    /// Removes an effect only where a transition put it.
    case removeTransitionEffect(transition: Int, type: String)
    case scaleEffect(ClipTarget, type: String, factor: Double)
    case motionBlur(ClipTarget, on: Bool, shutter: Double)
    case smoothVelocity(ClipTarget)
    case velocity(ClipTarget, VelocityPreset)
    case speed(ClipTarget, factor: Double)
    case replaceClip(Int, assetID: UUID)
    case deleteClip(Int)
    case pulse(type: String, at: PulseMoment)
    case matchReferenceColor
    case preset(String)
    case transition(after: Int?, TransitionKind)
    case text(String, atSpeechStart: Bool, frame: Int)
    case cinematicEnding
    case musicVolume(Double)
    case duckMusic(Bool)
    case glowColor(ClipTarget, [String])
    case matchBrightness
    /// Cuts on every beat, joined by the same transition.
    case transitionsOnBeats(TransitionKind)
    /// Re-times the clips to the reference's cuts and copies its transitions.
    case referenceTransitions
    /// Rebuilds the timeline from the project's footage in a built-in style.
    case autoEdit(String)
    /// Needs a measurement (Vision, speech or audio) that the app runs first.
    case task(AssistantTask, ClipTarget)

    /// Throws away work that can't be told apart from what the user made by hand, so the app asks first.
    public var isDestructive: Bool {
        switch self {
        case .deleteClip, .autoEdit, .referenceTransitions, .transitionsOnBeats, .task(.removeSilence, _): true
        case .removeEffect(let t, _): t == .all
        default: false
        }
    }
    /// What the confirmation says will happen.
    public var warning: String {
        switch self {
        case .deleteClip(let n): "Clip \(n) will be removed and the gap closed."
        case .autoEdit(let s): "The clips on the timeline will be replaced by a new “\(s)” edit made from this project's footage."
        case .referenceTransitions: "Clip lengths and transitions will be changed to follow the reference."
        case .transitionsOnBeats: "Clips will be cut at the beats."
        case .task(.removeSilence, _): "Quiet parts will be cut out."
        case .removeEffect(_, let t): "\(EffectCatalog[t]?.title ?? t) will be removed from every clip."
        default: ""
        }
    }
}

public enum AssistantTask: String, Codable, Sendable, CaseIterable {
    case trackFace, trackSubject, captions, removeSilence, removeBackground, stabilise, detectBeats, enhanceVoice
}

public enum AssistantError: Error, Equatable, LocalizedError {
    case notUnderstood
    case noSuchClip(Int, count: Int)
    case needs(String)
    case nothingToChange(String)
    public var errorDescription: String? {
        switch self {
        case .notUnderstood: "I didn't understand that. Try “add a shake on every beat”, “make the velocity smoother” or “replace clip 3 with <file name>”."
        case .noSuchClip(let n, let c): "There is no clip \(n); this edit has \(c)."
        case .needs(let s): s
        case .nothingToChange(let s): s
        }
    }
}

/// Deterministic command parser. Runs offline and never guesses: an unknown
/// request is refused instead of being turned into an arbitrary edit.
public enum EditingAssistant {
    public struct Context: Sendable {
        public var selection: UUID?
        public var playhead: Int
        public init(selection: UUID? = nil, playhead: Int = 0) { self.selection = selection; self.playhead = playhead }
    }

    private static let numbers = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
                                  "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10]
    private static let effectNames: [(String, String)] = [
        ("edge glow", "edgeGlow"), ("glow", "glow"), ("bloom", "glow"), ("shake", "shake"), ("rgb", "rgbSplit"), ("chromatic", "chromaticAberration"),
        ("vignette", "vignette"), ("grain", "filmGrain"), ("sharpen", "sharpen"), ("sharpness", "sharpen"), ("glitch", "glitch"), ("light leak", "lightLeak"),
        ("flare", "lensFlare"), ("flicker", "flicker"), ("kaleidoscope", "kaleidoscope"), ("zoom blur", "zoomBlur"), ("radial blur", "zoomBlur"),
        ("directional blur", "directionalBlur"), ("lens distortion", "lensDistortion"), ("pixelate", "pixelate"), ("flash", "exposureFlash"), ("blur", "gaussianBlur"),
    ]

    static let colorNames: [(String, [Double])] = [
        ("pink", [1.6, 0.55, 1.1]), ("red", [1.8, 0.35, 0.35]), ("orange", [1.6, 0.8, 0.3]), ("gold", [1.5, 1.05, 0.45]), ("golden", [1.5, 1.05, 0.45]), ("yellow", [1.4, 1.25, 0.35]), ("green", [0.4, 1.5, 0.5]), ("teal", [0.35, 1.25, 1.25]),
        ("cyan", [0.35, 1.3, 1.5]), ("blue", [0.4, 0.7, 1.8]), ("purple", [1.0, 0.5, 1.7]), ("violet", [1.0, 0.5, 1.7]), ("magenta", [1.6, 0.4, 1.5]), ("white", [1, 1, 1]),
    ]

    static func transitionKind(in s: String) -> TransitionKind? {
        // Longer names first, so “reverse zoom” is not read as “zoom”.
        let named = TransitionKind.allCases.filter { $0 != .cut }.map { ($0.title.lowercased(), $0) }.sorted { $0.0.count > $1.0.count }
        if let k = named.first(where: { s.contains($0.0) })?.1 { return k }
        let words: [(String, TransitionKind)] = [("glass", .shatter), ("page", .pageTurn), ("door", .doors), ("ink", .liquid), ("split screen", .splitPanel), ("kaleido", .kaleido), ("burst", .zoomBurst), ("star ", .starWipe), ("heart", .heartWipe), ("3d", .cube), ("dissolve", .crossfade), ("fade", .crossfade), ("zoom", .zoom), ("whip", .whip), ("slide", .slide), ("blur", .blurThrough), ("warp", .warpZoom), ("wipe", .linearWipe), ("burn", .filmBurn), ("leak", .lightLeak), ("black", .dipToBlack), ("smooth", .zoom)]
        return words.first { s.contains($0.0) }?.1
    }

    /// The built-in style whose name or genre words appear in the request.
    static func styleName(in s: String) -> String? {
        let genres: [(String, String)] = [
            ("3d fan edit", "Fan Edit Drop 3D"), ("3d edit", "Fan Edit Drop 3D"), ("a fan edit", "Fan Edit Drop"), ("beat drop", "Fan Edit Drop"),
            ("superhero", "Superhero (Marvel-inspired)"), ("marvel", "Superhero (Marvel-inspired)"), ("villain", "Villain"), ("origin", "Hero Origin"), ("hero", "Superhero (Marvel-inspired)"), ("minecraft", "Minecraft SMP"), ("smp", "Minecraft SMP"),
            ("dark fantasy", "Dark Fantasy"), ("fantasy", "Dark Fantasy"), ("romantic", "Romantic Character"), ("love island", "Reality Romance (Love Island-inspired)"), ("sad", "Sad Character"), ("emotional", "Sad Character"), ("celebrity", "Celebrity Fan"),
            ("christmas", "Christmas"), ("summer", "Summer Aesthetic"), ("tiktok", "TikTok Velocity"), ("instagram", "Instagram Cinematic Reel"), ("reel", "Instagram Cinematic Reel"), ("youtube", "YouTube Trailer"), ("horror", "Horror"), ("scary", "Horror"),
            ("dream", "Dreamy"), ("friend", "Friendship"), ("nostalgi", "Nostalgia"), ("retro", "Nostalgia"), ("fandom", "Fandom"), ("transition challenge", "Transition Challenge"), ("molly", "Molly-inspired"), ("jay", "Jay-inspired"), ("teddy", "Teddy-inspired"),
            ("null slide", "Null Slide"), ("slide", "Slide"), ("reverse", "Reverse"), ("cinematic", "Cinematic Character"), ("character", "Cinematic Character"), ("trailer", "YouTube Trailer"), ("velocity", "TikTok Velocity"), ("smooth", "Smooth"), ("soft", "Soft"), ("zoom", "Zoom"),
        ]
        return genres.first { s.contains($0.0) }?.1
    }

    /// Requests that make sense for this project right now.
    public static func suggestions(_ p: Project) -> [String] {
        let c = clips(p.main), beats = p.main.markers.contains { $0.kind == .beat }, music = p.main.layers.contains { if case .audio = $0.content { !$0.isVoiceover } else { false } }
        var out: [String] = []
        if c.isEmpty { return p.assets.contains { $0.kind != .audio } ? ["Make a cinematic character edit", "Make a TikTok velocity edit"] : [] }
        if music, !beats { out.append("Detect the beats") }
        if beats { out += ["Add a shake on every beat", "Add a smooth velocity transition to every beat"] }
        if p.blueprint != nil { out += ["Match the reference colour", "Recreate the transition timing from my reference"] }
        if p.main.layers.contains(where: \.isVoiceover) { out += ["Remove the silence", "Add captions", "Lower the music while I speak"] }
        if c.contains(where: { if case .video = $0.content { true } else { false } }) { out += ["Make the velocity smoother", "Track the face", "Stabilise this clip"] }
        out += ["Make the glow pink and red", "Match the brightness of all clips", "Make this edit look like a superhero trailer"]
        return Array(out.prefix(8))
    }

    public static func clips(_ comp: Composition) -> [Layer] {
        comp.layers.filter {
            switch $0.content { case .video, .image, .placeholder, .composition: true; default: false }
        }.sorted { ($0.startFrame, $0.endFrame) < ($1.startFrame, $1.endFrame) }
    }

    public static func parse(_ text: String, project: Project, context: Context = .init()) throws -> [EditOperation] {
        let s = text.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { throw AssistantError.notUnderstood }
        func has(_ w: String...) -> Bool { w.contains { s.contains($0) } }
        func number(after word: String) -> Int? {
            guard let r = s.range(of: word) else { return nil }
            let next = s[r.upperBound...].split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first.map(String.init) ?? ""
            let prev = s[..<r.lowerBound].split(whereSeparator: { !$0.isLetter && !$0.isNumber }).last.map(String.init) ?? ""
            return Int(next) ?? numbers[next] ?? numbers[prev] ?? (prev == "last" ? -1 : nil)
        }
        let all = clips(project.main)
        func resolve(_ n: Int) throws -> Int {
            let k = n == -1 ? all.count : n
            guard k >= 1, k <= all.count else { throw AssistantError.noSuchClip(n, count: all.count) }
            return k
        }
        let clip = try number(after: "clip").map(resolve)
        let target: ClipTarget = clip.map { .clip($0) } ?? (has("this clip", "this layer", "selected") ? context.selection.map { .layer($0) } ?? .all : .all)
        let task: AssistantTask? =
            has("caption", "subtitle") && !s.contains("\"") && !s.contains("“") ? .captions : has("silence", "silent", "pauses") ? .removeSilence : has("stabili", "steady", "steadier") ? .stabilise :
            has("remove the background", "remove background", "cut out the background", "transparent background") ? .removeBackground :
            has("track", "follow", "reframe", "keep") && has("face") ? .trackFace : has("track the", "track my", "reframe", "smart crop", "follow the subject", "keep the subject") ? .trackSubject :
            has("detect") && has("beat") || has("find the beat") ? .detectBeats : has("clean up the voice", "clean the voice", "enhance the voice", "background noise", "noise reduction") ? .enhanceVoice : nil
        if let task { return [.task(task, target)] }
        if has("green screen", "greenscreen", "blue screen", "chroma key") { return [.addEffect(target, type: "chromaKey", values: has("blue") ? ["r": 0.1, "g": 0.25, "b": 0.9] : [:])] }
        if has("brightness") && has("match", "even", "same") { return [.matchBrightness] }
        if has("transition") && has("reference", "original") { guard project.blueprint != nil else { throw AssistantError.needs("This project has no analysed reference to take the timing from.") }; return [.referenceTransitions] }
        if has("glow", "bloom") {
            let named = colorNames.map(\.0).filter { n in s.split { !$0.isLetter }.contains { $0 == n } }.sorted { s.range(of: $0)!.lowerBound < s.range(of: $1)!.lowerBound }
            if !named.isEmpty { return [.glowColor(target, Array(named.prefix(2)))] }
        }
        if has("transition") && has("every beat", "each beat", "all beats", "on the beat", "to the beat") {
            let kind = transitionKind(in: s) ?? .zoom
            return [.transitionsOnBeats(kind)] + (has("velocity") ? [.velocity(.all, .montage), .smoothVelocity(.all)] : [])
        }
        if has("edit", "trailer", "reel", "look like", "in the style"), has("make", "create", "turn", "build", "style"), let style = styleName(in: s) { return [.autoEdit(style)] }
        let effect = effectNames.first { s.contains($0.0) }?.1
        let removing = has("remove", "delete", "get rid", "turn off", "disable", "without", "no more")

        if has("replace"), let r = s.range(of: "with ") {
            guard let clip else { throw AssistantError.needs("Say which clip to replace, for example “replace clip 3 with beach.mov”.") }
            var q = String(s[r.upperBound...])
            for w in ["this ", "the ", "my "] where q.hasPrefix(w) { q.removeFirst(w.count) }
            let pool = project.assets.filter { $0.kind != .audio && $0.id != project.referenceAssetID }
            let words = q.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { !["recording", "video", "clip", "footage", "photo", "image"].contains($0) }
            func hits(_ a: MediaAsset) -> Int { words.filter { a.name.lowercased().contains($0) }.count }
            guard let best = pool.max(by: { hits($0) < hits($1) }), hits(best) > 0 else {
                throw AssistantError.needs("I couldn't find footage called “\(q)” in this project. Import it first, then use its file name.")
            }
            return [.replaceClip(clip, assetID: best.id)]
        }
        if has("ending") { return [.cinematicEnding] }
        if has("text", "title", "caption") {
            let speech = has("start speaking", "start talking", "voice")
            // Accept quoted wording only, so stray words never end up on screen.
            let parts = text.split(omittingEmptySubsequences: false, whereSeparator: { "\"“”".contains($0) })
            if parts.count >= 3, !parts[1].isEmpty { return [.text(String(parts[1]), atSpeechStart: speech, frame: context.playhead)] }
            if speech { return [.text("", atSpeechStart: true, frame: context.playhead)] }
            throw AssistantError.needs("Put the words in quotes, for example: add text “The end”.")
        }
        if has("like the reference", "match the reference", "reference color", "reference colour", "coloring", "colouring", "closer to the original") {
            guard project.blueprint != nil else { throw AssistantError.needs("This project has no analysed reference to match.") }
            return [.matchReferenceColor]
        }
        if has("motion blur") {
            if removing { return [.motionBlur(target, on: false, shutter: 180)] }
            return [.motionBlur(target, on: true, shutter: has("more", "stronger", "heavy") ? 360 : has("less", "subtle") ? 90 : 180)]
        }
        if has("velocity", "speed ramp") {
            if has("smooth") { return [.smoothVelocity(target)] }
            return [.velocity(target, has("hero") ? .hero : has("bullet") ? .bullet : .montage)]
        }
        if let n = number(after: "transition"), removing, let effect { return [.removeTransitionEffect(transition: n, type: effect)] }
        if has("drop", "beat"), !removing {
            if let effect, ["shake", "exposureFlash", "glow", "rgbSplit", "glitch", "zoomBlur"].contains(effect) { return [.pulse(type: effect, at: has("drop") ? .drops : .beats)] }
            if has("zoom") { return [.pulse(type: "zoom", at: has("drop") ? .drops : .beats)] }
        }
        if has("transition", "crossfade", "whip") {
            if let k = transitionKind(in: s) { return [.transition(after: clip, k)] }
        }
        if let effect {
            if removing { return [.removeEffect(target, type: effect)] }
            if has("more", "stronger", "increase") { return [.scaleEffect(target, type: effect, factor: 1.5)] }
            if has("less", "weaker", "reduce", "subtle", "decrease") { return [.scaleEffect(target, type: effect, factor: 0.6)] }
            if has("add", "apply", "give", "put", "with") { return [.addEffect(target, type: effect, values: [:])] }
        }
        if removing, let clip { return [.deleteClip(clip)] }
        if has("slow motion", "slower", "slow down") { return [.speed(target, factor: 0.5)] }
        if has("faster", "speed up") { return [.speed(target, factor: 1.5)] }
        if has("duck", "lower music", "lower the music") { return has("narrat", "voice", "speak", "talk", "duck") ? [.duckMusic(true)] : [.musicVolume(0.6)] }
        if has("music", "volume") {
            if has("louder", "raise", "up") { return [.musicVolume(1.3)] }
            if has("quieter", "down", "softer") { return [.musicVolume(0.6)] }
        }
        for p in EffectPreset.builtIn {
            let words = p.name.lowercased().split(whereSeparator: { " -".contains($0) })
            if words.filter({ s.contains($0) }).count >= 2 { return [.preset(p.name)] }
        }
        if has("professional", "fan edit") { return [.motionBlur(.all, on: true, shutter: 180), .preset("Velocity Punch"), .smoothVelocity(.all)] }
        if has("warm") { return [.addEffect(target, type: "colorGrade", values: ["temperature": 0.3])] }
        if has("cold", "cooler", "bluer") { return [.addEffect(target, type: "colorGrade", values: ["temperature": -0.3])] }
        if has("brighter") { return [.addEffect(target, type: "colorGrade", values: ["exposure": 0.4])] }
        if has("darker") { return [.addEffect(target, type: "colorGrade", values: ["exposure": -0.4])] }
        if has("contrast") { return [.addEffect(target, type: "colorGrade", values: ["contrast": has("less") ? -0.2 : 0.25])] }
        if has("saturat", "vibrant", "colorful", "colourful") { return [.addEffect(target, type: "colorGrade", values: ["saturation": has("less", "desaturat") ? -0.3 : 0.3])] }
        throw AssistantError.notUnderstood
    }

    /// All-or-nothing: throws without side effects if any step is invalid.
    /// Returns a plain description of what changed.
    public static func apply(_ ops: [EditOperation], to project: inout Project) throws -> String {
        var p = project
        let notes = try ops.map { try apply($0, &p) }
        project = p
        return notes.joined(separator: " ")
    }

    private static func ids(_ t: ClipTarget, _ comp: Composition) throws -> [Int] {
        let c = clips(comp)
        let picked: [UUID]
        switch t {
        case .all: picked = c.map(\.id)
        case .clip(let n):
            guard n >= 1, n <= c.count else { throw AssistantError.noSuchClip(n, count: c.count) }
            picked = [c[n - 1].id]
        case .layer(let id): picked = [id]
        }
        let out = picked.compactMap { comp.index(of: $0) }.filter { !comp.layers[$0].isLocked }
        guard !out.isEmpty else { throw AssistantError.nothingToChange("There are no unlocked clips to change.") }
        return out
    }

    private static func plural(_ n: Int, _ w: String) -> String { "\(n) \(w)\(n == 1 ? "" : "s")" }

    private static func apply(_ op: EditOperation, _ p: inout Project) throws -> String {
        var comp = p.main
        defer { p.main = comp }
        switch op {
        case .addEffect(let t, let type, let values):
            guard let d = EffectCatalog[type] else { throw AssistantError.notUnderstood }
            let i = try ids(t, comp)
            for k in i { comp.layers[k].effects.append(d.make(values)) }
            return "Added \(d.title) to \(plural(i.count, "clip"))."
        case .removeEffect(let t, let type):
            var n = 0
            for k in try ids(t, comp) { let c = comp.layers[k].effects.count; comp.layers[k].effects.removeAll { $0.type == type }; n += c - comp.layers[k].effects.count }
            guard n > 0 else { throw AssistantError.nothingToChange("That effect isn't on \(t == .all ? "any clip" : "this clip").") }
            return "Removed \(plural(n, "effect"))."
        case .removeTransitionEffect(let n, let type):
            let c = clips(comp)
            guard n >= 1, n < c.count else { throw AssistantError.noSuchClip(n, count: max(0, c.count - 1)) }
            var removed = 0
            for l in [c[n - 1], c[n]] {
                guard let k = comp.index(of: l.id), !comp.layers[k].isLocked else { continue }
                let before = comp.layers[k].effects.count
                comp.layers[k].effects.removeAll { $0.type == type }
                removed += before - comp.layers[k].effects.count
            }
            guard removed > 0 else { throw AssistantError.nothingToChange("There is no \(EffectCatalog[type]?.title ?? type) around transition \(n).") }
            return "Removed \(EffectCatalog[type]?.title ?? type) from the clips around transition \(n)."
        case .scaleEffect(let t, let type, let factor):
            guard let d = EffectCatalog[type], let key = d.parameters.first else { throw AssistantError.notUnderstood }
            let idx = try ids(t, comp)
            var changed = 0
            for k in idx { for e in comp.layers[k].effects.indices where comp.layers[k].effects[e].type == type {
                let v = comp.layers[k].effects[e].parameters[key.id] ?? AnimatedValue(key.defaultValue)
                comp.layers[k].effects[e].parameters[key.id] = v.mapValues { min(max($0 * factor, key.range.lowerBound), key.range.upperBound) }
                changed += 1
            } }
            if changed == 0 {
                guard factor > 1 else { throw AssistantError.nothingToChange("There is no \(d.title) to reduce.") }
                for k in idx { comp.layers[k].effects.append(d.make()) }
                return "Added \(d.title) to \(plural(idx.count, "clip"))."
            }
            return "\(factor > 1 ? "Strengthened" : "Reduced") \(d.title) on \(plural(changed, "effect"))."
        case .motionBlur(let t, let on, let shutter):
            let i = try ids(t, comp)
            for k in i { comp.layers[k].motionBlur = on; comp.layers[k].shutterAngle = shutter }
            return on ? "Turned on motion blur (\(Int(shutter))° shutter) for \(plural(i.count, "clip"))." : "Turned off motion blur."
        case .smoothVelocity(let t):
            var n = 0
            for k in try ids(t, comp) {
                if var r = comp.layers[k].timeRemap, r.isAnimated { r.setAllCurves(.easyEase); comp.layers[k].timeRemap = r; n += 1 }
                for q in [TransformProperty.positionX, .positionY, .scale, .rotation] where comp.layers[k].transform[q].isAnimated {
                    comp.layers[k].transform[q].setAllCurves(.easyEase); n += 1
                }
                if comp.layers[k].interpolation == .nearest { comp.layers[k].interpolation = .blend }
            }
            guard n > 0 else { throw AssistantError.nothingToChange("No clip has velocity or motion keyframes yet. Try “add velocity” first.") }
            return "Eased \(plural(n, "curve"))."
        case .velocity(let t, let preset):
            var n = 0
            for k in try ids(t, comp) { if case .video = comp.layers[k].content { try comp.applyVelocity(comp.layers[k].id, preset); comp.layers[k].interpolation = .opticalFlow; n += 1 } }
            guard n > 0 else { throw AssistantError.nothingToChange("Velocity needs video clips.") }
            return "Applied \(preset.title) velocity to \(plural(n, "clip"))."
        case .speed(let t, let factor):
            let list = try ids(t, comp).map { comp.layers[$0].id }
            for id in list { let s = comp.layer(id)!.speed; try comp.setSpeed(id, s * factor, ripple: true) }
            return "Changed speed on \(plural(list.count, "clip"))."
        case .replaceClip(let n, let asset):
            let k = try ids(.clip(n), comp)[0]
            guard let a = p.asset(asset), a.kind != .audio else { throw AssistantError.needs("That footage is no longer in the project.") }
            comp.layers[k].replaceMedia(with: a, targetColor: p.blueprint.flatMap { b in comp.layers[k].referenceShot.flatMap { b.shots.indices.contains($0) ? b.shots[$0].color : nil } })
            return "Replaced clip \(n) with \(a.name)."
        case .deleteClip(let n):
            let k = try ids(.clip(n), comp)[0]
            try comp.delete(comp.layers[k].id, ripple: true)
            return "Removed clip \(n) and closed the gap."
        case .pulse(let type, let at):
            let frames: [Int]
            switch at {
            case .beats: frames = comp.markers.filter { $0.kind == .beat }.map(\.frame)
            case .drops: frames = comp.markers.filter { $0.kind == .drop }.map(\.frame)
            }
            guard !frames.isEmpty else { throw AssistantError.needs("No \(at.rawValue) have been detected yet. Run beat detection in the Audio Studio first.") }
            let n = pulse(type, frames, &comp)
            guard n > 0 else { throw AssistantError.nothingToChange("None of the \(at.rawValue) fall on an unlocked clip.") }
            return "Added \(type == "zoom" ? "a zoom" : EffectCatalog[type]?.title ?? type) on \(plural(n, at == .beats ? "beat" : "drop"))."
        case .matchReferenceColor:
            guard let bp = p.blueprint else { throw AssistantError.needs("This project has no analysed reference to match.") }
            var n = 0
            for k in try ids(.all, comp) {
                guard let s = comp.layers[k].referenceShot, bp.shots.indices.contains(s), let a = p.asset(comp.layers[k].content.assetID),
                      let d = a.descriptors.min(by: { abs($0.start - comp.layers[k].sourceStart) < abs($1.start - comp.layers[k].sourceStart) }) else { continue }
                var e = Reconstructor.colorMatch(from: d, to: bp.shots[s].color)
                e.parameters["amount"] = AnimatedValue(1)
                comp.layers[k].effects.removeAll { $0.type == "colorMatch" }
                comp.layers[k].effects.insert(e, at: 0)
                n += 1
            }
            guard n > 0 else { throw AssistantError.needs("Import and match replacement footage first.") }
            return "Matched \(plural(n, "clip")) to the reference's measured colour."
        case .preset(let name):
            guard let pr = EffectPreset.builtIn.first(where: { $0.name == name }) else { throw AssistantError.notUnderstood }
            var l = Layer(name: pr.name, content: .adjustment, durationFrames: comp.durationFrames)
            l.effects = pr.effects.map { var e = $0; e.id = UUID(); return e }
            comp.layers.append(l)
            return "Added the \(pr.name) look on an adjustment layer."
        case .transition(let after, let kind):
            let c = clips(comp)
            let cuts = after.map { [$0] } ?? Array(1..<max(1, c.count))
            var n = 0
            for k in cuts where k < c.count {
                // Only meaningful where the clips actually touch.
                guard abs(c[k].startFrame - c[k - 1].endFrame) <= 1 else { continue }
                try TransitionBuilder.apply(kind, to: &comp, outgoing: c[k - 1].id, incoming: c[k].id, frames: Int(comp.frameRate * 0.35)); n += 1
            }
            guard n > 0 else { throw AssistantError.nothingToChange("There are no neighbouring clips there to join.") }
            return "Added \(plural(n, kind.title.lowercased() + " transition"))."
        case .text(let string, let speech, let frame):
            var f = frame
            if speech {
                guard let v = comp.layers.filter(\.isVoiceover).min(by: { $0.startFrame < $1.startFrame }) else { throw AssistantError.needs("Record or import a voiceover first.") }
                f = v.startFrame
                if string.isEmpty {
                    guard let k = comp.layers.firstIndex(where: { if case .text = $0.content { true } else { false } }) else { throw AssistantError.needs("Add some text first, or put the words in quotes.") }
                    comp.layers[k].startFrame = f
                    return "Moved the text to start with the voiceover."
                }
            }
            var l = Layer(name: string, content: .text(TextSpec(string)), startFrame: f, durationFrames: max(1, min(comp.frame(3), comp.durationFrames - f)))
            l.transform.opacity = AnimatedValue(keyframes: [Keyframe(0, 0, .easeOut), Keyframe(comp.frameRate * 0.3, 100, .hold)])
            l.transform.scale = AnimatedValue(keyframes: [Keyframe(0, 90, .easeOut), Keyframe(comp.frameRate * 0.5, 100, .hold)])
            comp.layers.append(l)
            return "Added the text “\(string)”."
        case .cinematicEnding:
            guard let last = clips(comp).last, let k = comp.index(of: last.id), !comp.layers[k].isLocked else { throw AssistantError.nothingToChange("There is no unlocked final clip.") }
            let n = Double(last.durationFrames - 1), fade = min(n, comp.frameRate * 1.2)
            let s = last.transform.scale.value(at: 0)
            comp.layers[k].transform.scale = AnimatedValue(keyframes: [Keyframe(0, s, .easeOut), Keyframe(n, s * 1.15, .linear)])
            var out = Layer(name: "Fade to black", content: .solid(.black), startFrame: last.endFrame - Int(fade), durationFrames: Int(fade))
            out.transform.opacity = AnimatedValue(keyframes: [Keyframe(0, 0, .easeIn), Keyframe(max(1, fade - 1), 100, .hold)])
            comp.layers.append(out)
            for j in comp.layers.indices { if case .audio = comp.layers[j].content, !comp.layers[j].isVoiceover { comp.layers[j].fadeOutFrames = max(comp.layers[j].fadeOutFrames, Int(fade * 1.5)) } }
            return "Added a slow push-in, a fade to black and a music fade-out."
        case .musicVolume(let f):
            var n = 0
            for j in comp.layers.indices { if case .audio = comp.layers[j].content, !comp.layers[j].isVoiceover { comp.layers[j].volume = comp.layers[j].volume.mapValues { min(200, $0 * f) }; n += 1 } }
            guard n > 0 else { throw AssistantError.nothingToChange("There is no music layer.") }
            return f > 1 ? "Raised the music." : "Lowered the music."
        case .glowColor(let t, let names):
            let colors = names.compactMap { n in colorNames.first { $0.0 == n }?.1 }
            guard !colors.isEmpty, let d = EffectCatalog["deepBloom"] else { throw AssistantError.notUnderstood }
            let idx = try ids(t, comp)
            for k in idx {
                let l = comp.layers[k], old = l.effects.first { $0.type == "glow" || $0.type == "deepBloom" }
                var e = d.make(["threshold": 0.5, "radius": Double(comp.width) * 0.2])
                e.parameters["intensity"] = old?.parameters["intensity"]?.mapValues { max($0, 0) } ?? AnimatedValue(1)
                for (c, key) in ["tintR", "tintG", "tintB"].enumerated() {
                    if colors.count == 1 { e.parameters[key] = AnimatedValue(colors[0][c]) } else {
                        // Two colours take turns, one second each.
                        let step = comp.frameRate, n = max(2, Int((Double(l.durationFrames) / step).rounded(.up)) + 1)
                        e.parameters[key] = AnimatedValue(keyframes: (0..<n).map { Keyframe(Double($0) * step, colors[$0 % colors.count][c], .easyEase) })
                    }
                }
                comp.layers[k].effects.removeAll { $0.type == "glow" || $0.type == "deepBloom" }
                comp.layers[k].effects.append(e)
            }
            return "Made the glow \(names.joined(separator: " and ")) on \(plural(idx.count, "clip"))."
        case .matchBrightness:
            let measured = try ids(.all, comp).compactMap { k -> (Int, Double)? in
                guard let a = p.asset(comp.layers[k].content.assetID), let d = a.descriptors.min(by: { abs($0.start - comp.layers[k].sourceStart) < abs($1.start - comp.layers[k].sourceStart) }) else { return nil }
                return (k, d.luma)
            }
            guard measured.count > 1 else { throw AssistantError.needs("Matching brightness needs at least two analysed clips.") }
            let target = median(measured.map(\.1))
            var n = 0
            for (k, luma) in measured {
                let stops = min(max(log2(max(target, 0.04) / max(luma, 0.04)), -1.5), 1.5)
                guard abs(stops) > 0.1 else { continue }
                if let e = comp.layers[k].effects.firstIndex(where: { $0.type == "colorGrade" }) { comp.layers[k].effects[e].parameters["exposure"] = AnimatedValue(stops) }
                else { comp.layers[k].effects.insert(EffectCatalog["colorGrade"]!.make(["exposure": stops]), at: 0) }
                n += 1
            }
            guard n > 0 else { throw AssistantError.nothingToChange("The clips already have the same brightness.") }
            return "Matched the brightness of \(plural(n, "clip"))."
        case .transitionsOnBeats(let kind):
            let beats = comp.markers.filter { $0.kind == .beat }.map(\.frame)
            guard !beats.isEmpty else { throw AssistantError.needs("No beats have been detected yet. Say “detect the beats” first.") }
            let gap = max(6, comp.frame(0.45))
            for l in clips(comp) where !l.isLocked {
                var id = l.id, last = l.startFrame
                for b in beats where b - last >= gap && l.endFrame - b >= gap { id = try comp.split(id, at: b); last = b }
            }
            let c = clips(comp)
            var n = 0
            for k in 1..<max(1, c.count) where abs(c[k].startFrame - c[k - 1].endFrame) <= 1 && beats.contains(where: { abs($0 - c[k].startFrame) <= 2 }) && !c[k].isLocked && !c[k - 1].isLocked {
                try TransitionBuilder.apply(kind, to: &comp, outgoing: c[k - 1].id, incoming: c[k].id, frames: Int(comp.frameRate * 0.3)); n += 1
            }
            guard n > 0 else { throw AssistantError.nothingToChange("No beat falls inside an unlocked clip.") }
            return "Cut to the beat with \(plural(n, kind.title.lowercased() + " transition"))."
        case .referenceTransitions:
            guard let bp = p.blueprint, !bp.shots.isEmpty else { throw AssistantError.needs("This project has no analysed reference to take the timing from.") }
            let list = clips(comp).filter { !$0.isLocked }
            guard !list.isEmpty else { throw AssistantError.nothingToChange("There are no unlocked clips to change.") }
            let k = comp.frameRate / bp.frameRate
            var at = list[0].startFrame, short = 0
            for (i, l) in list.enumerated() {
                guard let j = comp.index(of: l.id) else { continue }
                let want = max(2, Int((Double(bp.shots[i % bp.shots.count].length) * k).rounded()))
                var length = want
                if case .video(let id) = l.content, let a = p.asset(id), l.timeRemap == nil, l.speed > 0 { length = max(2, min(want, Int((a.duration - l.sourceStart) / l.speed * comp.frameRate))) }
                if length < want { short += 1 }
                comp.layers[j].startFrame = at; comp.layers[j].durationFrames = length; at += length
            }
            var n = 0
            for i in 1..<max(1, list.count) {
                let t = bp.transitions.first { $0.frame == bp.shots[i % bp.shots.count].startFrame && $0.kind != .cut }
                guard let t else { continue }
                try TransitionBuilder.apply(t.kind, to: &comp, outgoing: list[i - 1].id, incoming: list[i].id, frames: max(2, Int(Double(t.length) * k)), angle: t.angle); n += 1
            }
            comp.durationFrames = max(1, comp.layers.filter { l in list.contains { $0.id == l.id } }.map(\.endFrame).max() ?? comp.durationFrames)
            return "Timed \(plural(list.count, "clip")) like the reference and added \(plural(n, "transition"))." + (short > 0 ? " \(plural(short, "clip")) stayed shorter because the footage ran out." : "")
        case .autoEdit(let name):
            guard let style = EditStyle.builtIn.first(where: { $0.name == name }) else { throw AssistantError.notUnderstood }
            let footage = p.assets.filter { ($0.kind == .video || $0.kind == .image) && $0.id != p.referenceAssetID }
            let song = comp.layers.first { if case .audio = $0.content { !$0.isVoiceover } else { false } }
            var o = AutoEditOptions()
            o.width = comp.width; o.height = comp.height; o.frameRate = comp.frameRate
            let made = try AutoEditor.make(style, assets: footage, music: p.asset(song?.content.assetID), audio: p.audioAnalysis[song?.content.assetID?.uuidString ?? ""], options: o)
            var next = made.composition
            next.id = comp.id; next.name = comp.name
            comp = next
            return "Made a “\(name)” edit. " + made.notes.joined(separator: " ")
        case .task(let t, _):
            // Reached only when the app has not run the measurement.
            throw AssistantError.needs("“\(t.rawValue)” needs the clip to be analysed on this device first.")
        case .duckMusic(let on):
            guard comp.layers.contains(where: \.isVoiceover) else { throw AssistantError.needs("Record or import a voiceover first.") }
            for j in comp.layers.indices { if case .audio = comp.layers[j].content, !comp.layers[j].isVoiceover { comp.layers[j].ducksUnderVoice = on } }
            return on ? "Music now lowers while the voiceover speaks." : "Music ducking is off."
        }
    }

    /// Writes one effect per clip whose strength spikes at each moment.
    static func pulse(_ type: String, _ frames: [Int], _ comp: inout Composition) -> Int {
        let peaks: [String: (String, Double)] = ["shake": ("amplitude", Double(comp.width) * 0.035), "exposureFlash": ("amount", 0.55), "glow": ("intensity", 1.6),
                                                 "rgbSplit": ("amount", Double(comp.width) * 0.015), "glitch": ("amount", 0.6), "zoomBlur": ("amount", 0.25)]
        let decay = max(3, comp.frameRate * 0.28)
        var hit = Set<Int>()
        for l in clips(comp) {
            guard let k = comp.index(of: l.id), !comp.layers[k].isLocked else { continue }
            let inside = frames.filter { l.contains(Double($0)) }.map { Double($0 - l.startFrame) }.sorted()
            guard !inside.isEmpty else { continue }
            func track(_ rest: Double, _ peak: Double) -> AnimatedValue {
                var keys: [Keyframe] = []
                if inside[0] > 0 { keys.append(Keyframe(0, rest, .hold)) }
                for (i, f) in inside.enumerated() {
                    keys.append(Keyframe(f, peak, .exponentialOut))
                    let end = f + decay
                    if i + 1 >= inside.count || end < inside[i + 1] { keys.append(Keyframe(end, rest, .hold)) }
                }
                return AnimatedValue(keyframes: keys)
            }
            if type == "zoom" {
                let s = comp.layers[k].transform.scale, t = track(1, 1.12)
                if s.isAnimated {
                    // Multiply into the existing motion, resampled so both survive.
                    comp.layers[k].transform.scale = CurveFitting.fit((0..<l.durationFrames).map { s.value(at: Double($0)) * t.value(at: Double($0)) }, tolerance: 0.6, maxKeys: 40)
                } else { comp.layers[k].transform.scale = t.mapValues { $0 * s.base } }
            } else if let (key, peak) = peaks[type], var e = EffectCatalog[type]?.make() {
                e.parameters[key] = track(0, peak)
                if type == "shake" { e.parameters["rotation"] = track(0, 1.5) }
                comp.layers[k].effects.append(e)
            } else { return 0 }
            inside.forEach { hit.insert(Int($0) + l.startFrame) }
        }
        return hit.count
    }
}

extension Layer {
    /// Swaps footage while keeping timing, keyframes and effects.
    public mutating func replaceMedia(with a: MediaAsset, sourceStart start: Double = 0, targetColor: ColorStats? = nil) {
        let old = sourceStart
        content = a.kind == .image ? .image(assetID: a.id) : .video(assetID: a.id)
        name = referenceShot.map { "Clip \($0 + 1) · \(a.name)" } ?? a.name
        sourceStart = start
        timeRemap = a.kind == .video ? timeRemap?.mapValues { min(max(0, $0 - old + start), max(0, a.duration)) } : nil
        let d = a.descriptors.min { abs($0.start - start) < abs($1.start - start) }
        focusX = d?.subjectX ?? 0.5; focusY = d?.subjectY ?? 0.5
        if let i = effects.firstIndex(where: { $0.type == "colorMatch" }) {
            // A grade computed for the old footage would be wrong for the new.
            if let d, let targetColor { effects[i] = Reconstructor.colorMatch(from: d, to: targetColor) } else { effects.remove(at: i) }
        } else if let d, let targetColor { effects.insert(Reconstructor.colorMatch(from: d, to: targetColor), at: 0) }
    }
}
