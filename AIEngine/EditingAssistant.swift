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
            let kinds: [(String, TransitionKind)] = [("crossfade", .crossfade), ("dissolve", .crossfade), ("fade", .crossfade), ("flash", .flash), ("zoom", .zoom), ("whip", .whip), ("spin", .spin), ("glitch", .glitch), ("black", .dipToBlack)]
            if let k = kinds.first(where: { s.contains($0.0) })?.1 { return [.transition(after: clip, k)] }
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
