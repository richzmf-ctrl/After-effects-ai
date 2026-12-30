import Foundation

/// What the user can turn up or down before pressing “Make the edit”.
/// Every amount is a multiplier: 1 is the style as designed, 0 switches it off.
public struct AutoEditOptions: Codable, Equatable, Sendable {
    public enum Quality: String, Codable, Sendable, CaseIterable {
        case draft, balanced, best
        public var title: String { switch self { case .draft: "Draft"; case .balanced: "Balanced"; case .best: "Best" } }
        public var note: String {
            switch self {
            case .draft: "Repeats frames in slow motion. Fastest to play and export."
            case .balanced: "Blends frames in slow motion."
            case .best: "Creates new in-between frames with optical flow where the style asks for it."
            }
        }
    }
    /// Seconds; nil uses the style's own length, capped by the music.
    public var duration: Double?
    /// Nil keeps the style's frame size.
    public var width: Int?, height: Int?
    public var frameRate: Double?
    public var intensity = 1.0
    public var shake = 1.0, glow = 1.0, velocity = 1.0
    public var transitionFrequency = 1.0
    /// 0 reacts to the strongest beats only, 1 also to smaller hits between beats.
    public var beatSensitivity = 0.5
    public var motionBlur = 1.0
    public var color = 1.0
    public var clipLength = 1.0
    public var matchesBrightness = true
    public var tracksSubject = true
    public var quality = Quality.best
    public var seed: UInt64 = 1
    /// Seconds into the song; nil picks the part leading into the strongest drop.
    public var musicStart: Double?
    /// Words shown over the opening, styled with `titleStyle` from the typography presets.
    public var title = ""
    public var titleStyle = "Condensed – word pop"
    public init() {}
}

public enum AutoEditError: Error, Equatable, LocalizedError {
    case noFootage
    public var errorDescription: String? { "Add at least one video or photo first." }
}

/// Builds a finished, fully editable composition from footage, music and a style.
///
/// It is a rule-based editor: it uses measured beats, motion, faces and brightness
/// and the style's data, and the same seed always gives the same edit.
public enum AutoEditor {
    public struct Result: Sendable {
        public var composition: Composition
        public var plan: ReferenceBlueprint
        /// Plain statements of what was done, for the summary screen.
        public var notes: [String]
    }

    public static let rigName = "Beat rig", lookName = "Look", edgeName = "Edge treatment", hitName = "Beat effects", titleName = "Title"

    public static func make(_ base: EditStyle, assets: [MediaAsset], music: MediaAsset? = nil, audio: AudioBlueprint? = nil, options o: AutoEditOptions = .init()) throws -> Result {
        let pool = assets.filter { $0.kind != .audio }
        guard !pool.isEmpty else { throw AutoEditError.noFootage }
        let style = tuned(base, o)
        var notes: [String] = []

        // Music: length and starting point.
        let song = max(audio?.duration ?? 0, music?.duration ?? 0)
        var duration = max(1, min(o.duration ?? base.defaultDuration, 600))
        if song > 1 { duration = min(duration, song) }
        let offset = song > 1 ? min(max(0, o.musicStart ?? bestStart(audio, duration: duration, lead: base.phrase?.intro ?? 0.35)), max(0, song - duration)) : 0
        let heard = audio.map { window($0, from: offset, length: duration, sensitivity: o.beatSensitivity) }

        let plan = style.plan(duration: duration, audio: heard, seed: o.seed)
        let picks = choose(plan, assets: pool, seed: o.seed)
        var r = ReconstructionOptions()
        r.matchColor = false; r.matchSpeed = false; r.includeText = false; r.includeLetterbox = false; r.includeSplits = false
        r.transitionStrength = style.transitionStrength
        var comp = Reconstructor.build(plan, assignments: picks, assets: assets.filter { $0.id != music?.id } + [music].compactMap { $0 }, audioAssetID: music?.id, options: r)
        comp.name = "\(base.name) edit"
        let joins = plan.transitions.filter { $0.kind != .cut }.count
        notes.append("\(plan.shots.count) clip\(plan.shots.count == 1 ? "" : "s") from \(Set(picks.map(\.assetID)).count) file\(Set(picks.map(\.assetID)).count == 1 ? "" : "s"), \(joins) transition\(joins == 1 ? "" : "s").")

        dressClips(&comp, style, o, picks: picks, assets: pool, beats: heard?.beats ?? [])
        Reconstructor.addSplits(to: &comp, plan, assets: pool)
        let hits = beatFrames(heard, plan)
        addRig(&comp, style, hits)
        addOverlays(&comp, style)
        addBeatEffects(&comp, style, hits)
        addLook(&comp, style)
        addFrame(&comp, style, o)

        if music != nil, let k = comp.layers.firstIndex(where: { $0.name == "Music" }) {
            comp.layers[k].sourceStart = offset
            comp.layers[k].fadeInFrames = max(comp.layers[k].fadeInFrames, offset > 0.05 ? comp.frame(0.15) : 0)
            comp.layers[k].fadeOutFrames = max(comp.layers[k].fadeOutFrames, comp.frame(max(0.4, style.fadeOut)))
        }
        if let heard, !heard.beats.isEmpty {
            let on = plan.shots.dropFirst().filter { s in heard.beats.contains { abs($0 - Double(s.startFrame) / plan.frameRate) < 1.5 / plan.frameRate } }.count
            notes.append("\(Int(audio!.bpm.rounded())) BPM, \(on) of \(plan.shots.count - 1) cuts on a beat.")
            if offset > 0.05 { notes.append(String(format: "Music starts at %d:%02d so the drop lands inside the edit.", Int(offset) / 60, Int(offset) % 60)) }
        } else if music != nil {
            notes.append("No steady beat was found in the music, so the style's own rhythm was used.")
        } else {
            notes.append("No music was added, so the style's own rhythm was used.")
        }
        if let p = style.phrase, !p.steps.isEmpty {
            let t = p.start(duration: duration, audio: heard)
            notes.append(String(format: "A pattern of %d steps repeats every %.0f beats from %d:%04.1f on.", p.steps.count, p.beats, Int(t) / 60, t.truncatingRemainder(dividingBy: 60)))
        }
        if !style.beatHits.isEmpty { notes.append("\(hits.count) hits with \(style.beatHits.count) kinds of beat movement.") }
        if pool.contains(where: { $0.descriptors.isEmpty }) { notes.append("Some footage was not analysed, so its best moments could not be chosen.") }
        return Result(composition: comp, plan: plan, notes: notes)
    }

    // MARK: Style adjustments

    /// Applies the user's amounts to the style itself, so the tuned version can also be saved.
    public static func tuned(_ base: EditStyle, _ o: AutoEditOptions) -> EditStyle {
        var s = base
        let k = min(max(o.intensity, 0), 2)
        if let w = o.width, let h = o.height, w > 0, h > 0 { s.width = w; s.height = h }
        if let f = o.frameRate, f > 0 { s.frameRate = f }
        s.clipLengths = s.clipLengths.map { max(0.2, $0 * max(0.25, o.clipLength)) }
        s.transitionStrength *= 0.5 + 0.5 * k

        // Share of real transitions against hard cuts.
        let total = s.transitions.values.reduce(0, +), cut = s.transitions["cut", default: 0]
        if total > 0 {
            let share = (total - cut) / total, f = max(0, o.transitionFrequency), wanted = min(1, f <= 1 ? share * f : share + (1 - share) * (f - 1))
            if share > 0 { s.transitions = s.transitions.mapValues { $0 / (total - cut) * wanted } }
            s.transitions["cut"] = 1 - (share > 0 ? wanted : 0)
        }
        if var p = s.phrase {
            // Its rhythm belongs to the beat, so it only ever doubles or halves.
            if o.clipLength > 1.41 { p = p.stretched(2) } else if o.clipLength < 0.71 { p = p.stretched(0.5) }
            let f = max(0, o.transitionFrequency)
            var kept = 0.0, seen = 0.0
            for i in p.steps.indices {
                p.steps[i].flash = min(1, p.steps[i].flash * k * o.glow)
                if p.steps[i].kind == .cut { continue }
                seen += 1
                if f >= 1 || kept < (seen * f).rounded() { kept += 1 } else { p.steps[i].transition = TransitionKind.cut.rawValue }
            }
            s.phrase = p
        }
        // Velocity: distance from constant speed.
        let v = max(0, o.velocity) * (0.4 + 0.6 * k)
        s.speedProfiles = s.speedProfiles.map { p in
            let mean = p.reduce(0, +) / Double(p.count)
            return p.map { max(0.05, 1 + ($0 / max(mean, 1e-6) - 1) * v) }
        }
        if v == 0 { s.speedProfiles = [] }

        let glows: Set<EditStyle.BeatHit.Move> = [.glow, .flash]
        s.beatHits = s.beatHits.compactMap { h in
            var h = h
            h.amount *= k * (h.move == .shake ? o.shake : glows.contains(h.move) ? o.glow : 1)
            return h.amount > 0.02 ? h : nil
        }
        let light: Set = ["glow", "deepBloom", "starGlow", "edgeGlow", "halation", "volumetricBeams", "anamorphicFlare", "lightLeak", "sapphireGlow"], gradeSuites: Set = ["Color", "ZMF Cinematic Looks", "ZMF Film Lab"]
        func scaled(_ list: [EditStyle.EffectHabit]) -> [EditStyle.EffectHabit] {
            list.compactMap { e in
                guard let d = EffectCatalog[e.type] else { return nil }
                let amount = light.contains(e.type) ? o.glow * k : e.type == "shake" ? o.shake * k : gradeSuites.contains(d.category) || gradeSuites.contains(d.suite) ? o.color * (0.5 + 0.5 * k) : k
                guard amount > 0.02 else { return nil }
                var out = e
                out.parameters = PresetLibrary.scaled(d.make(e.parameters), amount).parameters.mapValues(\.base)
                return out
            }
        }
        s.look = scaled(s.look); s.edges = scaled(s.edges); s.effects = s.effects.filter { $0.type != "shake" || o.shake > 0 }
        s.skew *= k
        s.shutterAngle = min(720, s.shutterAngle * max(0, o.motionBlur))
        s.motions = s.motions.map { m in
            EditStyle.MotionTemplate(x: m.x.mapValues { $0 * k }, y: m.y.mapValues { $0 * k }, scale: m.scale.mapValues { 1 + ($0 - 1) * k }, rotation: m.rotation.mapValues { $0 * k })
        }
        if !o.tracksSubject { s.framing = EditStyle.Framing(centersSubject: false, zoomsToSubject: false) }
        switch o.quality {
        case .draft: s.interpolation = .nearest
        case .balanced: if s.interpolation == .opticalFlow { s.interpolation = .blend }
        case .best: break
        }
        return s
    }

    // MARK: Music

    /// Puts the strongest drop `lead` of the way in.
    static func bestStart(_ a: AudioBlueprint?, duration: Double, lead: Double = 0.35) -> Double {
        guard let a, a.duration > duration + 2, let drop = a.drops.max(by: { $0.strength < $1.strength }) else { return 0 }
        let wanted = drop.time - duration * lead
        guard wanted > 0 else { return 0 }
        // Begin on a beat, a hair early so its attack is heard.
        return max(0, (a.beats.min { abs($0 - wanted) < abs($1 - wanted) } ?? wanted) - 0.02)
    }

    static func window(_ a: AudioBlueprint, from start: Double, length: Double, sensitivity: Double) -> AudioBlueprint {
        var out = a
        func shifted(_ e: [AudioEvent]) -> [AudioEvent] { e.map { AudioEvent(time: $0.time - start, strength: $0.strength) }.filter { $0.time >= 0 && $0.time < length } }
        out.duration = length
        out.onsets = shifted(a.onsets); out.bassHits = shifted(a.bassHits); out.drops = shifted(a.drops)
        out.beats = a.beats.map { $0 - start }.filter { $0 >= 0 && $0 < length }
        out.quietSections = a.quietSections.map { TimeSpan(start: max(0, $0.start - start), end: min(length, $0.end - start)) }.filter { $0.end > $0.start }
        out.fadeIn = 0; out.fadeOut = 0
        if sensitivity < 0.34 {
            let strong = out.beats.filter { b in (out.bassHits + out.drops).contains { abs($0.time - b) < 0.09 && $0.strength > 0.5 } }
            out.beats = strong.count >= 4 ? strong : out.beats.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        } else if sensitivity > 0.75 {
            let level = median(out.onsets.map(\.strength))
            for e in out.onsets where e.strength > level && out.beats.allSatisfy({ abs($0 - e.time) > 0.14 }) { out.beats.append(e.time) }
            out.beats.sort()
        }
        return out
    }

    /// Frames that count as hits: the beats, or the cuts when there is no beat.
    static func beatFrames(_ a: AudioBlueprint?, _ plan: ReferenceBlueprint) -> [Int] {
        let beats = (a?.beats ?? []).map { Int(($0 * plan.frameRate).rounded()) }.filter { $0 > 0 && $0 < plan.frameCount - 1 }
        return beats.count > 1 ? beats : plan.shots.dropFirst().map(\.startFrame)
    }

    // MARK: Footage

    /// Picks a moment for every shot: lively footage where the music is strong, calm
    /// footage where it is quiet, no repeats while unused footage remains, and
    /// roughly the order in which the files were added.
    static func choose(_ plan: ReferenceBlueprint, assets: [MediaAsset], seed: UInt64) -> [ClipAssignment] {
        var rng = SplitMix(seed: seed ^ 0xC11B)
        let busiest = max(assets.flatMap(\.descriptors).map(\.motion).max() ?? 0, 1e-6)
        var out: [ClipAssignment] = [], uses: [UUID: Int] = [:], taken: [UUID: [(Double, Double)]] = [:]
        for (i, shot) in plan.shots.enumerated() {
            let from = Double(shot.startFrame) / plan.frameRate, to = Double(shot.endFrame) / plan.frameRate, need = to - from
            var energy = 0.5
            if let a = plan.audio {
                if a.quietSections.contains(where: { $0.start < to && from < $0.end }) { energy = 0.15 }
                if a.drops.contains(where: { $0.time > from - 0.1 && $0.time < to }) { energy = 1 }
            }
            var best: (ClipAssignment, Double)?
            for (n, a) in assets.enumerated() {
                for d in a.descriptors.isEmpty ? [ShotDescriptor()] : a.descriptors {
                    let known = !a.descriptors.isEmpty
                    let start = a.kind == .image ? 0 : max(0, min(d.start, a.duration - need))
                    var cost = 1.2 * Double(uses[a.id, default: 0]) * Double(assets.count > 1 ? 1 : 0)
                    if a.kind == .video, (taken[a.id] ?? []).contains(where: { start < $0.1 - 0.05 && $0.0 < start + need - 0.05 }) { cost += 0.9 }
                    if out.last?.assetID == a.id, assets.count > 1 { cost += 1 }
                    cost += 0.35 * abs(Double(n) / Double(assets.count) - Double(i % max(1, assets.count)) / Double(assets.count))
                    if known {
                        cost += 0.4 * abs(energy - (a.kind == .image ? 0.3 : (d.motion / busiest).squareRoot()))
                        if d.hasFace { cost -= 0.15 }
                        // Fades to black and blown-out frames make poor shots.
                        if d.luma < 0.06 || d.luma > 0.95 { cost += 1.5 }
                    }
                    if a.kind == .video, a.duration < need { cost += 0.5 * (1 - a.duration / need) }
                    cost += 0.1 * rng.unit()
                    if cost < best?.1 ?? .infinity { best = (ClipAssignment(shot: i, assetID: a.id, sourceStart: start, descriptor: known ? d : nil), cost) }
                }
            }
            guard let b = best?.0 else { continue }
            out.append(b); uses[b.assetID, default: 0] += 1; taken[b.assetID, default: []].append((b.sourceStart, b.sourceStart + need))
        }
        return out
    }

    /// Speed, framing, brightness, slant and motion blur of the individual clips.
    private static func dressClips(_ comp: inout Composition, _ style: EditStyle, _ o: AutoEditOptions, picks: [ClipAssignment], assets: [MediaAsset], beats: [Double]) {
        let byID = Dictionary(assets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), target = median(picks.compactMap { $0.descriptor?.luma })
        var rng = SplitMix(seed: o.seed ^ 0x5EED)
        for k in comp.layers.indices {
            guard let shot = comp.layers[k].referenceShot, let pick = picks.first(where: { $0.shot == shot }), let asset = byID[pick.assetID] else { continue }
            var l = comp.layers[k]
            let n = l.durationFrames
            if asset.kind == .video, n > 1 {
                let seconds = Double(n) / comp.frameRate, profile = style.speedProfiles.isEmpty ? [1.0] : style.speedProfiles[shot % style.speedProfiles.count]
                let backwards = style.alternatesDirection ? shot % 2 == 1 : rng.unit() < style.reverseShare
                let start = Double(l.startFrame) / comp.frameRate, inside = beats.filter { $0 > start - 1 && $0 < start + seconds + 1 }
                func speed(_ t: Double) -> Double {
                    var x = t
                    if style.rampsEachBeat, inside.count > 1 {
                        let now = start + t * seconds
                        if let i = inside.lastIndex(where: { $0 <= now }), i + 1 < inside.count { x = (now - inside[i]) / (inside[i + 1] - inside[i]) }
                    }
                    let p = min(max(x, 0), 1) * Double(profile.count - 1), i = min(Int(p), max(0, profile.count - 2))
                    var v = profile.count > 1 ? profile[i] + (profile[i + 1] - profile[i]) * (p - Double(i)) : 1
                    if style.boomerang, seconds > 0.7 { let s = min(max((t - 0.45) / 0.1, 0), 1); v *= 1 - 2 * s * s * (3 - 2 * s) }
                    return v * style.averageSpeed * (backwards ? -1 : 1)
                }
                let plain = style.speedProfiles.isEmpty && !backwards && !style.boomerang && asset.duration >= seconds * style.averageSpeed
                if plain {
                    l.speed = style.averageSpeed
                    l.sourceStart = max(0, min(l.sourceStart, asset.duration - seconds * style.averageSpeed))
                } else {
                    l.timeRemap = Velocity.signedRemap(frames: n, frameRate: comp.frameRate, sourceStart: l.sourceStart + (backwards ? seconds * style.averageSpeed : 0),
                                                       bounds: 0...max(0, asset.duration - 1 / max(asset.frameRate, 24)), speed: speed)
                }
                if !plain || style.averageSpeed != 1 { l.interpolation = style.interpolation }
            }
            if !style.framing.centersSubject { l.focusX = 0.5; l.focusY = 0.5 }
            else if style.framing.zoomsToSubject, let d = pick.descriptor, let x = d.subjectX, let y = d.subjectY {
                // Scale around the subject. Its place in the frame follows the same crop as the clip.
                let w = Double(comp.width), h = Double(comp.height), s = max(w / Double(max(asset.width, 1)), h / Double(max(asset.height, 1)))
                func anchor(_ at: Double, _ size: Double, _ frame: Double) -> Double {
                    let room = max(0, (size - frame) / 2), crop = min(max((0.5 - at) * size, -room), room)
                    return min(max((at - 0.5) * size + crop, -0.38 * frame), 0.38 * frame)
                }
                let ax = anchor(x, Double(asset.width) * s, w), ay = anchor(y, Double(asset.height) * s, h)
                l.transform.anchorX = AnimatedValue(ax); l.transform.anchorY = AnimatedValue(ay)
                l.transform.positionX = l.transform.positionX.mapValues { $0 + ax }; l.transform.positionY = l.transform.positionY.mapValues { $0 + ay }
            }
            if o.matchesBrightness, let luma = pick.descriptor?.luma, picks.count > 1 {
                let stops = min(max(log2(max(target, 0.05) / max(luma, 0.05)) * 0.7, -0.8), 0.8)
                if abs(stops) > 0.12 { l.effects.insert(EffectCatalog["colorGrade"]!.make(["exposure": stops]), at: 0) }
            }
            if style.skew != 0, !l.transform.skewX.isAnimated {
                let a = style.skew * (shot % 2 == 0 ? 1 : -1), end = Double(n - 1)
                l.transform.skewX = AnimatedValue(keyframes: [Keyframe(0, a, .easyEase), Keyframe(end / 2, 0, .easyEase), Keyframe(end, -a, .hold)])
                let cover = 1 + 0.5 * Double(comp.height) / Double(comp.width) * tan(abs(a) * .pi / 180) * 2
                l.transform.scale = l.transform.scale.mapValues { $0 * cover }
            }
            if style.shutterAngle > 1 { l.motionBlur = true; l.shutterAngle = style.shutterAngle }
            comp.layers[k] = l
        }
    }

    // MARK: Beat movement

    private static let movement: Set<EditStyle.BeatHit.Move> = [.zoom, .slideX, .slideY, .rotate, .skew]

    /// A track that jumps to its peak on every hit and settles before the next.
    static func track(_ hits: [Int], _ h: EditStyle.BeatHit, rest: Double, peak: Double, frameRate: Double, last: Int, settle: SegmentCurve = .exponentialOut) -> AnimatedValue {
        let used = hits.enumerated().filter { $0.offset % max(1, h.every) == 0 }.map { Double($0.element) }
        guard !used.isEmpty else { return AnimatedValue(rest) }
        let attack = max(1, (frameRate * 0.04).rounded()), decay = max(2, (h.decay * frameRate).rounded())
        var keys: [Keyframe] = []
        func add(_ f: Double, _ v: Double, _ c: SegmentCurve) { if f > (keys.last?.frame ?? -1) + 0.5 { keys.append(Keyframe(f, v, c)) } }
        if used[0] > attack { add(0, rest, .hold) }
        for (i, f) in used.enumerated() {
            let p = h.alternate && i % 2 == 1 ? 2 * rest - peak : peak
            if f - attack > (keys.last?.frame ?? -1) + 0.5 { add(f - attack, rest, .easeIn) }
            add(f, p, settle)
            let end = f + decay
            if end < Double(last), i + 1 >= used.count || end < used[i + 1] - attack - 1 { add(end, rest, .hold) }
        }
        return AnimatedValue(keyframes: keys)
    }

    private static func addRig(_ comp: inout Composition, _ style: EditStyle, _ hits: [Int]) {
        let moves = style.beatHits.filter { movement.contains($0.move) }
        guard !moves.isEmpty, !hits.isEmpty else { return }
        var rig = Layer(name: rigName, content: .null, durationFrames: comp.durationFrames)
        let w = Double(comp.width), h = Double(comp.height)
        var cover = 1.0
        for m in moves {
            func t(_ rest: Double, _ peak: Double, _ c: SegmentCurve = .exponentialOut) -> AnimatedValue { track(hits, m, rest: rest, peak: peak, frameRate: comp.frameRate, last: comp.durationFrames, settle: c) }
            switch m.move {
            case .zoom: rig.transform.scale = t(100, 100 + 10 * m.amount)
            case .slideX: rig.transform.positionX = t(0, w * 0.055 * m.amount, .overshoot); cover += 0.125 * m.amount
            case .slideY: rig.transform.positionY = t(0, h * 0.035 * m.amount, .overshoot); cover += 0.08 * m.amount
            case .rotate: rig.transform.rotation = t(0, 2.5 * m.amount, .overshoot); cover += max(w / h, h / w) * sin(2.6 * m.amount * .pi / 180)
            case .skew: rig.transform.skewX = t(0, 6 * m.amount, .overshoot); cover += max(1, h / w) * tan(6.3 * m.amount * .pi / 180)
            default: break
            }
        }
        // Zooming out on alternate beats must not show the edge of the frame either.
        if let z = moves.first(where: { $0.move == .zoom && $0.alternate }) { cover /= max(0.4, 1 - 0.1 * z.amount) }
        rig.transform.scale = rig.transform.scale.mapValues { $0 * cover }
        comp.layers.insert(rig, at: 0)
        for k in comp.layers.indices where comp.layers[k].referenceShot != nil || comp.layers[k].name.hasSuffix(Reconstructor.splitSuffix) { comp.layers[k].parentID = rig.id }
    }

    /// Index above the last clip.
    private static func top(_ comp: Composition) -> Int { (comp.layers.lastIndex { $0.referenceShot != nil } ?? comp.layers.count - 1) + 1 }

    private static func addBeatEffects(_ comp: inout Composition, _ style: EditStyle, _ hits: [Int]) {
        let w = Double(comp.width)
        var l = Layer(name: hitName, content: .adjustment, durationFrames: comp.durationFrames)
        for m in style.beatHits where !movement.contains(m.move) && !hits.isEmpty {
            func add(_ type: String, _ constants: [String: Double], _ peaks: [String: Double]) {
                guard let d = EffectCatalog[type] else { return }
                var e = d.make(constants)
                for (key, p) in peaks {
                    guard let r = d.spec(key)?.range else { continue }
                    e.parameters[key] = track(hits, m, rest: 0, peak: min(max(p, r.lowerBound), r.upperBound), frameRate: comp.frameRate, last: comp.durationFrames)
                }
                l.effects.append(e)
            }
            switch m.move {
            case .shake: add("shake", ["frequency": 11], ["amplitude": w * 0.026 * m.amount, "rotation": 1.3 * m.amount])
            case .flash: add("exposureFlash", [:], ["amount": min(0.9, 0.5 * m.amount)])
            case .glow: add("glow", ["threshold": 0.5], ["intensity": 1.3 * m.amount])
            case .rgb: add("rgbSplit", [:], ["amount": w * 0.012 * m.amount])
            case .glitch: add("glitch", [:], ["amount": 0.6 * m.amount])
            case .ripple: add("ripple", ["wavelength": w * 0.25, "decay": 0.3], ["amplitude": w * 0.02 * m.amount])
            case .zoomBlur: add("zoomBlur", [:], ["amount": 0.16 * m.amount])
            default: break
            }
        }
        if !l.effects.isEmpty { comp.layers.insert(l, at: top(comp)) }
    }

    // MARK: Look

    private static func addOverlays(_ comp: inout Composition, _ style: EditStyle) {
        let k = Double(min(comp.width, comp.height)) / 1080
        for o in style.overlays.reversed() where o.opacity > 0.02 {
            guard var s = ParticleSpec.presets.first(where: { $0.preset == o.particles }) else { continue }
            // Presets are laid out for a 1080 × 1920 frame.
            s.x *= k; s.y *= Double(comp.height) / 1920; s.width *= Double(comp.width) / 1080; s.height *= Double(comp.height) / 1920
            s.sizeStart *= k; s.sizeEnd *= k; s.speed *= k; s.gravity *= k; s.windX *= k; s.turbulence *= k
            var l = Layer(name: o.particles, content: .particles(s), durationFrames: comp.durationFrames)
            l.transform.opacity = AnimatedValue(min(100, 100 * o.opacity))
            if s.additive { l.blendMode = .screen }
            comp.layers.insert(l, at: top(comp))
        }
    }

    private static func addLook(_ comp: inout Composition, _ style: EditStyle) {
        func effects(_ list: [EditStyle.EffectHabit]) -> [Effect] { list.compactMap { e in EffectCatalog[e.type]?.make(e.parameters) } }
        var at = top(comp)
        while at < comp.layers.count { if case .particles = comp.layers[at].content { at += 1 } else if comp.layers[at].name == hitName { at += 1 } else { break } }
        // A vignette shapes itself; blurs need a mask that leaves the middle clean.
        let masked = style.edges.filter { $0.type != "vignette" }
        if !masked.isEmpty {
            var l = Layer(name: edgeName, content: .adjustment, durationFrames: comp.durationFrames)
            l.effects = effects(masked)
            var m = Mask(shape: .ellipse)
            m.width = AnimatedValue(0.95); m.height = AnimatedValue(0.95); m.feather = AnimatedValue(0.35); m.inverted = true
            l.masks = [m]
            comp.layers.insert(l, at: at); at += 1
        }
        let look = effects(style.look) + effects(style.edges.filter { $0.type == "vignette" })
        if !look.isEmpty {
            var l = Layer(name: lookName, content: .adjustment, durationFrames: comp.durationFrames)
            l.effects = look
            comp.layers.insert(l, at: at)
        }
    }

    private static func addFrame(_ comp: inout Composition, _ style: EditStyle, _ o: AutoEditOptions) {
        let w = Double(comp.width), h = Double(comp.height), n = comp.durationFrames
        var above: [Layer] = []
        if style.letterbox > 0.01, w > h || style.letterbox < 0.2 {
            for (name, sign) in [("Letterbox top", -1.0), ("Letterbox bottom", 1.0)] {
                var s = ShapeSpec(.rectangle); s.width = w; s.height = (style.letterbox * h).rounded(); s.fill = .black
                var l = Layer(name: name, content: .shape(s), durationFrames: n)
                l.transform.positionY = AnimatedValue(sign * (h - s.height) / 2)
                above.append(l)
            }
        }
        if !o.title.isEmpty, let t = PresetLibrary.typography.first(where: { $0.name == o.titleStyle }) ?? PresetLibrary.typography.first {
            var spec = t.spec
            spec.string = o.title
            // Shrink long titles to the width of the frame.
            let longest = Double(o.title.split(separator: "\n").map(\.count).max() ?? 1)
            spec.size = min(spec.size * w / 1080 * 1.3, w * 0.86 / max(longest * 0.58, 1))
            above.append(Layer(name: titleName, content: .text(spec), startFrame: min(comp.frame(0.3), n - 1), durationFrames: max(1, min(comp.frame(3), n - comp.frame(0.3)))))
        }
        let ins = min(comp.frame(style.fadeIn), n / 3), outs = min(comp.frame(style.fadeOut), n / 3)
        if ins > 1 || outs > 1 {
            var l = Layer(name: "Fade", content: .solid(.black), durationFrames: n)
            var keys: [Keyframe] = []
            if ins > 1 { keys += [Keyframe(0, 100, .easeOut), Keyframe(Double(ins), 0, .hold)] } else { keys.append(Keyframe(0, 0, .hold)) }
            if outs > 1 { keys += [Keyframe(Double(n - outs), 0, .easeIn), Keyframe(Double(n - 1), 100, .hold)] }
            l.transform.opacity = AnimatedValue(keyframes: keys)
            above.append(l)
        }
        // Sound stays on top of the list, as everywhere else in the app.
        let at = comp.layers.firstIndex { if case .audio = $0.content { true } else { false } } ?? comp.layers.count
        comp.layers.insert(contentsOf: above, at: at)
    }
}
