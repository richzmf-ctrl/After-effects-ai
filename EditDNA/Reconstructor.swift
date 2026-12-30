import Foundation

public enum ReconstructionMode: String, Codable, Sendable, CaseIterable {
    case oneToOne, style, improved, original, hybrid
    public var title: String {
        switch self {
        case .oneToOne: "1:1 Recreation"
        case .style: "Style Recreation"
        case .improved: "Improved Recreation"
        case .original: "Original AI Edit"
        case .hybrid: "Hybrid"
        }
    }
    public var summary: String {
        switch self {
        case .oneToOne: "Keeps the reference's cuts, timing, motion, effects and colour as closely as they could be measured."
        case .style: "Learns the reference's habits and applies them to your footage with new timing."
        case .improved: "Like 1:1, with eased motion and reduced shake."
        case .original: "Builds a new edit from your footage, music and a text prompt."
        case .hybrid: "Blends several references into one style."
        }
    }
}

public struct ReconstructionOptions: Sendable, Equatable {
    public var improved = false
    /// Effects detected with less confidence than this are left out.
    public var minimumConfidence = 0.3
    public var matchColor = true
    public var matchSpeed = true
    public var includeText = true
    public var includeLetterbox = true
    public var interpolation = FrameInterpolationMode.blend
    /// How far transitions move, blur and glow.
    public var transitionStrength = 1.0
    /// Second clips next to split shots. Off when the caller still changes the clips' timing and adds them itself.
    public var includeSplits = true
    /// Another frame size than the reference's; positions and moves scale with it.
    public var width: Int?, height: Int?
    public init() {}
}

/// Turns a blueprint plus footage into ordinary, fully editable layers.
public enum Reconstructor {
    public static func outputSize(_ bp: ReferenceBlueprint, shortSide: Int = 1080) -> (Int, Int) {
        let k = Double(shortSide) / Double(max(1, min(bp.width, bp.height)))
        func even(_ v: Int) -> Int { max(2, Int((Double(v) * k / 2).rounded()) * 2) }
        return (even(bp.width), even(bp.height))
    }

    /// - Parameter existing: layers marked `isReconstructionLocked` here are
    ///   carried over untouched in place of their regenerated versions, as are
    ///   layers the user added that don't come from the reference.
    public static func build(_ bp: ReferenceBlueprint, assignments: [ClipAssignment], assets: [MediaAsset],
                             audioAssetID: UUID? = nil, options: ReconstructionOptions = .init(),
                             existing: Composition? = nil) -> Composition {
        let own = outputSize(bp), w = max(2, options.width ?? own.0), h = max(2, options.height ?? own.1)
        var comp = Composition(name: "Reconstruction", width: w, height: h, frameRate: bp.frameRate, durationFrames: max(1, bp.frameCount))
        if let existing { comp.id = existing.id; comp.name = existing.name }
        let byShot = Dictionary(assignments.map { ($0.shot, $0) }, uniquingKeysWith: { _, b in b })
        let locked = (existing?.layers ?? []).filter { $0.isReconstructionLocked && $0.referenceShot != nil }
        let lockedShots = Set(locked.compactMap(\.referenceShot))

        for i in bp.shots.indices {
            if let keep = locked.first(where: { $0.referenceShot == i }) { comp.layers.append(keep); continue }
            let a = byShot[i]
            comp.layers.append(clip(bp.shots[i], index: i, bp: bp, assignment: a, asset: assets.first { $0.id == a?.assetID }, comp: comp, options: options))
        }
        for (i, t) in bp.transitions.enumerated() where t.kind != .cut && t.confidence >= options.minimumConfidence {
            guard !lockedShots.contains(i), !lockedShots.contains(i + 1),
                  let out = comp.layers.first(where: { $0.referenceShot == i })?.id,
                  let inc = comp.layers.first(where: { $0.referenceShot == i + 1 })?.id else { continue }
            try? TransitionBuilder.apply(t.kind, to: &comp, outgoing: out, incoming: inc, frames: max(2, t.length), angle: t.angle, strength: options.transitionStrength, confidence: t.confidence)
        }
        if options.includeSplits { addSplits(to: &comp, bp, assets: assets) }
        if options.includeText { for t in bp.texts where t.confidence >= options.minimumConfidence { comp.layers.append(text(t, comp)) } }
        if options.includeLetterbox, bp.letterbox > 0.01 {
            for (name, sign) in [("Letterbox top", -1.0), ("Letterbox bottom", 1.0)] {
                var s = ShapeSpec(.rectangle)
                s.width = Double(w); s.height = (bp.letterbox * Double(h)).rounded(); s.fill = .black
                var l = Layer(name: name, content: .shape(s), durationFrames: comp.durationFrames)
                l.transform.positionY = AnimatedValue(sign * (Double(h) - s.height) / 2)
                comp.layers.append(l)
            }
        }
        if let id = audioAssetID, assets.contains(where: { $0.id == id }) {
            var l = Layer(name: "Music", content: .audio(assetID: id), durationFrames: comp.durationFrames)
            l.ducksUnderVoice = true
            l.fadeInFrames = comp.frame(bp.audio?.fadeIn ?? 0)
            l.fadeOutFrames = comp.frame(bp.audio?.fadeOut ?? 0)
            comp.layers.append(l)
        }
        // Anything the user added by hand survives a regenerate.
        let generated: Set<String> = ["Letterbox top", "Letterbox bottom", "Music"]
        comp.layers += (existing?.layers ?? []).filter { $0.referenceShot == nil && !generated.contains($0.name) && !$0.name.hasPrefix(textPrefix) && !$0.name.hasSuffix(splitSuffix) }

        comp.markers = bp.shots.dropFirst().map { Marker(frame: $0.startFrame, kind: .cut) }
        if let au = bp.audio {
            comp.markers += au.beats.map { Marker(frame: comp.frame($0), kind: .beat) }
            comp.markers += au.drops.map { Marker(frame: comp.frame($0.time), label: "Drop", kind: .drop) }
        }
        comp.markers.removeAll { $0.frame < 0 || $0.frame > comp.durationFrames }
        comp.markers.sort { $0.frame < $1.frame }
        return comp
    }

    static let textPrefix = "Text: "
    /// Marks a shot that shares the picture with the clip before it.
    static let splitType = "split", splitSuffix = " · split"

    /// In a split shot the new clip slides in as a slanted panel while the clip before it plays on underneath.
    /// Runs after the transitions, so that the lower clip can take part in the one that ends the shot.
    static func addSplits(to comp: inout Composition, _ bp: ReferenceBlueprint, assets: [MediaAsset]) {
        for (n, shot) in bp.shots.enumerated() where n > 0 {
            guard let e = shot.effects.first(where: { $0.type == splitType }), let share = e.parameters["share"],
                  let k = comp.layers.firstIndex(where: { $0.referenceShot == n }), let before = comp.layers.first(where: { $0.referenceShot == n - 1 }),
                  !comp.layers[k].isReconstructionLocked, !comp.layers[k].effects.contains(where: { $0.type == "slantedPanel" }) else { continue }
            let wash = e.parameters["wash"] ?? 0, length = Double(comp.layers[k].durationFrames - 1), beat = e.parameters["beat"] ?? 0.5 * comp.frameRate
            let arrives = min(max(3, beat * 0.75), length * 0.6), bars = comp.layers[k].effects.first { $0.type == "frameCrop" }?.parameters["sides"]?.base ?? 0
            func made(_ type: String, _ constants: [String: Double], _ moving: [String: [Keyframe]] = [:]) -> Effect {
                var x = EffectCatalog[type]!.make(constants)
                for (key, v) in moving { x.parameters[key] = AnimatedValue(keyframes: v) }
                return x
            }
            func slide(_ to: Double) -> Effect { made("motionTile", [:], ["offsetX": [Keyframe(0, 0, .exponentialOut), Keyframe(arrives, to, .linear), Keyframe(length, to * 1.05, .hold)]]) }
            let dark = ["darkR", "darkG", "darkB"], light = ["lightR", "lightG", "lightB"]
            func lit(_ low: [Double], _ high: [Double], _ keys: [Keyframe]) -> Effect { made("duotone", Dictionary(uniqueKeysWithValues: zip(dark + light, low + high)), ["amount": keys]) }

            var under = comp.layers[k]
            under.id = UUID(); under.name = before.name + splitSuffix; under.referenceShot = nil
            under.content = before.content; under.focusX = before.focusX; under.focusY = before.focusY
            // Carries on where the clip stopped, as far as its footage reaches.
            let f = comp.frameRate, now = before.sourceTime(atCompFrame: Double(under.startFrame), frameRate: f), was = before.sourceTime(atCompFrame: Double(under.startFrame) - 2, frameRate: f)
            under.timeRemap = nil; under.speed = min(max(abs(now - was) / 2 * f, 0.2), 3); under.sourceStart = max(0, now)
            if case .video(let id) = under.content, let a = assets.first(where: { $0.id == id }) {
                let need = Double(under.durationFrames) / f, room = max(0, a.duration - 1 / max(a.frameRate, 24))
                if under.speed * need > room { under.speed = max(room / need, 0.05) }
                under.sourceStart = min(under.sourceStart, max(0, room - under.speed * need))
            }
            let grading: Set = ["colorGrade", "colorMatch"]
            under.effects = before.effects.filter { grading.contains($0.type) } + under.effects.filter { !grading.contains($0.type) }
            for i in under.effects.indices { under.effects[i].id = UUID() }

            func add(_ list: [Effect], to l: inout Layer) {
                var at = l.effects.firstIndex { $0.type == "frameCrop" } ?? l.effects.firstIndex { !grading.contains($0.type) } ?? l.effects.count
                // Sliding must not move the bars, so the cut to the frame comes first and the bars last.
                l.effects.insert(made("frameCrop", ["toFrame": 1, "sides": 0]), at: at); at += 1
                l.effects.insert(contentsOf: list, at: at)
            }
            let hold = [Keyframe(0, wash, .linear), Keyframe(length * 0.5, wash, .easyEase), Keyframe(length * 0.85, wash * 0.35, .hold)]
            add([slide(-(share - bars) / 2)] + (wash > 0 ? [lit([0.02, 0, 0.09], [0.52, 0.34, 1], hold)] : []), to: &under)
            // The panel reaches past the edge of the frame, so only its inner edge shows. Units are half the frame's width.
            let width = min(1, share + 0.1), rest = 1 - 2 * share + width
            let panel = made("slantedPanel", ["width": width, "line": 0], [
                "position": [Keyframe(0, 1 + width + 0.1, .exponentialOut), Keyframe(arrives, rest, .linear), Keyframe(length, rest - 0.05, .hold)],
                "angle": [Keyframe(0, -7, .easeOut), Keyframe(arrives, 1, .linear), Keyframe(length, 4, .hold)]])
            add([slide(0.5 - (share + bars) / 2)] + (wash > 0 ? [lit([0.07, 0, 0.01], [1, 0.36, 0.3], [Keyframe(0, wash, .hold)])] : []) + [panel], to: &comp.layers[k])
            comp.layers.insert(under, at: k)
        }
    }

    private static func text(_ t: ReferenceBlueprint.TextSegment, _ comp: Composition) -> Layer {
        var spec = TextSpec(t.string)
        spec.size = max(12, t.height * Double(comp.height) * 0.85)
        var l = Layer(name: textPrefix + t.string, content: .text(spec), startFrame: t.startFrame, durationFrames: max(1, t.endFrame - t.startFrame))
        l.transform.positionX = AnimatedValue((t.x + t.width / 2 - 0.5) * Double(comp.width))
        l.transform.positionY = AnimatedValue((t.y + t.height / 2 - 0.5) * Double(comp.height))
        return l
    }

    private static func clip(_ shot: ReferenceBlueprint.Shot, index: Int, bp: ReferenceBlueprint, assignment: ClipAssignment?,
                             asset: MediaAsset?, comp: Composition, options: ReconstructionOptions) -> Layer {
        var l = Layer(name: "Clip \(index + 1)", content: .placeholder(label: "Clip \(index + 1)"), startFrame: shot.startFrame, durationFrames: shot.length)
        l.referenceShot = index
        if let asset, let assignment {
            l.name = "Clip \(index + 1) · \(asset.name)"
            l.content = asset.kind == .image ? .image(assetID: asset.id) : .video(assetID: asset.id)
            l.sourceStart = assignment.sourceStart
            // Music drives the edit; clip sound is opt-in.
            l.isMuted = true
            if let d = assignment.descriptor, let x = d.subjectX, let y = d.subjectY { l.focusX = x; l.focusY = y }
        }
        applyMotion(shot.motion, to: &l, comp: comp, options: options)
        if options.matchSpeed, asset?.kind == .video { applySpeed(shot, to: &l, duration: asset!.duration, comp: comp, options: options) }
        if options.matchColor, let d = assignment?.descriptor { l.effects.append(colorMatch(from: d, to: shot.color)) }
        for e in shot.effects where e.confidence >= options.minimumConfidence { apply(e, to: &l, comp: comp, options: options) }
        return l
    }

    /// Relative motion → keyframes, enlarged just enough to hide the edges.
    static func applyMotion(_ m: ReferenceBlueprint.MotionEstimate, to l: inout Layer, comp: Composition, options: ReconstructionOptions) {
        guard !m.isStatic, m.confidence >= options.minimumConfidence else { return }
        let n = l.durationFrames
        let xs = m.x.sampled(frames: n), ys = m.y.sampled(frames: n), ss = m.scale.sampled(frames: n), rs = m.rotation.sampled(frames: n)
        let aspect = Double(max(comp.width, comp.height)) / Double(min(comp.width, comp.height))
        let w = Double(comp.width), h = Double(comp.height)
        // Centre drift so overscan is shared between both directions.
        func mid(_ v: [Double]) -> Double { ((v.min() ?? 0) + (v.max() ?? 0)) / 2 }
        let cx = mid(xs), cy = mid(ys), cr = abs(mid(rs)) > 20 ? 0 : mid(rs)
        /// Base zoom that keeps the frame covered when offsets are damped by `k`.
        func needed(_ k: Double) -> Double {
            (0..<n).map { i in
                let r = abs(rs[i] - cr) * .pi / 180
                let turn = abs(cos(r)) + aspect * abs(sin(r))
                return (turn + 2 * k * max(abs(xs[i] - cx), abs(ys[i] - cy)) * 1.02) / max(ss[i], 0.05)
            }.max() ?? 1
        }
        let limit = 2.2 / max(ss.max() ?? 1, 1) > 1 ? 2.2 : 3.0
        var k = 1.0
        while needed(k) > limit, k > 0.05 { k *= 0.85 }
        let base = max(needed(k), 1)
        func put(_ p: TransformProperty, _ v: AnimatedValue, _ f: (Double) -> Double) {
            var t = v.mapValues(f)
            if options.improved, t.isAnimated { t.setAllCurves(.easyEase) }
            l.transform[p] = t
        }
        put(.positionX, m.x) { ($0 - cx) * k * w }
        put(.positionY, m.y) { ($0 - cy) * k * h }
        put(.scale, m.scale) { $0 * base * 100 }
        put(.rotation, m.rotation) { $0 - cr }
    }

    static func applySpeed(_ shot: ReferenceBlueprint.Shot, to l: inout Layer, duration: Double, comp: Composition, options: ReconstructionOptions) {
        let n = l.durationFrames
        let usable = shot.speed.map { $0.confidence >= options.minimumConfidence } ?? false
        let need = Double(n - 1) / comp.frameRate, available = max(0.001, duration - l.sourceStart)
        guard usable || !shot.freezes.isEmpty || available < need else { return }
        let profile = usable ? shot.speed!.profile : [Double](repeating: 1, count: n)
        l.timeRemap = Velocity.remap(frames: n, frameRate: comp.frameRate, sourceStart: l.sourceStart, sourceDuration: min(need, available)) { t in
            let p = t * Double(n - 1), i = min(profile.count - 1, max(0, Int(p)))
            if shot.freezes.contains(where: { Double($0.start - shot.startFrame) <= p && p < Double($0.end - shot.startFrame) - 1 }) { return 0 }
            return profile[i]
        }
        l.interpolation = options.interpolation
    }

    /// Per-channel mean and spread transfer.
    public static func colorMatch(from d: ShotDescriptor, to c: ColorStats) -> Effect {
        var p: [String: Double] = ["amount": 0.85, "saturation": 1]
        for (i, k) in ["R", "G", "B"].enumerated() {
            let gain = min(max(c.std[i] / max(d.stdColor[i], 0.02), 0.5), 2)
            p["gain" + k] = gain
            p["offset" + k] = min(max(c.mean[i] - gain * d.meanColor[i], -1), 1)
        }
        return EffectCatalog["colorMatch"]!.make(p)
    }

    private static func apply(_ e: ReferenceBlueprint.EffectEstimate, to l: inout Layer, comp: Composition, options: ReconstructionOptions) {
        let w = Double(comp.width)
        var p = e.parameters
        switch e.type {
        case "motionBlur":
            l.motionBlur = true
            l.shutterAngle = p["shutterAngle"] ?? 180
            return
        case "exposureFlash":
            let at = p["frame"] ?? 0, len = max(2, p["length"] ?? 4), peak = p["amount"] ?? 0.6
            var f = EffectCatalog["exposureFlash"]!.make(confidence: e.confidence)
            f.parameters["amount"] = AnimatedValue(keyframes: [Keyframe(at - max(1, len * 0.3), 0, .easeIn), Keyframe(at, peak, .easeOut), Keyframe(at + len, 0, .hold)])
            l.effects.append(f)
            return
        case "shake": if options.improved { p["amplitude"] = (p["amplitude"] ?? 0) * 0.5; p["rotation"] = (p["rotation"] ?? 0) * 0.5 }
        default: break
        }
        guard let d = EffectCatalog[e.type] else { return }
        for s in d.parameters where s.isLength { if let v = p[s.id] { p[s.id] = v * w } }
        for s in d.parameters { if let v = p[s.id] { p[s.id] = min(max(v, s.range.lowerBound), s.range.upperBound) } }
        l.effects.append(d.make(p, confidence: e.confidence))
    }
}
