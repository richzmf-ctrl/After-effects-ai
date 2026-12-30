import Foundation
import Testing
@testable import ZMFCore

/// Three clips and a photo with plausible measurements, plus a 100 BPM song.
func autoFootage() -> [MediaAsset] {
    (0..<4).map { i in
        var a = MediaAsset(name: "clip\(i)", kind: i == 3 ? .image : .video, fileName: "f\(i)", duration: i == 3 ? 0 : 9 + Double(i), width: 1920, height: 1080, frameRate: 30)
        a.descriptors = (0..<(i == 3 ? 1 : 9)).map { k in
            var d = ShotDescriptor()
            d.start = Double(k); d.end = Double(k) + 1; d.luma = [0.3, 0.45, 0.6, 0.5][i]; d.motion = 0.01 * Double(k % 4 + 1)
            d.subjectX = 0.62; d.subjectY = 0.4; d.subjectSize = 0.3; d.hasFace = k % 3 == 0
            return d
        }
        return a
    }
}
func autoSong(_ duration: Double = 60, bpm: Double = 100) -> (MediaAsset, AudioBlueprint) {
    var a = AudioBlueprint()
    a.duration = duration; a.bpm = bpm; a.bpmConfidence = 1
    a.beats = Array(stride(from: 0.4, to: duration, by: 60 / bpm))
    a.bassHits = a.beats.enumerated().filter { $0.offset % 2 == 0 }.map { AudioEvent(time: $0.element, strength: 0.9) }
    a.drops = duration > 30 ? [AudioEvent(time: a.beats[60], strength: 1)] : []
    return (MediaAsset(name: "song", kind: .audio, fileName: "s", duration: duration, hasAudio: true), a)
}

@Suite struct AutoEditorTests {
    @Test func everyRequestedStyleExists() {
        let names = EditStyle.builtIn.map(\.name)
        #expect(names.count == 32 && Set(names).count == 32 && Set(EditStyle.builtIn.map(\.id)).count == 32)
        #expect(EditStyle.coreStyles.map(\.name) == ["Molly-inspired", "Jay-inspired", "Zoom", "Slide", "Reverse", "Null Slide", "Smooth", "Soft", "Teddy-inspired"])
        for s in EditStyle.builtIn {
            #expect(s.transitions.keys.allSatisfy { TransitionKind(rawValue: $0) != nil })
            for e in s.look + s.edges + s.effects {
                let d = EffectCatalog[e.type]
                #expect(d != nil, "\(s.name): \(e.type)")
                for (k, v) in e.parameters { #expect(d?.spec(k)?.range.contains(v) == true, "\(s.name): \(e.type).\(k) = \(v)") }
            }
            #expect(s.overlays.allSatisfy { o in ParticleSpec.presets.contains { $0.preset == o.particles } }, "\(s.name)")
        }
    }

    @Test(arguments: EditStyle.builtIn.map(\.name))
    func makesACompleteEditableEdit(_ name: String) throws {
        let style = EditStyle.builtIn.first { $0.name == name }!, assets = autoFootage(), (song, beats) = autoSong()
        let r = try AutoEditor.make(style, assets: assets, music: song, audio: beats), c = r.composition
        var p = Project(name: "T", composition: c); p.assets = assets + [song]
        let clips = EditingAssistant.clips(c)
        #expect(clips.count >= 3 && c.durationFrames == Int(style.defaultDuration * style.frameRate))
        #expect(clips.allSatisfy { !$0.effects.isEmpty || !$0.animatedPaths.isEmpty || $0.speed != 1 || $0.parentID != nil }, "clips carry editable work")
        #expect(c.layers.contains { $0.content == .adjustment } && c.layers.contains { $0.content == .audio(assetID: song.id) })
        // No gap at any frame, no media time outside the file, every parameter in range.
        for f in 0..<c.durationFrames { #expect(clips.contains { $0.contains(Double(f)) }, "gap at \(f)") }
        for l in clips {
            guard case .video(let id) = l.content, let a = p.asset(id) else { continue }
            for f in l.startFrame..<l.endFrame {
                let t = l.sourceTime(atCompFrame: Double(f), frameRate: c.frameRate)
                #expect(t > -0.35 && t < a.duration + 0.35, "\(name): \(l.name) reads \(t) of \(a.duration)")
            }
        }
        let ev = FrameEvaluator(project: p)
        for f in stride(from: 0, to: c.durationFrames, by: 7) {
            for l in ev.evaluate(c, frame: Double(f)).layers {
                #expect(l.matrices.allSatisfy { [$0.a, $0.b, $0.c, $0.d, $0.tx, $0.ty].allSatisfy(\.isFinite) })
                for e in l.effects { let finite = e.values.values.allSatisfy { $0.isFinite }; #expect(finite) }
            }
        }
        #expect(try ProjectArchive.decode(ProjectArchive.encode(p)).main == c)
        #expect(try AutoEditor.make(style, assets: assets, music: song, audio: beats).composition.layers.map(\.name) == c.layers.map(\.name), "same seed, same edit")
    }

    /// Movement on beats must never uncover the background.
    @Test(arguments: EditStyle.builtIn.filter { s in s.beatHits.contains { [.slideX, .slideY, .rotate, .skew, .zoom].contains($0.move) } }.map(\.name))
    func clipsAlwaysCoverTheFrame(_ name: String) throws {
        var s = EditStyle.builtIn.first { $0.name == name }!
        s.transitions = ["cut": 1]; s.shutterAngle = 0
        let assets = autoFootage(), (song, beats) = autoSong()
        var o = AutoEditOptions(); o.intensity = 1.4
        let c = try AutoEditor.make(s, assets: assets, music: song, audio: beats, options: o).composition
        var p = Project(name: "T", composition: c); p.assets = assets + [song]
        let ev = FrameEvaluator(project: p), w = Double(c.width), h = Double(c.height)
        var bare: [Int] = []
        for f in 0..<c.durationFrames {
            let layers = ev.evaluate(c, frame: Double(f)).layers.filter { $0.layer.referenceShot != nil }
            let covered = layers.contains { l in
                guard let m = l.matrices.first?.inverted() else { return false }
                return [(1.0, 1.0), (w - 1, 1), (1, h - 1), (w - 1, h - 1)].allSatisfy { q in
                    let i = m.apply(q.0, q.1); return i.0 >= -2 && i.1 >= -2 && i.0 <= l.contentWidth + 2 && i.1 <= l.contentHeight + 2
                }
            }
            if !covered { bare.append(f) }
        }
        #expect(bare.isEmpty, "\(name): corners show at \(bare.prefix(12))")
    }

    @Test func cutsAndHitsLandOnBeats() throws {
        let (song, beats) = autoSong(), style = EditStyle.builtIn.first { $0.name == "Null Slide" }!
        let r = try AutoEditor.make(style, assets: autoFootage(), music: song, audio: beats), c = r.composition
        let offset = c.layers.first { $0.name == "Music" }!.sourceStart
        #expect(offset > 5, "a long song starts near its drop, not at zero")
        let frames = Set(beats.beats.map { Int((($0 - offset) * c.frameRate).rounded()) })
        let cuts = r.plan.shots.dropFirst().map(\.startFrame), on = cuts.filter { k in frames.contains { abs($0 - k) <= 1 } }.count
        #expect(Double(on) >= 0.8 * Double(cuts.count), "\(on) of \(cuts.count)")
        let rig = c.layers.first { $0.name == AutoEditor.rigName }!
        #expect(EditingAssistant.clips(c).allSatisfy { $0.parentID == rig.id })
        let peaks = rig.transform.positionX.keyframes.filter { abs($0.value) > 1 }.map { Int($0.frame) }
        #expect(peaks.count > 5 && peaks.allSatisfy { p in frames.contains { abs($0 - p) <= 1 } })
    }

    @Test func controlsDoWhatTheySay() throws {
        let base = EditStyle.builtIn.first { $0.name == "TikTok Velocity" }!, (song, beats) = autoSong()
        func make(_ f: (inout AutoEditOptions) -> Void) throws -> AutoEditor.Result { var o = AutoEditOptions(); f(&o); return try AutoEditor.make(base, assets: autoFootage(), music: song, audio: beats, options: o) }
        let normal = try make { _ in }
        #expect(try make { $0.transitionFrequency = 0 }.plan.transitions.allSatisfy { $0.kind == .cut })
        #expect(try make { $0.transitionFrequency = 2 }.plan.transitions.allSatisfy { $0.kind != .cut })
        #expect(try make { $0.shake = 0 }.composition.layers.allSatisfy { l in l.name != AutoEditor.hitName || !l.effects.contains { $0.type == "shake" } })
        #expect(try make { $0.motionBlur = 0 }.composition.layers.allSatisfy { !$0.motionBlur })
        #expect(try make { $0.quality = .draft }.composition.layers.allSatisfy { $0.interpolation == .nearest })
        #expect(try make { $0.clipLength = 2.5 }.plan.shots.count < normal.plan.shots.count)
        #expect(try make { $0.duration = 6 }.composition.durationFrames == 180)
        let wide = try make { $0.width = 1920; $0.height = 1080; $0.title = "One more day" }.composition
        #expect(wide.width == 1920 && wide.layers.contains { $0.name == AutoEditor.titleName })
        let other = try make { $0.seed = 9 }
        #expect(other.composition != normal.composition && other.plan != normal.plan)
        #expect(throws: AutoEditError.noFootage) { try AutoEditor.make(base, assets: [song]) }
        #expect(try AutoEditor.make(base, assets: autoFootage()).composition.layers.allSatisfy { if case .audio = $0.content { false } else { true } })
    }

    @Test func reverseAndVelocityChangeTheSourceTime() throws {
        let c = try AutoEditor.make(EditStyle.builtIn.first { $0.name == "Reverse" }!, assets: autoFootage()).composition
        let slopes = EditingAssistant.clips(c).compactMap { l -> (Bool, Bool)? in
            guard let r = l.timeRemap else { return nil }
            let v = (0..<l.durationFrames).map { r.value(at: Double($0)) }, d = zip(v.dropFirst(), v).map { $0 - $1 }
            return (d.contains { $0 > 0.004 }, d.contains { $0 < -0.004 })
        }
        #expect(slopes.contains { $0.0 } && slopes.contains { $0.1 })
        let t = try AutoEditor.make(EditStyle.builtIn.first { $0.name == "Transition Challenge" }!, assets: autoFootage()).plan
        #expect(Set(t.transitions.map(\.kind)).count == t.transitions.count, "no transition repeats")
    }

    @Test func oldStylesStillOpen() throws {
        var j = try JSONSerialization.jsonObject(with: EditStyle(name: "Old", category: "Fan edits", clipLengths: [1], transitions: ["cut": 1]).encoded()) as! [String: Any]
        for k in ["averageSpeed", "reverseShare", "alternatesDirection", "boomerang", "beatHits", "rampsEachBeat", "skew", "shutterAngle", "interpolation", "look", "edges", "overlays", "framing", "transitionStrength", "letterbox", "fadeIn", "fadeOut", "defaultDuration"] { j[k] = nil }
        j["version"] = 1
        let s = try EditStyle.decode(JSONSerialization.data(withJSONObject: j))
        #expect(s.name == "Old" && s.version == EditStyle.currentVersion && s.phrase == nil && s.beatHits.isEmpty && s.averageSpeed == 1)
        for b in EditStyle.builtIn { #expect(try EditStyle.decode(b.encoded()) == b) }
    }

    @Test func presetLibrariesAreValid() {
        let groups: [[EffectPreset]] = [PresetLibrary.color, PresetLibrary.shake, PresetLibrary.looks]
        for p in groups.joined() {
            #expect(p.unsupportedEffects.isEmpty, "\(p.name)")
            for e in p.effects { for (k, v) in e.parameters { #expect(EffectCatalog[e.type]?.spec(k)?.range.contains(v.base) == true, "\(p.name): \(e.type).\(k) = \(v.base)") } }
        }
        func unique(_ n: [String]) -> Bool { Set(n).count == n.count }
        #expect(unique(PresetLibrary.effectStacks.map(\.name)) && unique(PresetLibrary.velocity.map(\.name)) && unique(PresetLibrary.typography.map(\.name)) && unique(TransitionPreset.library.map(\.name)))
        #expect(PresetLibrary.velocity.allSatisfy { $0.profile.allSatisfy { $0 > 0 && $0 < 6 } })
        print("LIBRARY", "transitions", TransitionPreset.library.count, "velocity", PresetLibrary.velocity.count, "shake", PresetLibrary.shake.count, "color", PresetLibrary.color.count, "type", PresetLibrary.typography.count, "looks", PresetLibrary.looks.count)
    }
}

@Suite struct ExchangeTests {
    @Test func cubeFiles() throws {
        var t = "TITLE \"Swap\"\n# comment\nLUT_3D_SIZE 2\n"
        for b in 0..<2 { for g in 0..<2 { for r in 0..<2 { t += "\(b) \(g) \(r)\n" } } }
        let l = try CubeLUT(t)
        #expect(l.title == "Swap" && l.size == 2)
        #expect(zip(l.color(0.2, 0.5, 0.9), [0.9, 0.5, 0.2]).allSatisfy { abs($0 - $1) < 1e-6 })
        let one = try CubeLUT("LUT_1D_SIZE 3\n0 0 0\n0.25 0.5 0.5\n1 1 1\n")
        #expect(abs(one.color(0.5, 0.5, 0.5)[0] - 0.25) < 1e-6 && abs(one.color(0.25, 0, 0)[0] - 0.125) < 1e-6)
        #expect(throws: CubeLUT.ParseError.wrongCount(found: 1, expected: 8)) { try CubeLUT("LUT_3D_SIZE 2\n0 0 0") }
        #expect(throws: CubeLUT.ParseError.notACube) { try CubeLUT("hello") }
        #expect(throws: CubeLUT.ParseError.badLine(2)) { try CubeLUT("LUT_3D_SIZE 2\n0 nan 0") }
    }

    @Test func svgPaths() throws {
        let box = try SVGPath.outline("M0 0h10v10H0z")
        #expect(box.count == 4 && box[2].x == 10 && box[2].y == 10)
        let circle = try SVGPath.outline("<svg><g/><path fill=\"none\" d=\"M 10,0 A10 10 0 0 1 -10 0 A 10 10 0 0 1 10 0 Z\"/></svg>")
        #expect(circle.count > 30 && circle.allSatisfy { abs(($0.x * $0.x + $0.y * $0.y).squareRoot() - 10) < 1e-6 })
        #expect(try SVGPath.outline("<polygon points='0,0 5,0 5,5'/>").count == 3)
        let c = try SVGPath.outline("M0,0 C0,10 10,10 10,0 S20,-10 20,0 q5 5 10 0 t10 0 l-1.5.5")
        #expect(c.count == 1 + 12 * 4 + 1 && abs(c.last!.x - 38.5) < 1e-9 && abs(c.last!.y - 0.5) < 1e-9)
        #expect(throws: SVGPath.ParseError.self) { try SVGPath.outline("M0 0 L x") }
        #expect(throws: SVGPath.ParseError.noPath) { try SVGPath.outline("<svg></svg>") }
        var l = Layer(name: "A", content: .null, durationFrames: 61)
        l.followPath([(0, 0.5), (0.5, 0.5), (0.5, 1)], compWidth: 1000, compHeight: 1000, curve: .linear)
        #expect(abs(l.transform.positionX.value(at: 15) + 250) < 4 && abs(l.transform.positionY.value(at: 45) - 250) < 4)
    }

    @Test func keyframesSurviveCSVAndJSON() throws {
        var l = Layer(name: "Logo", content: .null, startFrame: 30, durationFrames: 60)
        l.transform.positionX = AnimatedValue(keyframes: [Keyframe(0, -100, .overshoot), Keyframe(20, 50.25, .elasticOut), Keyframe(40, 0, .hold)])
        l.effects = [EffectCatalog["glow"]!.make(), EffectCatalog["glow"]!.make()]
        l.effects[1].parameters["intensity"] = AnimatedValue(keyframes: [Keyframe(0, 0, .linear), Keyframe(30, 1, .easyEase)])
        let csv = Exchange.csv(l, frameRate: 30)
        #expect(csv.contains("effect.glow#2.intensity,1,1,bezier"))
        var other = Layer(name: "New", content: .null, durationFrames: 90)
        let r = try Exchange.importCSV(csv + "transform.wobble,0,1\n", into: &other, frameRate: 30)
        #expect(r.properties == 2 && r.skipped == ["transform.wobble"] && other.effects.count == 2)
        for f in stride(from: 0.0, to: 45, by: 1.5) { #expect(abs(other.transform.positionX.value(at: f) - l.transform.positionX.value(at: f)) < 1e-4) }
        #expect(throws: Exchange.ExchangeError.self) { try Exchange.importCSV("transform.scale,zero,1", into: &other, frameRate: 30) }
        #expect(throws: Exchange.ExchangeError.empty) { try Exchange.importCSV(Exchange.csvHeader, into: &other, frameRate: 30) }

        var a = Composition(name: "A", width: 1000, height: 1000, frameRate: 30, durationFrames: 120)
        a.layers = [l]
        var b = Composition(name: "B", width: 2000, height: 1000, frameRate: 60, durationFrames: 240)
        b.layers = [Layer(name: "Logo", content: .null, durationFrames: 240)]
        #expect(try Exchange.importAnimation(Exchange.animationJSON(a), into: &b).isEmpty)
        #expect(abs(b.layers[0].transform.positionX.value(at: 40) - 100.5) < 1e-6, "seconds and frame width are converted")
        var empty = Composition(name: "C", width: 1000, height: 1000, frameRate: 30, durationFrames: 120)
        #expect(try Exchange.importAnimation(Exchange.animationJSON(a), into: &empty).count == 1 && empty.layers.count == 1)
    }

    @Test func packages() throws {
        let p = PresetLibrary.looks[0], back = try Exchange.decodePreset(Exchange.encode(preset: p))
        #expect(back.name == p.name && back.effects.map(\.type) == p.effects.map(\.type) && back.id != p.id)
        let bp = EditStyle.builtIn[0].plan(duration: 8, audio: nil)
        #expect(try Exchange.decodeDNA(Exchange.encode(dna: bp)) == bp)
        #expect(throws: Exchange.ExchangeError.self) { try Exchange.decodeDNA(Exchange.encode(preset: p)) }
        #expect(throws: Exchange.ExchangeError.self) { try Exchange.decodePreset(Data("{}".utf8)) }
    }
}

@Suite struct ClipToolTests {
    @Test func silenceIsFoundAndCut() throws {
        let rate = 8000.0
        let x = (0..<Int(rate * 6)).map { i -> Float in
            let t = Double(i) / rate, speaking = (0.5..<2).contains(t) || (3..<4.5).contains(t)
            return Float((speaking ? 0.4 : 0.0004) * sin(t * 1400))
        }
        let s = ClipTools.silences(x, sampleRate: rate)
        #expect(s.count == 3 && abs(s[1].start - 2.08) < 0.04 && abs(s[1].end - 2.92) < 0.04)
        var c = Composition(name: "C", width: 100, height: 100, frameRate: 30, durationFrames: 180)
        let v = Layer(name: "Voice", content: .audio(assetID: UUID()), durationFrames: 180)
        var after = Layer(name: "After", content: .null, startFrame: 180, durationFrames: 30); after.sourceStart = 0
        c.layers = [v, after]
        let gone = try c.removeSpans(s, from: v.id)
        let parts = c.layers.filter { $0.name == "Voice" }.sorted { $0.startFrame < $1.startFrame }
        #expect(parts.count == 2 && parts[0].startFrame == 0 && parts[1].startFrame == parts[0].endFrame)
        #expect(abs(parts[0].sourceStart - 0.42) < 0.05 && abs(parts[1].sourceStart - 2.92) < 0.05)
        #expect(c.layers.first { $0.name == "After" }!.startFrame == 180 - Int((gone * 30).rounded()))
    }

    @Test func followKeepsTheSubjectInside() {
        let a = MediaAsset(name: "v", kind: .video, fileName: "v", duration: 4, width: 1920, height: 1080, frameRate: 30)
        var c = Composition(name: "C", width: 1080, height: 1920, frameRate: 30, durationFrames: 120), l = Layer(name: "L", content: .video(assetID: a.id), durationFrames: 120)
        let path = (0..<40).map { SubjectSample(time: Double($0) / 10, x: 0.2 + 0.6 * Double($0) / 39, y: 0.5, size: 0.2) }
        #expect(ClipTools.follow(path, layer: &l, asset: a, comp: c))
        c.layers = [l]
        var p = Project(name: "P", composition: c); p.assets = [a]
        let e = FrameEvaluator(project: p), (w, h) = e.contentSize(l, c)
        for f in stride(from: 0, to: 120, by: 5) {
            let s = 0.2 + 0.6 * min(1, Double(f) / 30 / 3.9), q = e.matrix(l, in: c, frame: Double(f)).apply(s * w, 0.5 * h)
            #expect(q.0 > 200 && q.0 < 880, "\(f): \(q.0)")
            #expect(e.matrix(l, in: c, frame: Double(f)).apply(0, 0).0 <= 0.5)
        }
        var note = Layer(name: "Tag", content: .null, durationFrames: 120)
        #expect(ClipTools.attach(path, to: &note, clip: l, asset: a, project: p, comp: c))
        let q = e.matrix(l, in: c, frame: 60).apply((0.2 + 0.6 * 20 / 39) * w, 0.5 * h)
        #expect(abs(note.transform.positionX.value(at: 60) + 540 - q.0) < 6)
    }

    @Test func cameraMeterReadsShakeFromFrames() {
        let tex = Scene(seed: 5)
        var rng = SplitMix(seed: 9), meter = CameraMotionMeter(), x = 0.0, y = 0.0, moves: [(Double, Double)] = []
        for i in 0..<14 {
            if i > 0 { let d = ((rng.unit() - 0.5) * 0.05, (rng.unit() - 0.5) * 0.04); x += d.0; y += d.1; moves.append(d) }
            meter.add(tex.frame(x: x, y: y))
        }
        #expect(meter.steps.count == 13)
        for (s, m) in zip(meter.steps, moves) {
            #expect(abs(s.x - m.0) < 0.005 && abs(s.y - m.1) < 0.004, "\(s) \(m)")
        }
        // A cut is not a camera movement.
        meter.add(Scene(seed: 77).frame()); #expect(meter.steps.last == ClipTools.CameraStep())
    }

    @Test func stabiliserRemovesShakeButKeepsThePan() {
        var rng = SplitMix(seed: 4)
        var shaky: [ClipTools.CameraStep] = []
        for _ in 0..<120 {
            let x = 0.002 + (rng.unit() - 0.5) * 0.02, y = (rng.unit() - 0.5) * 0.02, r = (rng.unit() - 0.5) * 0.4
            shaky.append(.init(x: x, y: y, rotation: r))
        }
        let c = Composition(name: "C", width: 1000, height: 1000, frameRate: 30, durationFrames: 120)
        var l = Layer(name: "L", content: .null, durationFrames: 120)
        let zoom = ClipTools.stabilise(shaky, startTime: 0, stepRate: 30, layer: &l, comp: c)
        #expect(zoom != nil && zoom! < 1.35)
        var x = [0.0]; for s in shaky { x.append(x.last! + s.x * 1000) }
        func rough(_ v: [Double]) -> Double {
            var s = 0.0
            for i in 2..<v.count { s += abs(v[i] - 2 * v[i - 1] + v[i - 2]) }
            return s / Double(v.count)
        }
        let fixed = (0..<120).map { x[$0] + l.transform.positionX.value(at: Double($0)) / zoom! }
        #expect(rough(fixed) < 0.25 * rough(Array(x.prefix(120))))
        #expect(fixed.last! - fixed[0] > 100, "the deliberate pan stays")
        var still = Layer(name: "S", content: .null, durationFrames: 120)
        #expect(ClipTools.stabilise(Array(repeating: .init(), count: 100), startTime: 0, stepRate: 30, layer: &still, comp: c) == nil)
    }

    @Test func captionsBreakNaturally() {
        let w = ["I", "never", "said", "that.", "You", "did,", "yesterday", "at", "the", "station"].enumerated().map { ClipTools.Word($1, Double($0) * 0.3, Double($0) * 0.3 + 0.25) }
        let c = ClipTools.captions(w)
        #expect(c.map(\.text) == ["I never said that.", "You did, yesterday at the", "station"])
        #expect(zip(c, c.dropFirst()).allSatisfy { $0.end <= $1.start + 1e-9 })
    }
}

@Suite struct AssistantStyleTests {
    func project() throws -> Project {
        let (song, beats) = autoSong(), assets = autoFootage()
        var p = Project(name: "T", composition: try AutoEditor.make(EditStyle.builtIn[0], assets: assets, music: song, audio: beats).composition)
        p.assets = assets + [song]; p.audioAnalysis[song.id.uuidString] = beats
        return p
    }

    @Test(arguments: [("Make a cinematic character edit.", EditOperation.autoEdit("Cinematic Character")), ("Make this edit look like a superhero trailer.", .autoEdit("Superhero (Marvel-inspired)")), ("make the glow pink and red", .glowColor(.all, ["pink", "red"])),
                      ("Track the character's face.", .task(.trackFace, .all)), ("remove the silence", .task(.removeSilence, .all)), ("add captions", .task(.captions, .all)), ("make all clips the same brightness", .matchBrightness), ("stabilise clip 2", .task(.stabilise, .clip(2))),
                      ("add a reverse zoom transition after clip 1", .transition(after: 1, .reverseZoom)), ("detect the beats", .task(.detectBeats, .all))])
    func understands(_ c: (String, EditOperation)) throws { #expect(try EditingAssistant.parse(c.0, project: project()) == [c.1], "\(c.0)") }

    @Test func stylesGlowAndBeatsAreApplied() throws {
        var p = try project()
        #expect(try EditingAssistant.apply(EditingAssistant.parse("Make this edit look like a superhero trailer", project: p), to: &p).contains("Superhero"))
        #expect(p.main.layers.contains { $0.name == AutoEditor.rigName } && p.main.layers.contains { if case .audio = $0.content { true } else { false } })
        _ = try EditingAssistant.apply([.glowColor(.clip(1), ["pink", "red"])], to: &p)
        let e = EditingAssistant.clips(p.main)[0].effects.first { $0.type == "deepBloom" }!
        #expect(e.parameters["tintG"]!.isAnimated && e.parameters["tintR"]!.value(at: 0) == 1.6)

        var q = testProject(clips: 2)
        q.main.markers = [10, 30, 45, 60, 80].map { Marker(frame: $0, kind: .beat) }
        let before = EditingAssistant.clips(q.main).count
        let ops = try EditingAssistant.parse("Add a smooth velocity transition to every beat.", project: q)
        #expect(ops.first == .transitionsOnBeats(.zoom) && ops.contains(.velocity(.all, .montage)) && ops[0].isDestructive)
        _ = try EditingAssistant.apply([ops[0]], to: &q)
        #expect(EditingAssistant.clips(q.main).count > before)
        #expect(throws: AssistantError.self) { try EditingAssistant.parse("recreate the transition timing from my reference", project: q) }
        var bp = ReferenceBlueprint(width: 100, height: 100, frameRate: 30, frameCount: 45)
        bp.shots = [.init(startFrame: 0, endFrame: 15), .init(startFrame: 15, endFrame: 45)]
        bp.transitions = [.init(frame: 15, kind: .whip, startFrame: 12, endFrame: 18, confidence: 1)]
        var r = testProject(clips: 2); r.blueprint = bp
        _ = try EditingAssistant.apply(EditingAssistant.parse("Recreate the transition timing from my reference.", project: r), to: &r)
        #expect(EditingAssistant.clips(r.main).map(\.durationFrames) == [15, 30] && EditingAssistant.clips(r.main)[1].effects.contains { $0.type == "directionalBlur" })
        for s in EditingAssistant.suggestions(p) { #expect(throws: Never.self, "\(s)") { try EditingAssistant.parse(s, project: p) } }
    }
}
