import Foundation
import Testing
@testable import ZMFCore

@Suite struct ExpressionTests {
    let comp: Composition, layer: Layer, project: Project
    init() {
        var c = Composition(name: "C", width: 1000, height: 500, frameRate: 10, durationFrames: 100)
        var a = Layer(name: "Box", content: .shape(ShapeSpec(.rectangle)), startFrame: 10, durationFrames: 50)
        a.transform.rotation = AnimatedValue(keyframes: [Keyframe(0, 0, .linear), Keyframe(10, 90, .linear)])
        a.transform.positionX = AnimatedValue(120)
        var b = Layer(name: "Ctrl", content: .null, durationFrames: 100)
        b.transform.opacity = AnimatedValue(40)
        c.layers = [a, b]
        c.audioLevels = (0..<100).map { Float($0) / 100 }
        comp = c; layer = a; project = Project(name: "P", composition: c)
    }
    func run(_ s: String, _ p: TransformProperty = .rotation, frame: Double = 5) throws -> Double {
        try Expression.check(s, on: layer, path: .transform(p), comp: comp, project: project, frame: frame)
    }

    @Test(arguments: [("1 + 2 * 3", 7.0), ("(1 + 2) * 3 % 4", 1), ("-2 ** 2", -4), ("value", 45), ("time", 1.5), ("inPoint + outPoint", 7), ("index", 2), ("thisComp.width / 2", 500),
                      ("var a = 4; a * a", 16), ("a = 2; if (a > 1) { 10 } else { 20 }", 10), ("time > 5 ? 1 : 0", 0), ("linear(time, 1, 2, 0, 100)", 50), ("clamp(9, 0, 5)", 5), ("Math.max(1, 7, 3)", 7),
                      ("ease(0.25, 0, 1)", 0.15625), ("thisComp.layer(\"Ctrl\").transform.opacity", 40), ("thisComp.layer(1).opacity", 40), ("transform.position[0]", 120), ("position", 120),
                      ("valueAtTime(1.2)", 18), ("rotation.valueAtTime(1.2)", 18), ("audio", 0.15), ("posterizeTime(2); value", 45), ("Math.round(Math.PI * 100) / 100 // comment", 3.14), ("1e2 + .5", 100.5), ("!0 && 3", 3)])
    func evaluates(_ c: (String, Double)) throws { #expect(abs(try run(c.0) - c.1) < 1e-6, "\(c.0)") }

    @Test(arguments: ["", "1 +", "foo", "foo(1)", "wiggle(1)", "\"text\"", "1 / 0", "Math.sin()", "(1", "1 @ 2", "thisComp.layer(\"Nope\").opacity", "loopOut(\"spiral\")", String(repeating: "(", count: 200), "var = 3", "while (1) {}"])
    func rejects(_ s: String) { #expect(throws: ExpressionError.self) { try run(s) } }

    @Test func wiggleIsRepeatableBoundedAndSmooth() throws {
        let v = try (0..<300).map { try run("wiggle(2, 30) - value", frame: Double($0) / 3) }
        #expect(v.allSatisfy { abs($0) <= 30 } && (v.max()! - v.min()!) > 20)
        #expect(zip(v, v.dropFirst()).allSatisfy { abs($0 - $1) < 12 })
        #expect(try run("wiggle(2, 30)", frame: 7) == run("wiggle(2, 30)", frame: 7))
        #expect(try run("wiggle(2, 30) - value", .positionY, frame: 7) != run("wiggle(2, 30) - value", frame: 7))
    }

    @Test func loops() throws {
        #expect(abs(try run("loopOut(\"cycle\")", frame: 23) - 27) < 1e-6)
        #expect(abs(try run("loopOut(\"pingpong\")", frame: 13) - 63) < 1e-6)
        #expect(abs(try run("loopOut(\"offset\")", frame: 13) - 117) < 1e-6)
        #expect(abs(try run("loopOut(\"continue\")", frame: 20) - 180) < 1e-3)
        #expect(abs(try run("loopIn(\"cycle\")", frame: -3) - 63) < 1e-6)
    }

    @Test func evaluatorUsesExpressionsAndSurvivesBrokenOnes() throws {
        var p = project
        p.main.layers[0].expressions[PropertyPath.transform(.rotation).key] = "value + 10"
        var e = FrameEvaluator(project: p)
        #expect(e.value(p.main.layers[0], .transform(.rotation), at: 5, in: p.main) == 55)
        p.main.layers[0].expressions[PropertyPath.transform(.rotation).key] = "value +"
        e = FrameEvaluator(project: p)
        #expect(e.value(p.main.layers[0], .transform(.rotation), at: 5, in: p.main) == 45)
        // Two layers that read each other must not hang.
        p.main.layers[0].expressions[PropertyPath.transform(.opacity).key] = "thisComp.layer(\"Ctrl\").opacity"
        p.main.layers[1].expressions[PropertyPath.transform(.opacity).key] = "thisComp.layer(\"Box\").opacity"
        e = FrameEvaluator(project: p)
        #expect(e.value(p.main.layers[0], .transform(.opacity), at: 5, in: p.main).isFinite)
    }

    @Test func bakingReproducesTheExpression() throws {
        var p = project
        p.main.layers[0].expressions["rotation"] = nil
        p.main.layers[0].expressions[PropertyPath.transform(.rotation).key] = "Math.sin(time * 3) * 50"
        let e = FrameEvaluator(project: p), l = p.main.layers[0], baked = e.bakeExpression(l, .transform(.rotation), in: p.main)
        for f in 0..<50 { #expect(abs(baked.value(at: Double(f)) - e.value(l, .transform(.rotation), at: Double(f), in: p.main)) < 2) }
    }
    @Test func everyPresetRuns() throws { for p in Expression.presets { _ = try run(p.source) } }
}

@Suite struct KeyframeOperationTests {
    let v = AnimatedValue(keyframes: [Keyframe(10, 0, .bezier(x1: 0.8, y1: 0, x2: 0.9, y2: 0.4)), Keyframe(20, 100, .easyEase), Keyframe(40, 50, .linear)])
    @Test func reverseMirrorsTheMovement() {
        let r = v.reversed()
        for f in stride(from: 10.0, through: 40, by: 1.7) { #expect(abs(r.value(at: f) - v.value(at: 50 - f)) < 0.05, "\(f)") }
    }
    @Test func scaleCopyPaste() {
        let s = v.scaled(time: 2, value: 0.5)
        #expect(s.keyframes.map(\.frame) == [10, 30, 70] && s.keyframes.map(\.value) == [0, 50, 25])
        let p = AnimatedValue(5).pasting(v.copied(), at: 100)
        #expect(p.keyframes.map(\.frame) == [100, 110, 130] && p.value(at: 110) == 100)
        #expect(v.removing(Set(v.keyframes.map(\.id))).keyframes.isEmpty)
    }
    @Test func velocityRoundTrip() throws {
        let c = SegmentCurve.fromVelocity(outSpeed: 0, outInfluence: 75, inSpeed: 300, inInfluence: 20, delta: 100, seconds: 0.5)
        let r = try #require(c.velocity(delta: 100, seconds: 0.5))
        #expect(abs(r.outSpeed) < 1e-9 && abs(r.outInfluence - 75) < 1e-9 && abs(r.inSpeed - 300) < 1e-6 && abs(r.inInfluence - 20) < 1e-9)
    }
}

@Suite struct Geometry3DTests {
    @Test func homographyInverseAndProjection() throws {
        let m = Matrix4.rotateY(40).then(.translate(100, -50, 1800))
        let h = Homography(plane: m, focal: 1500, cx: 540, cy: 960), i = try #require(h.inverted())
        for (x, y) in [(0.0, 0.0), (200, -300), (-250, 400)] {
            let p = h.apply(x, y), q = i.apply(p.x, p.y), w = m.apply(x, y, 0)
            #expect(abs(q.x - x) < 1e-6 && abs(q.y - y) < 1e-6)
            #expect(abs(p.x - (540 + w.x * 1500 / w.z)) < 1e-6)
        }
    }
    @Test func cameraPresetsKeepLookingAtTheScene() throws {
        for (w, h) in [(1080, 1920), (1920, 1080)] {
            for m in [CameraMove.orbit, .crane, .pushIn, .pullOut] {
                var c = Composition(name: "C", width: w, height: h, frameRate: 30, durationFrames: 61)
                var l = Layer(name: "Card", content: .solid(.white), durationFrames: 61); l.is3D = true
                var cam = Layer(name: "Cam", content: .camera(CameraSpec()), durationFrames: 61); cam.is3D = true
                m.apply(to: &cam, compHeight: Double(h))
                c.layers = [l, cam]
                let e = FrameEvaluator(project: Project(name: "P", composition: c))
                func corners(_ f: Double) throws -> [(x: Double, y: Double)] {
                    let r = try #require(e.evaluate(c, frame: f).layers.first), q = try #require(r.matrices.first)
                    return [(0.5, 0.5), (0, 0), (1, 1)].map { q.apply($0.0 * r.contentWidth, $0.1 * r.contentHeight) }
                }
                for f in stride(from: 0.0, through: 60, by: 7.5) {
                    let p = try corners(f)[0]
                    #expect(abs(p.x - Double(w) / 2) < Double(w) * 0.012 && abs(p.y - Double(h) / 2) < Double(h) * 0.012, "\(m) \(f) \(p)")
                }
                let a = try corners(0), b = try corners(60)
                #expect(abs(a[1].x - b[1].x) + abs(a[1].y - b[1].y) > 20, "\(m) moves")
            }
        }
        var still = Layer(name: "Cam", content: .camera(CameraSpec()), durationFrames: 60)
        CameraMove.handheld.apply(to: &still, compHeight: 1920); #expect(still.expressions.count == 3)
        CameraMove.reset.apply(to: &still, compHeight: 1920); #expect(still.expressions.isEmpty && still.transform == Transform())
    }
    @Test func cameraMovesAndDepth() throws {
        var c = Composition(name: "C", width: 1000, height: 1000, frameRate: 30, durationFrames: 30)
        func card(_ name: String, z: Double) -> Layer {
            var l = Layer(name: name, content: .solid(.white), durationFrames: 30); l.is3D = true; l.transform.positionZ = AnimatedValue(z); l.transform.positionX = AnimatedValue(100); return l
        }
        c.layers = [card("near", z: -300), card("far", z: 900)]
        var p = Project(name: "P", composition: c)
        func resolved() -> [ResolvedLayer] { FrameEvaluator(project: p).evaluate(p.main, frame: 0).layers }
        var r = resolved()
        // The far card is drawn first although it is listed on top.
        #expect(r.map(\.layer.name) == ["far", "near"])
        let farX = r[0].matrices[0].apply(500, 500).x, nearX = r[1].matrices[0].apply(500, 500).x
        #expect(farX > 500 && farX < 600 && nearX > 600)
        var cam = Layer(name: "Cam", content: .camera(CameraSpec()), durationFrames: 30)
        cam.transform.positionX = AnimatedValue(100)
        p.main.layers.append(cam)
        r = resolved()
        // The camera now looks straight at both of them.
        #expect(r.count == 2 && r.allSatisfy { abs($0.matrices[0].apply(500, 500).x - 500) < 1e-6 })
        // A flat layer at z = 0 is pixel-identical whether or not it is 3D.
        p.main.layers = [Layer(name: "flat", content: .solid(.white), durationFrames: 30)]
        let a = resolved()[0].matrices[0]
        p.main.layers[0].is3D = true
        let b = resolved()[0].matrices[0]
        for (x, y) in [(0.0, 0.0), (1000, 1000)] { #expect(abs(a.apply(x, y).x - b.apply(x, y).x) < 1e-6 && abs(a.apply(x, y).y - b.apply(x, y).y) < 1e-6) }
    }
}

@Suite struct ParticleTests {
    @Test func everyPresetIsDeterministicAndBounded() {
        for s in ParticleSpec.presets {
            let a = ParticleSystem.instances(s, time: 3.3), b = ParticleSystem.instances(s, time: 3.3)
            #expect(a == b && !a.isEmpty && a.count <= ParticleSystem.limit, "\(s.preset)")
            #expect(a.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.size > 0 && (0...1).contains($0.a) }, "\(s.preset)")
            // Moving on by a millisecond barely changes anything: no popping between frames.
            let c = ParticleSystem.instances(s, time: 3.301)
            #expect(abs(c.count - a.count) < 6)
        }
    }
    @Test func motionFollowsGravityAndPrewarm() {
        var s = ParticleSpec(); s.speed = 0; s.gravity = 100; s.rate = 10; s.life = 2; s.lifeVariance = 0; s.prewarm = false; s.turbulence = 0
        #expect(ParticleSystem.instances(s, time: 0).count == 1)
        let one = ParticleSystem.instances(s, time: 1).first
        #expect(abs((one?.y ?? 0) - 50) < 1e-3)
        s.prewarm = true
        #expect(ParticleSystem.instances(s, time: 0).count >= 19)
        s.audioReaction = 1
        let quiet = ParticleSystem.instances(s, time: 1), loud = ParticleSystem.instances(s, time: 1) { _ in 1 }
        #expect(loud[3].size > quiet[3].size * 2)
    }
}

@Suite struct TextAnimatorTests {
    @Test func everyMotionEndsAtRest() {
        for m in TextAnimator.Motion.allCases where !m.isLooping {
            for o in TextAnimator.Order.allCases {
                let a = TextAnimator(m, order: o, out: false), s = a.state(3, of: 8, time: 5, length: 6)
                #expect(abs(s.opacity - 1) < 1e-6 && abs(s.dx) + abs(s.dy) + abs(s.rotation) < 1e-6 && abs(s.scale - 1) < 1e-6, "\(m) \(o)")
                #expect(a.state(3, of: 8, time: 0, length: 6).opacity == 0)
            }
        }
        let out = TextAnimator(.fade, out: true)
        #expect(out.state(0, of: 3, time: 6, length: 6).opacity == 0 && out.state(0, of: 3, time: 3, length: 6).opacity == 1)
    }
}

@Suite struct AudioEffectTests {
    static let rate = AudioMixer.sampleRate
    static func tone(_ hz: Double, _ seconds: Double, _ amp: Float = 0.3) -> MemoryPCMSource {
        let x = (0..<Int(seconds * rate)).map { amp * Float(sin(2 * .pi * hz * Double($0) / rate)) }
        return MemoryPCMSource(StereoBuffer(left: x, right: x))
    }
    func mixer(_ s: MemoryPCMSource, _ fx: AudioEffects?, seconds: Double = 2) -> (AudioMixer, Composition) {
        var c = Composition(name: "C", frameRate: 30, durationFrames: Int(seconds * 30))
        let asset = MediaAsset(name: "a", kind: .audio, fileName: "a.wav", duration: seconds)
        var l = Layer(name: "A", content: .audio(assetID: asset.id), durationFrames: c.durationFrames); l.audioEffects = fx
        c.layers = [l]
        var p = Project(name: "P", composition: c); p.assets = [asset]
        return (AudioMixer(project: p, sources: [asset.id: s]), c)
    }
    func rms(_ x: ArraySlice<Float>) -> Float { (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot() }

    @Test func splitsJoinExactly() {
        for (name, fx) in AudioEffects.presets {
            let (m, c) = mixer(Self.tone(220, 2), fx)
            let whole = m.render(c, from: 20_000, count: 9000)
            let a = m.render(c, from: 20_000, count: 3333), b = m.render(c, from: 23_333, count: 5667)
            #expect(whole.left == a.left + b.left, "\(name)")
            #expect(whole.left.allSatisfy { $0.isFinite })
        }
    }
    @Test func equaliserAndFilters() {
        func level(_ hz: Double, _ f: (inout AudioEffects) -> Void) -> Float {
            var fx = AudioEffects(); f(&fx)
            let (m, c) = mixer(Self.tone(hz, 1, 0.1), fx, seconds: 1), (d, e) = mixer(Self.tone(hz, 1, 0.1), nil, seconds: 1)
            return 20 * log10(rms(m.render(c, from: 16_000, count: 9600).left[...]) / rms(d.render(e, from: 16_000, count: 9600).left[...]))
        }
        #expect(abs(level(50) { $0.bass = 6 } - 6) < 0.5)
        #expect(abs(level(5000) { $0.bass = 6 }) < 0.3)
        #expect(abs(level(12_000) { $0.treble = -6 } + 6) < 0.5)
        #expect(level(100) { $0.lowCut = 1000 } < -30)
        #expect(level(10_000) { $0.highCut = 1000 } < -30)
    }
    @Test func pitchMovesTheTone() {
        var fx = AudioEffects(); fx.pitch = 12
        let (m, c) = mixer(Self.tone(300, 2), fx)
        let x = m.render(c, from: 24_000, count: 48_000).left
        func power(_ hz: Double) -> Double {
            var re = 0.0, im = 0.0
            for (i, v) in x.enumerated() { let p = 2 * .pi * hz * Double(i) / Self.rate; re += Double(v) * cos(p); im += Double(v) * sin(p) }
            return re * re + im * im
        }
        // Grains smear a pure tone a little, so look at the energy near it.
        let near = stride(from: 540.0, through: 660, by: 5).map(power).reduce(0, +), old = stride(from: 240.0, through: 360, by: 5).map(power).reduce(0, +)
        #expect(near > old * 20)
    }
    @Test func reverbRingsOnAfterTheSound() {
        var x = [Float](repeating: 0, count: 96_000); for i in 1000..<3000 { x[i] = Float(sin(Double(i) * 0.05)) * 0.5 }
        var fx = AudioEffects(); fx.reverb = 0.6; fx.reverbSize = 1
        let (m, c) = mixer(MemoryPCMSource(StereoBuffer(left: x, right: x)), fx)
        let y = m.render(c, from: 0, count: 90_000)
        #expect(rms(y.left[6000..<12_000]) > 0.003 && rms(y.left[60_000..<90_000]) < 0.0005)
        #expect(y.left != y.right)
    }
    @Test func levelsFollowTheSound() {
        var x = [Float](repeating: 0, count: 96_000); for i in 48_000..<96_000 { x[i] = 0.4 * Float(sin(2 * .pi * 60 * Double(i) / Self.rate)) }
        let (m, c) = mixer(MemoryPCMSource(StereoBuffer(left: x, right: x)), nil)
        let l = m.levels(c)
        #expect(l.audio.count == 60 && l.audio[10] == 0 && l.audio[45] > 0.8 && l.bass[45] > 0.8)
    }
}

@Suite struct ObjectRotationTests {
    /// Models and extruded text turn inside their own picture; flat layers tilt their picture.
    @Test func objectsTurnAndFlatLayersTilt() throws {
        func resolved(_ extrusion: Double, _ frame: Double) throws -> ResolvedLayer {
            var t = TextSpec("H"); t.extrusion = extrusion
            var l = Layer(name: "T", content: .text(t), durationFrames: 30); l.is3D = true
            l.transform.rotationY = AnimatedValue(keyframes: [Keyframe(0, 0, .linear), Keyframe(20, 80, .linear)]); l.transform.rotationX = AnimatedValue(15)
            var c = Composition(name: "C", width: 400, height: 400, frameRate: 30, durationFrames: 30); c.layers = [l]
            return try #require(FrameEvaluator(project: Project(name: "P", composition: c)).evaluate(c, frame: frame).layers.first)
        }
        let a = try resolved(20, 0), b = try resolved(20, 10)
        #expect(a.objectRotation == (15, 0) && b.objectRotation.x == 15 && abs(b.objectRotation.y - 40) < 1e-6)
        #expect(a.matrices == b.matrices)
        let c = try resolved(0, 0), d = try resolved(0, 10)
        #expect(d.objectRotation == (0, 0) && c.matrices != d.matrices)
    }
}

@Suite struct MigrationTests {
    /// Written by the version 1 app, not by today's encoder.
    @Test func versionOneProjectOpens() throws {
        let url = try #require(Bundle.module.url(forResource: "project-v1", withExtension: "json", subdirectory: "Fixtures"))
        let p = try ProjectArchive.decode(Data(contentsOf: url)), l = p.main.layers
        #expect(p.schemaVersion == Project.currentSchemaVersion && p.name == "Old project" && l.count == 3)
        #expect(l[0].masks.count == 2 && l[0].masks[0].centerX.value(at: 0) == 0.25 && l[0].masks[0].mode == .intersect)
        #expect(l[0].transform.scale.keyframes.count == 2 && l[0].transform.rotationY.value(at: 0) == 0)
        guard case .text(let t) = l[0].content else { Issue.record("no text"); return }
        #expect(t.string == "Hello" && t.alignment == .center && t.animator == nil)
        #expect(l[1].parentID == l[0].id && l[1].blendMode == .screen && l[1].effects.first?.type == "glow")
        #expect(try ProjectArchive.decode(ProjectArchive.encode(p)) == p)
    }
}
