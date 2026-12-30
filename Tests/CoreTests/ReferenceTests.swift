import Foundation
import Testing
@testable import ZMFCore

@Suite struct MotionTests {
    @Test(arguments: [(0.03, 0.0, 1.0, 0.0), (0.0, -0.05, 1.0, 0.0), (0.0, 0.0, 1.06, 0.0), (0.0, 0.0, 0.93, 0.0), (0.02, 0.01, 1.03, 2.0), (0.2, 0.0, 1.0, 0.0), (0.0, 0.0, 1.25, 0.0)])
    func recoversKnownTransforms(tx: Double, ty: Double, s: Double, r: Double) {
        let scene = Scene(seed: 4)
        var f = FrameAnalyzer()
        _ = f.process(scene.frame())
        let g = f.process(scene.frame(x: tx, y: ty, scale: s, rotation: r)).motion
        #expect(abs(g.tx / 90 - tx) < 0.006, "tx \(g.tx / 90)")
        #expect(abs(g.ty / 160 - ty) < 0.006, "ty \(g.ty / 160)")
        #expect(abs(exp(g.logScale) - s) < 0.012, "scale \(exp(g.logScale))")
        #expect(abs(g.rotation * 180 / .pi - r) < 0.4, "rotation \(g.rotation * 180 / .pi)")
        #expect(g.ncc > 0.9)
    }

    @Test func ignoresExposureChange() {
        let scene = Scene(seed: 4)
        var f = FrameAnalyzer()
        _ = f.process(scene.frame())
        let m = f.process(scene.frame(gain: 0.6, lift: 0.2))
        #expect(m.motion.ncc > 0.95 && abs(m.motion.tx) < 0.3)
    }
}

@Suite struct AnalysisTests {
    private func shot(_ seed: UInt64, _ n: Int, _ f: (Int, Scene) -> AnalysisFrame) -> [AnalysisFrame] {
        let s = Scene(seed: seed); return (0..<n).map { f($0, s) }
    }
    private func pan(_ seed: UInt64, _ n: Int, _ v: Double = 0.004) -> [AnalysisFrame] { shot(seed, n) { $1.frame(x: Double($0) * v) } }

    @Test func hardCutsAreFrameExact() {
        let bp = analyse(pan(1, 20) + pan(2, 9) + pan(3, 31) + pan(4, 14))
        #expect(bp.shots.map(\.startFrame) == [0, 20, 29, 60])
        #expect(bp.transitions.allSatisfy { $0.kind == .cut })
        #expect(bp.shots.last?.endFrame == bp.frameCount)
    }

    @Test func noFalseCutsInMovingFlashingOrStillShots() {
        #expect(analyse(pan(1, 45, 0.03)).shots.count == 1)
        #expect(analyse(shot(2, 30) { s, x in x.frame() }).shots.count == 1)
        let flash = analyse(shot(3, 40) { i, s in s.frame(lift: i >= 18 && i < 22 ? [0.4, 0.8, 1, 0.5][i - 18] : 0) })
        #expect(flash.shots.count == 1)
        #expect(flash.shots[0].effects.contains { $0.type == "exposureFlash" && abs($0.parameters["frame"]! - 20) <= 1 })
        // A two-frame flash image that returns to the same scene.
        #expect(analyse(pan(5, 20) + pan(6, 2) + shot(5, 20) { $1.frame(x: Double($0 + 22) * 0.004) }).shots.count == 1)
    }

    @Test func classifiesTransitions() {
        func around(_ out: (Int, Scene) -> AnalysisFrame, _ inc: (Int, Scene) -> AnalysisFrame) -> ReferenceBlueprint { analyse(shot(7, 30, out) + shot(8, 30, inc)) }
        let ease = { (i: Int) -> Double in pow(Double(max(0, i - 23)) / 6, 2) }, back = { (i: Int) -> Double in pow(Double(max(0, 6 - i)) / 6, 2) }
        let cases: [(TransitionKind, ReferenceBlueprint)] = [
            (.whip, around({ $1.frame(x: ease($0) * 0.7) }, { $1.frame(x: -back($0) * 0.7) })),
            (.zoom, around({ $1.frame(scale: 1 + ease($0) * 0.8) }, { $1.frame(scale: 1 + back($0) * 0.8) })),
            (.spin, around({ $1.frame(rotation: ease($0) * 50) }, { $1.frame(rotation: -back($0) * 50) })),
            (.flash, around({ $1.frame(lift: ease($0)) }, { $1.frame(lift: back($0)) })),
            (.dipToBlack, around({ $1.frame(gain: 1 - ease($0)) }, { $1.frame(gain: 1 - back($0)) })),
        ]
        for (kind, bp) in cases {
            #expect(bp.shots.count == 2, "\(kind): \(bp.shots.map(\.startFrame))")
            #expect(bp.transitions.first?.kind == kind, "\(kind) read as \(String(describing: bp.transitions.first))")
            #expect(abs((bp.transitions.first?.frame ?? 0) - 30) <= 2, "\(kind)")
        }
        #expect(abs(cases[0].1.transitions[0].angle) < 10)
    }

    @Test func findsDissolves() {
        let a = Scene(seed: 11), b = Scene(seed: 12)
        let mid = (1...14).map { blend(a.frame(), b.frame(), Double($0) / 15) }
        let bp = analyse((0..<25).map { _ in a.frame() } + mid + (0..<25).map { _ in b.frame() })
        #expect(bp.transitions.count == 1 && bp.transitions[0].kind == .crossfade, "\(bp.transitions)")
        #expect(abs((bp.transitions.first?.frame ?? 0) - 32) <= 3)
        #expect(abs((bp.transitions.first?.length ?? 0) - 15) <= 7)
    }

    @Test func findsStreakedAndOrganicTransitions() {
        let a = Scene(seed: 21), b = Scene(seed: 22), still = [AnalysisFrame](repeating: a.frame(), count: 24), next = [AnalysisFrame](repeating: b.frame(), count: 24)
        /// Zoom blur: the same picture at many sizes on top of each other.
        func burst(_ s: Scene, _ amount: Double, _ lift: Double) -> AnalysisFrame {
            let parts = (0..<9).map { s.frame(scale: 1 + amount * Double($0) / 8, lift: lift) }
            return AnalysisFrame(width: 90, height: 160, rgba: (0..<parts[0].rgba.count).map { p in UInt8(parts.reduce(0) { $0 + Int($1.rgba[p]) } / 9) })
        }
        var bp = analyse(still + [burst(a, 0.3, 0), burst(a, 0.9, 0.05), burst(b, 0.9, 0.3), burst(b, 0.4, 0.15), burst(b, 0.12, 0.05)] + next)
        #expect(bp.transitions.map(\.kind) == [.zoomBurst], "\(bp.transitions)")
        #expect(abs((bp.transitions.first?.frame ?? 0) - 26) <= 1)

        /// Every pixel shows one of the two scenes; `order` says when it changes, 0…1.
        func wipe(_ order: (Double, Double) -> Double) -> ReferenceBlueprint {
            let x = a.frame(), y = b.frame()
            let mid = (1...8).map { j -> AnalysisFrame in
                var o = x
                for q in 0..<160 { for p in 0..<90 where order(Double(p) / 90, Double(q) / 160) < Double(j) / 9 { for c in 0..<3 { let k = (q * 90 + p) * 4 + c; o.rgba[k] = y.rgba[k] } } }
                return o
            }
            return analyse(still + mid + next)
        }
        bp = wipe { x, _ in x }
        #expect(bp.transitions.map(\.kind) == [.linearWipe] && abs(bp.transitions[0].angle) < 12, "\(bp.transitions)")
        bp = wipe { 0.5 + 0.28 * sin($0 * 9 + 2 * cos($1 * 7)) + 0.22 * cos($1 * 11 + 1) }
        #expect(bp.transitions.map(\.kind) == [.liquid], "\(bp.transitions)")

        // Two blended frames are a quick dissolve; one may just come from a change of frame rate.
        bp = analyse(still + [blend(a.frame(), b.frame(), 0.33), blend(a.frame(), b.frame(), 0.67)] + next)
        #expect(bp.transitions.map(\.kind) == [.crossfade], "\(bp.transitions)")
        bp = analyse(still + [blend(a.frame(), b.frame(), 0.5)] + next)
        #expect(bp.transitions.map(\.kind) == [.cut], "\(bp.transitions)")
    }

    @Test func darkScenesAreNotFadesToBlack() {
        // A cut between two dim scenes, and a real dip between the same scenes.
        let a = Scene(seed: 31), b = Scene(seed: 32), dim = 0.09
        let cut = analyse((0..<24).map { a.frame(x: Double($0) * 0.003, gain: dim) } + (0..<24).map { b.frame(x: Double($0) * 0.003, gain: dim) })
        #expect(cut.transitions.map(\.kind) == [.cut], "\(cut.transitions)")
        let ramp = [0.75, 0.5, 0.25, 0.0, 0.0]
        let dip = analyse((0..<24).map { _ in a.frame(gain: 0.3) } + ramp.map { a.frame(gain: 0.3 * $0) } + ramp.reversed().map { b.frame(gain: 0.3 * $0) } + (0..<24).map { _ in b.frame(gain: 0.3) })
        #expect(dip.transitions.map(\.kind) == [.dipToBlack], "\(dip.transitions)")
    }

    @Test func recoversZoomAndPanCurves() {
        let ease = SegmentCurve.easyEase
        let bp = analyse(shot(9, 40) { i, s in s.frame(x: 0.12 * ease.progress(Double(i) / 39), scale: 1 + 0.3 * ease.progress(Double(i) / 39)) })
        let m = bp.shots[0].motion
        #expect(abs(m.scale.value(at: 39) - 1.3) < 0.04, "\(m.scale.value(at: 39))")
        #expect(abs(m.x.value(at: 39) - 0.12) < 0.03, "\(m.x.value(at: 39))")
        #expect(abs(m.scale.value(at: 20) - 1.15) < 0.04)
        #expect(m.scale.keyframes.count <= 6 && m.confidence > 0.8)
        #expect(!bp.shots[0].effects.contains { $0.type == "shake" })
    }

    @Test func separatesShakeFromPan() {
        let bp = analyse(shot(10, 60) { i, s in s.frame(x: Double(i) * 0.003 + 0.02 * sin(Double(i) * 1.7), y: 0.012 * cos(Double(i) * 1.9)) })
        let shake = bp.shots[0].effects.first { $0.type == "shake" }
        #expect(shake != nil)
        #expect(abs((shake?.parameters["frequency"] ?? 0) - 1.7 / (2 * .pi) * 30) < 2)
        #expect(abs(bp.shots[0].motion.x.value(at: 59) - 0.177) < 0.04)
    }

    @Test func detectsRGBSplitFreezeAndSpeed() {
        let split = analyse(shot(13, 12) { $1.frame(x: Double($0) * 0.002, rgbShift: 0.01) })
        let e = split.shots[0].effects.first { $0.type == "rgbSplit" }
        #expect(abs((e?.parameters["amount"] ?? 0) - 0.01) < 0.004, "\(String(describing: e))")
        #expect(!analyse(pan(13, 12)).shots[0].effects.contains { $0.type == "rgbSplit" })

        let freeze = analyse(shot(14, 50) { i, s in s.frame(x: Double(i < 20 ? i : i < 32 ? 20 : i - 12) * 0.006) })
        #expect(freeze.shots[0].freezes.count == 1)
        #expect(abs((freeze.shots[0].freezes.first?.start ?? 0) - 20) <= 1 && abs((freeze.shots[0].freezes.first?.end ?? 0) - 33) <= 1)

        var x = 0.0
        let ramp = analyse(shot(15, 60) { i, s in x += i < 20 || i >= 40 ? 0.02 : 0.003; return s.frame(x: x - 0.4) })
        let p = ramp.shots[0].speed?.profile
        #expect(p != nil)
        if let p { #expect(p[10] > p[30] * 3 && p[52] > p[30] * 3) }
    }

    @Test func colorStats() {
        let blue = analyse(shot(16, 5) { $1.frame(x: Double($0) * 0.002) }).color
        let warm = analyse((0..<5).map { Scene(seed: 16, tint: [1.2, 1, 0.6]).frame(x: Double($0) * 0.002) }).color
        #expect(warm.temperature > blue.temperature + 0.1)
        #expect(ColorStats.similarity(blue, blue)! > 0.999 && ColorStats.similarity(blue, warm)! < 0.8)
        #expect(!blue.palette.isEmpty)
    }

    @Test func letterbox() {
        let f = pan(17, 12).map { f -> AnalysisFrame in
            var f = f
            for y in 0..<f.height where y < 16 || y >= 144 { for x in 0..<f.width { for c in 0..<3 { f.rgba[(y * f.width + x) * 4 + c] = 0 } } }
            return f
        }
        #expect(abs(analyse(f).letterbox - 0.1) < 0.01)
        #expect(analyse(pan(17, 12)).letterbox == 0)
    }

    @Test func mergesNoisyText() {
        func o(_ f: Int, _ s: String, _ y: Double = 0.8, _ c: Double = 0.5) -> TextObservation { .init(frame: f, string: s, x: 0.2, y: y, width: 0.6, height: 0.05, confidence: c) }
        let t = ReferenceAnalysisSession.merge([o(0, "HELLO W0RLD"), o(15, "HELLO WORLD", 0.8, 0.9), o(30, "HELLO WORLD"), o(30, "OTHER", 0.1), o(120, "HELLO WORLD")], frameCount: 150, fps: 30)
        #expect(t.count == 3)
        #expect(t[0].string == "HELLO WORLD" && t[0].startFrame == 0 && t[0].endFrame == 45)
    }
}

@Suite struct ReconstructionTests {
    static let reference: ReferenceBlueprint = {
        let a = Scene(seed: 21), b = Scene(seed: 22, tint: [0.6, 0.8, 1.1]), c = Scene(seed: 23)
        let ease = SegmentCurve.easyEase
        var f = (0..<30).map { a.frame(scale: 1 + 0.2 * ease.progress(Double($0) / 29)) }
        f += (0..<25).map { b.frame(x: Double($0) * 0.004) }
        f += (0..<35).map { c.frame(x: 0.015 * sin(Double($0) * 1.8), y: 0.01 * cos(Double($0) * 2)) }
        var s = ReferenceAnalysisSession(width: 1080, height: 1920, frameRate: 30)
        f.forEach { s.add($0) }
        return s.finish(audio: AudioAnalyzer.analyze(clickTrack(bpm: 120, seconds: 3, offset: 0), sampleRate: 22050))
    }()

    @Test func buildsEditableLayers() {
        let p = testProject(), bp = Self.reference
        let asg = MediaMatcher.assign(bp, assets: p.assets)
        #expect(asg.count == 3 && Set(asg.map(\.assetID)).count == 3, "each clip is used once before repeating")
        let c = Reconstructor.build(bp, assignments: asg, assets: p.assets)
        #expect(c.layers.map(\.startFrame) == [0, 30, 55] && c.durationFrames == 90)
        #expect(c.layers[0].transform.scale.isAnimated)
        #expect(c.layers[2].effects.contains { $0.type == "shake" })
        #expect(c.layers.allSatisfy { $0.effects.first?.type == "colorMatch" })
        #expect(c.markers.contains { $0.kind == .cut })
    }

    @Test(arguments: [nil, (1920, 1080), (1080, 1080)] as [(Int, Int)?]) func framesStayCovered(_ size: (Int, Int)?) {
        let p = testProject()
        var o = ReconstructionOptions(); o.width = size?.0; o.height = size?.1
        let c = Reconstructor.build(Self.reference, assignments: MediaMatcher.assign(Self.reference, assets: p.assets), assets: p.assets, options: o)
        if let size { #expect(c.width == size.0 && c.height == size.1) }
        var q = p; q.main = c; q.compositions = [c]; q.mainCompositionID = c.id
        for f in 0..<90 {
            for l in FrameEvaluator(project: q).evaluate(c, frame: Double(f)).layers {
                let inv = l.matrices[0].inverted()!
                for (x, y) in [(0.0, 0.0), (Double(c.width), 0), (0, Double(c.height)), (Double(c.width), Double(c.height))] {
                    let u = inv.apply(x, y)
                    #expect(u.x > -2 && u.y > -2 && u.x < l.contentWidth + 2 && u.y < l.contentHeight + 2, "frame \(f)")
                }
            }
        }
    }

    @Test func missingFootageBecomesPlaceholders() {
        let c = Reconstructor.build(Self.reference, assignments: [], assets: [])
        #expect(c.layers.allSatisfy { if case .placeholder = $0.content { true } else { false } })
    }

    @Test func regenerateKeepsLockedAndUserLayers() {
        let p = testProject(), asg = MediaMatcher.assign(Self.reference, assets: p.assets)
        var c = Reconstructor.build(Self.reference, assignments: asg, assets: p.assets)
        c.layers[1].isReconstructionLocked = true
        c.layers[1].transform.rotation = AnimatedValue(12)
        c.layers.append(Layer(name: "Mine", content: .solid(.white), durationFrames: 5))
        let d = Reconstructor.build(Self.reference, assignments: asg, assets: p.assets, existing: c)
        #expect(d.layers.first { $0.referenceShot == 1 } == c.layers[1])
        #expect(d.layers.filter { $0.name == "Mine" }.count == 1 && d.id == c.id)
    }

    @Test func shortClipsSlowDownInsteadOfRunningOut() {
        var a = MediaAsset(name: "s", kind: .video, fileName: "s", duration: 0.5, width: 100, height: 100, frameRate: 30)
        a.descriptors = [ShotDescriptor()]
        let c = Reconstructor.build(Self.reference, assignments: MediaMatcher.assign(Self.reference, assets: [a]), assets: [a])
        for l in c.layers { for f in 0..<l.durationFrames { #expect(l.sourceTime(atCompFrame: Double(l.startFrame + f), frameRate: 30) <= 0.501) } }
    }

    @Test func matcherPrefersSimilarFootage() {
        func asset(_ n: String, _ l: Double) -> MediaAsset {
            var a = MediaAsset(name: n, kind: .image, fileName: n, width: 10, height: 10)
            var d = ShotDescriptor(); d.luma = l; d.meanColor = [l, l, l]; a.descriptors = [d]; return a
        }
        var bp = ReferenceBlueprint(width: 100, height: 100, frameRate: 30, frameCount: 60)
        for (i, l) in [0.9, 0.1].enumerated() { var s = ReferenceBlueprint.Shot(startFrame: i * 30, endFrame: i * 30 + 30); s.descriptor.luma = l; s.descriptor.meanColor = [l, l, l]; bp.shots.append(s) }
        let dark = asset("dark", 0.12), light = asset("light", 0.85)
        #expect(MediaMatcher.assign(bp, assets: [dark, light]).map(\.assetID) == [light.id, dark.id])
        let fixed = ClipAssignment(shot: 0, assetID: dark.id, sourceStart: 0)
        #expect(MediaMatcher.assign(bp, assets: [dark, light], fixed: [fixed]).map(\.assetID) == [dark.id, light.id])
    }

    @Test func scoreMeasuresRealDifferences() {
        let r = Self.reference
        let same = MatchScorer.compare(reference: r, result: r)
        #expect(same.overall! > 0.97, "\(same)")
        #expect(same["text"]?.score == nil, "nothing to measure is reported as such")
        let a = Scene(seed: 31), b = Scene(seed: 32)
        let other = analyse((0..<45).map { _ in a.frame() } + (0..<45).map { b.frame(rotation: Double($0)) })
        let bad = MatchScorer.compare(reference: r, result: other)
        #expect(bad["cuts"]!.score! < 0.3 && bad.overall! < same.overall! - 0.3)
        // Different scenery with identical editing must still score well.
        let x = Scene(seed: 41), y = Scene(seed: 42, tint: [0.6, 0.8, 1.1]), z = Scene(seed: 43)
        var f = (0..<30).map { x.frame(scale: 1 + 0.2 * SegmentCurve.easyEase.progress(Double($0) / 29)) }
        f += (0..<25).map { y.frame(x: Double($0) * 0.004) }
        f += (0..<35).map { z.frame(x: 0.015 * sin(Double($0) * 1.8), y: 0.01 * cos(Double($0) * 2)) }
        let twin = MatchScorer.compare(reference: r, result: analyse(f))
        #expect(twin.overall! > 0.8, "\(twin)")
    }

    @Test func blueprintIsMachineReadable() throws {
        let d = try JSONEncoder().encode(Self.reference)
        #expect(try JSONDecoder().decode(ReferenceBlueprint.self, from: d) == Self.reference)
    }

    @Test func styles() throws {
        let s = EditStyle(from: Self.reference, name: "Mine", category: "Fan edits")
        #expect(s.clipLengths.count == 3 && s.color?.histogram.isEmpty == true)
        #expect(try EditStyle.decode(s.encoded()) == s)
        let audio = AudioAnalyzer.analyze(clickTrack(bpm: 120, seconds: 12, offset: 0), sampleRate: 22050)
        let plan = EditStyle.fromPrompt("fast velocity edit with silver-blue coloring and dramatic zooms").plan(duration: 12, audio: audio)
        #expect(plan.shots.first?.startFrame == 0 && plan.shots.last?.endFrame == 360)
        #expect(zip(plan.shots, plan.shots.dropFirst()).allSatisfy { $0.endFrame == $1.startFrame })
        #expect(plan.transitions.count == plan.shots.count - 1)
        let onBeat = plan.transitions.filter { t in audio.beats.contains { abs($0 * 30 - Double(t.frame)) <= 1 } }.count
        #expect(Double(onBeat) / Double(plan.transitions.count) > 0.8)
        let again = EditStyle.fromPrompt("fast velocity edit with silver-blue coloring and dramatic zooms").plan(duration: 12, audio: audio)
        #expect(plan.transitions == again.transitions && plan.shots.map(\.endFrame) == again.shots.map(\.endFrame), "same seed, same plan")
        let h = EditStyle.hybrid([s, .fromPrompt("emotional")], name: "Mix")!
        #expect(h.transitions["crossfade"]! > 0 && abs(h.transitions.values.reduce(0, +) - 1) < 1e-6)
        let c = Reconstructor.build(plan, assignments: [], assets: [])
        #expect(c.width == 1080 && c.layers.contains { $0.transform.scale.isAnimated })
    }
}

@Suite struct AssistantTests {
    private func run(_ s: String, _ p: inout Project) throws -> String { try EditingAssistant.apply(EditingAssistant.parse(s, project: p), to: &p) }

    @Test func commandsFromTheBrief() throws {
        var p = testProject()
        p.compositions[0].markers = [Marker(frame: 10, kind: .drop), Marker(frame: 40, kind: .drop), Marker(frame: 5, kind: .beat)]
        _ = try run("Add a shake on every beat drop", &p)
        #expect(p.main.layers[0].effects.first?.type == "shake")
        let amp = p.main.layers[0].effects[0].parameters["amplitude"]!
        #expect(amp.value(at: 9) == 0 && amp.value(at: 10) > 20 && amp.value(at: 25) < 1)
        #expect(p.main.layers[2].effects.isEmpty)

        _ = try run("Add more motion blur.", &p)
        #expect(p.main.layers.allSatisfy { $0.motionBlur && $0.shutterAngle == 360 })

        p.assets.append(MediaAsset(name: "Minecraft run.mp4", kind: .video, fileName: "m.mp4", duration: 9, width: 10, height: 10, frameRate: 60))
        _ = try run("Replace clip three with this Minecraft recording", &p)
        #expect(p.main.layers[2].content.assetID == p.assets.last!.id)

        _ = try run("add velocity to clip 1", &p)
        #expect(p.main.layers[0].timeRemap?.isAnimated == true && p.main.layers[1].timeRemap == nil)
        _ = try run("Make the velocity smoother", &p)
        #expect(p.main.layers[0].timeRemap!.keyframes.allSatisfy { $0.curve == .easyEase })

        let a = p.main.layers[0].id, b = p.main.layers[1].id
        try TransitionBuilder.apply(.zoom, to: &p.compositions[0], outgoing: a, incoming: b, frames: 8)
        p.compositions[0].layers[0].effects.append(EffectCatalog["glow"]!.make())
        p.compositions[0].layers[2].effects.append(EffectCatalog["glow"]!.make())
        _ = try run("Remove the glow from the first transition.", &p)
        #expect(!p.main.layers[0].effects.contains { $0.type == "glow" } && p.main.layers[2].effects.contains { $0.type == "glow" })

        _ = try run("Create an emotional cinematic ending", &p)
        #expect(p.main.layers.contains { $0.name == "Fade to black" })
        _ = try run("Make this look like a professional After Effects fan edit", &p)
        #expect(p.main.layers.contains { $0.name == "Velocity Punch" })
        _ = try run("add text “The end”", &p)
        #expect(p.main.layers.last?.content == .text(TextSpec("The end")))
    }

    @Test func refusesInsteadOfGuessing() {
        var p = testProject()
        let before = p
        for s in ["banana", "", "replace clip 9 with x", "replace clip 1 with unicorn", "make the coloring look like the reference", "add a shake on every beat",
                  "make the text appear when I start speaking", "remove the glow", "lower the music when I talk"] {
            #expect(throws: (any Error).self, "\(s)") { try run(s, &p) }
        }
        #expect(p == before)
    }

    @Test func lockedLayersAreLeftAlone() throws {
        var p = testProject()
        p.compositions[0].layers[1].isLocked = true
        _ = try run("add glow", &p)
        #expect(p.main.layers.map(\.effects.count) == [1, 0, 1])
    }

    @Test func catalogIsConsistent() {
        #expect(Set(EffectCatalog.all.map(\.id)).count == EffectCatalog.all.count)
        for d in EffectCatalog.all { for s in d.parameters { #expect(s.range.contains(s.defaultValue), "\(d.id).\(s.id)") } }
        for p in EffectPreset.builtIn { #expect(p.unsupportedEffects.isEmpty) }
    }
}
