import Foundation
import Testing
@testable import ZMFCore

@Suite struct KeyframeTests {
    @Test func interpolation() {
        let v = AnimatedValue(keyframes: [Keyframe(10, 100, .linear), Keyframe(0, 0, .linear), Keyframe(20, 50, .hold)])
        #expect(v.value(at: -5) == 0)
        #expect(v.value(at: 5) == 50)
        #expect(v.value(at: 15) == 75)
        #expect(v.value(at: 99) == 50)
        let h = AnimatedValue(keyframes: [Keyframe(0, 1, .hold), Keyframe(10, 2, .linear)])
        #expect(h.value(at: 9.9) == 1)
        #expect(h.value(at: 10) == 2)
    }

    @Test func everyCurveHitsItsEndpoints() {
        for (name, c) in SegmentCurve.presets where c != .hold {
            #expect(abs(c.progress(0)) < 1e-6, "\(name)")
            #expect(abs(c.progress(1) - 1) < 1e-6, "\(name)")
            #expect(abs(c.progress(0.0001)) < 0.02, "\(name) starts continuously")
            #expect(abs(c.progress(0.9999) - 1) < 0.02, "\(name) ends continuously")
        }
        #expect(SegmentCurve.overshoot.progress(0.6) > 1)
        #expect(abs(SegmentCurve.easyEase.progress(0.5) - 0.5) < 1e-6)
    }

    @Test func editing() {
        var v = AnimatedValue(5)
        v.set(7, at: 3)
        #expect(!v.isAnimated && v.base == 7)
        v.setKeyframe(1, at: 0); v.setKeyframe(2, at: 10); v.setKeyframe(3, at: 10)
        #expect(v.keyframes.count == 2 && v.value(at: 10) == 3)
        v.moveKeyframe(v.keyframes[0].id, toFrame: 50, value: 1)
        #expect(v.keyframes[0].frame == 9, "a key can't cross its neighbour")
        v.removeKeyframe(v.keyframes[0].id); v.removeKeyframe(v.keyframes[0].id)
        #expect(!v.isAnimated && v.base == 3)
    }

    @Test func fittingRecoversAnEasedMoveWithFewKeys() {
        let truth = AnimatedValue(keyframes: [Keyframe(0, 0, .bezier(x1: 0.8, y1: 0, x2: 0.2, y2: 1)), Keyframe(40, 100, .hold), Keyframe(60, 100, .linear)])
        let s = truth.sampled(frames: 61)
        let fit = CurveFitting.fit(s, tolerance: 1)
        #expect(fit.keyframes.count <= 5)
        #expect(zip(s, fit.sampled(frames: 61)).allSatisfy { abs($0 - $1) <= 1.0001 })
        #expect(!CurveFitting.fit([3, 3.01, 2.99], tolerance: 0.1).isAnimated)
    }

    @Test func velocityRemapCoversExactlyTheSource() {
        for p in VelocityPreset.allCases {
            let r = Velocity.remap(frames: 60, frameRate: 30, sourceStart: 2, sourceDuration: 1.5, speed: p.speed)
            #expect(abs(r.value(at: 0) - 2) < 1e-6 && abs(r.value(at: 59) - 3.5) < 1e-6)
            let s = r.sampled(frames: 60)
            #expect(zip(s, s.dropFirst()).allSatisfy { $1 >= $0 - 1e-6 }, "\(p) never runs backwards")
        }
    }
}

@Suite struct ArchiveTests {
    @Test func roundTripsEverything() throws {
        var p = testProject()
        var e = Effect("glow", ["radius": 20], confidence: 0.4)
        e.parameters["intensity"] = AnimatedValue(keyframes: [Keyframe(0, 0, .elasticOut), Keyframe(10, 1, .bezier(x1: 0.1, y1: 0, x2: 0.3, y2: 1))])
        p.compositions[0].layers[0].effects = [e]
        p.compositions[0].layers[1].trackMatte = TrackMatte(layerID: p.main.layers[0].id, mode: .luma)
        p.compositions[0].layers[2].masks = [Mask(shape: .ellipse)]
        p.compositions[0].layers.append(Layer(name: "T", content: .text(TextSpec("Hé 🎬")), durationFrames: 5))
        p.blueprint = analyse([Scene(seed: 1).frame(), Scene(seed: 1).frame()])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zmfproject")
        defer { try? FileManager.default.removeItem(at: dir) }
        try ProjectArchive.save(p, to: dir)
        #expect(try ProjectArchive.load(from: dir) == p)
        #expect(ProjectArchive.missingMedia(p, in: dir).count == 3)
        try Data([1]).write(to: ProjectArchive.mediaURL(p.assets[0], in: dir))
        #expect(ProjectArchive.missingMedia(p, in: dir).count == 2)
    }

    @Test func refusesNewerAndDamagedFiles() throws {
        var p = testProject()
        p.schemaVersion = 99
        let d = try ProjectArchive.encode(p)
        #expect(throws: ProjectArchiveError.newerSchema(found: 99, supported: 1)) { try ProjectArchive.decode(d) }
        #expect(throws: ProjectArchiveError.notAProject) { try ProjectArchive.decode(Data("hi".utf8)) }
        var q = testProject()
        q.assets[0].fileName = "../../etc/passwd"
        #expect(throws: ProjectArchiveError.invalid("unsafe media path")) { try ProjectArchive.decode(ProjectArchive.encode(q)) }
    }

    @Test func migratesStepByStep() throws {
        let p = testProject()
        var j = try JSONSerialization.jsonObject(with: ProjectArchive.encode(p)) as! [String: Any]
        j["schemaVersion"] = 1; j["title"] = j["name"]; j["name"] = nil
        let old = try JSONSerialization.data(withJSONObject: j)
        let m: [Int: ProjectArchive.Migration] = [1: { $0["interim"] = $0["title"] }, 2: { $0["name"] = $0["interim"] }]
        let q = try ProjectArchive.decode(old, migrations: m, target: 3)
        #expect(q.name == "Test" && q.schemaVersion == 3)
        #expect(throws: ProjectArchiveError.missingMigration(from: 1)) { try ProjectArchive.decode(old, migrations: [2: { _ in }], target: 3) }
    }
}

@Suite struct TimelineTests {
    @Test func splitIsInvisible() throws {
        var p = testProject(clips: 1, length: 60)
        let id = p.main.layers[0].id
        p.compositions[0].layers[0].speed = 2
        p.compositions[0].layers[0].transform.scale = AnimatedValue(keyframes: [Keyframe(0, 100), Keyframe(59, 200)])
        let before = p
        try p.compositions[0].split(id, at: 20)
        #expect(p.main.layers.count == 2)
        for f in [0, 19, 20, 21, 45, 59] {
            let a = FrameEvaluator(project: before).evaluate(before.main, frame: Double(f)).layers
            let b = FrameEvaluator(project: p).evaluate(p.main, frame: Double(f)).layers
            #expect(a.count == 1 && b.count == 1)
            #expect(abs(a[0].sourceTime - b[0].sourceTime) < 1e-9)
            #expect(abs(a[0].matrices[0].a - b[0].matrices[0].a) < 1e-9)
        }
        #expect(throws: TimelineError.outsideLayer) { try p.compositions[0].split(id, at: 20) }
    }

    @Test func trimKeepsContentInPlace() throws {
        var c = testProject(clips: 1, length: 60).main
        c.layers[0].transform.positionX = AnimatedValue(keyframes: [Keyframe(0, 0, .linear), Keyframe(60, 60, .linear)])
        let t = c.layers[0].sourceTime(atCompFrame: 30, frameRate: 30)
        try c.trimStart(c.layers[0].id, to: 15)
        #expect(c.layers[0].startFrame == 15 && c.layers[0].endFrame == 60)
        #expect(abs(c.layers[0].sourceTime(atCompFrame: 30, frameRate: 30) - t) < 1e-9)
        #expect(abs(c.layers[0].transform.positionX.value(at: 15) - 30) < 1e-9)
    }

    @Test func rippleDeleteClosesGapAndCleansReferences() throws {
        var c = testProject().main
        c.layers[2].parentID = c.layers[1].id
        try c.delete(c.layers[1].id, ripple: true)
        #expect(c.layers.map(\.startFrame) == [0, 30] && c.durationFrames == 60)
        #expect(c.layers[1].parentID == nil)
    }

    @Test func speedChangeKeepsSourceRange() throws {
        var c = testProject().main
        try c.setSpeed(c.layers[0].id, 0.5, ripple: true)
        #expect(c.layers.map(\.startFrame) == [0, 60, 90] && c.durationFrames == 120)
        #expect(abs(c.layers[0].sourceTime(atCompFrame: 60, frameRate: 30) - 1) < 1e-9)
        try c.setSpeed(c.layers[0].id, -0.5)
        #expect(abs(c.layers[0].sourceTime(atCompFrame: 0, frameRate: 30) - 1) < 1e-9)
        #expect(abs(c.layers[0].sourceTime(atCompFrame: 60, frameRate: 30)) < 1e-9)
    }

    @Test func locksCyclesAndSnapping() throws {
        var c = testProject().main
        c.layers[0].isLocked = true
        #expect(throws: TimelineError.layerLocked) { try c.move(c.layers[0].id, toStart: 5) }
        try c.setParent(c.layers[2].id, to: c.layers[1].id)
        #expect(throws: TimelineError.wouldCreateCycle) { try c.setParent(c.layers[1].id, to: c.layers[2].id) }
        #expect(c.snap(32, tolerance: 4) == 30 && c.snap(40, tolerance: 4) == 40)
    }

    @Test func frameRateConversionKeepsRealTime() {
        var c = testProject().main
        c.layers[1].transform.opacity = AnimatedValue(keyframes: [Keyframe(0, 0), Keyframe(15, 100)])
        c.convert(toFrameRate: 60)
        #expect(c.durationFrames == 180 && c.layers[1].startFrame == 60 && c.layers[1].transform.opacity.keyframes[1].frame == 30)
    }

    @Test func precomposeLooksTheSame() {
        var p = testProject()
        let ids = Set(p.main.layers[1...2].map(\.id))
        let holder = p.precompose(ids, name: "Nest")
        #expect(p.main.layers.count == 2 && p.main.layers[1].id == holder && p.main.layers[1].startFrame == 30)
        #expect(p.compositions[1].layers.map(\.startFrame) == [0, 30] && p.compositions[1].durationFrames == 60)
    }

    @Test func undoRedo() {
        var h = UndoHistory<Int>(), v = 0
        for i in 1...3 { h.record("e\(i)", before: v); v = i }
        v = h.undo(current: v)!; v = h.undo(current: v)!
        #expect(v == 1)
        v = h.redo(current: v)!
        #expect(v == 2)
        h.record("new", before: v)
        #expect(!h.canRedo)
    }

    @Test func transitionsWriteRealKeyframes() throws {
        for k in TransitionKind.allCases where k != .cut {
            var c = testProject(clips: 2).main
            let a = c.layers[0].id, b = c.layers[1].id
            try TransitionBuilder.apply(k, to: &c, outgoing: a, incoming: b, frames: 10)
            #expect(!c.layer(b)!.animatedPaths.isEmpty, "\(k)")
            #expect(c.layer(b)!.effects.allSatisfy { EffectCatalog[$0.type] != nil })
            if k != .crossfade { #expect(!c.layer(a)!.animatedPaths.isEmpty) }
        }
        var c = testProject(clips: 2).main
        c.layers[1].sourceStart = 2
        let a = c.layers[0].id, b = c.layers[1].id
        try TransitionBuilder.apply(.crossfade, to: &c, outgoing: a, incoming: b, frames: 10)
        #expect(c.layer(a)!.endFrame == 35 && c.layer(b)!.startFrame == 25)
        #expect(abs(c.layer(b)!.sourceTime(atCompFrame: 30, frameRate: 30) - 2) < 1e-9, "content stays in sync")
        #expect(c.index(of: b)! > c.index(of: a)!)
    }
}

@Suite struct EvaluatorTests {
    @Test func fillAndTransform() {
        var p = testProject(clips: 1)
        // 1920×1080 filling 1080×1920: scaled by 1920/1080 and centred.
        var r = FrameEvaluator(project: p).evaluate(p.main, frame: 0).layers[0]
        #expect(abs(r.contentHeight - 1920) < 1e-6)
        let c = r.matrices[0].apply(r.contentWidth / 2, r.contentHeight / 2)
        #expect(abs(c.x - 540) < 1e-6 && abs(c.y - 960) < 1e-6)
        p.compositions[0].layers[0].focusX = 0
        r = FrameEvaluator(project: p).evaluate(p.main, frame: 0).layers[0]
        #expect(abs(r.matrices[0].apply(0, 0).x) < 1e-6, "cropping stops at the picture's edge")
    }

    @Test func parentingComposes() {
        var c = Composition(name: "c", width: 200, height: 200)
        var n = Layer(name: "null", content: .null, durationFrames: 30)
        n.transform.rotation = AnimatedValue(90); n.transform.positionX = AnimatedValue(10)
        var s = Layer(name: "s", content: .shape(ShapeSpec(.rectangle)), durationFrames: 30)
        s.transform.positionX = AnimatedValue(50); s.parentID = n.id
        c.layers = [n, s]
        let r = FrameEvaluator(project: Project(name: "", composition: c)).evaluate(c, frame: 0).layers
        #expect(r.count == 1)
        let m = r[0].matrices[0].apply(200, 200)
        #expect(abs(m.x - 110) < 1e-6 && abs(m.y - 150) < 1e-6)
    }

    @Test func visibilityMattesAndMotionBlur() {
        var c = Composition(name: "c", width: 100, height: 100, durationFrames: 30)
        var a = Layer(name: "a", content: .solid(.white), durationFrames: 30)
        let m = Layer(name: "m", content: .shape(ShapeSpec(.ellipse)), durationFrames: 10)
        a.trackMatte = TrackMatte(layerID: m.id, mode: .alpha)
        a.motionBlur = true
        a.transform.positionX = AnimatedValue(keyframes: [Keyframe(0, 0, .linear), Keyframe(20, 100, .hold)])
        c.layers = [a, m]
        let ev = FrameEvaluator(project: Project(name: "", composition: c))
        var r = ev.evaluate(c, frame: 5).layers
        #expect(r.count == 1 && r[0].matte?.layers.count == 1)
        #expect(r[0].matrices.count == 12)
        #expect(abs(r[0].matrices.last!.tx - r[0].matrices[0].tx - 2.5) < 1e-6, "180° shutter spans half a frame")
        r = ev.evaluate(c, frame: 25).layers
        #expect(r[0].matrices.count == 1 && r[0].matte?.layers.isEmpty == true)
        c.layers[0].transform.opacity = AnimatedValue(0)
        #expect(FrameEvaluator(project: Project(name: "", composition: c)).evaluate(c, frame: 5).layers.isEmpty)
    }

    @Test func affineInverse() {
        let m = Affine.rotate(degrees: 33).then(.scale(2, 0.5)).then(.translate(7, -3)), i = m.inverted()!
        let p = m.apply(4, 5), q = i.apply(p.x, p.y)
        #expect(abs(q.x - 4) < 1e-9 && abs(q.y - 5) < 1e-9)
        #expect(Affine.scale(0, 1).inverted() == nil)
    }
}
