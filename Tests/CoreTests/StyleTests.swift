import Foundation
import Testing
@testable import ZMFCore

@Suite struct PhraseTests {
    static let fan = EditStyle.builtIn.first { $0.name == "Fan Edit Drop" }!

    /// 125 BPM with the drop on a beat in the middle.
    static func song(_ duration: Double = 60) -> (MediaAsset, AudioBlueprint) {
        var (m, a) = autoSong(duration, bpm: 125)
        a.drops = [AudioEvent(time: a.beats[48], strength: 0.8)]; m.duration = duration
        return (m, a)
    }

    @Test func stepsLandOnTheirBeats() throws {
        let (song, beats) = Self.song(), r = try AutoEditor.make(Self.fan, assets: autoFootage(), music: song, audio: beats), fps = r.plan.frameRate
        let offset = r.composition.layers.first { $0.name == "Music" }!.sourceStart, drop = beats.drops[0].time - offset, beat = 0.48
        #expect(abs(drop / 24 - Self.fan.phrase!.intro) < 0.05, "the music is placed so that the opening lasts as planned")
        let joins = r.plan.transitions
        for cycle in [0.0, 1] {
            for s in Self.fan.phrase!.steps {
                let t = drop + (cycle * 16 + s.beat) * beat
                guard t < 23.5 else { continue }
                let hit = joins.min { abs(Double($0.frame) / fps - t) < abs(Double($1.frame) / fps - t) }!
                #expect(abs(Double(hit.frame) / fps - t) < 1.1 / fps && hit.kind == (s.split > 0 ? .cut : s.kind), "beat \(s.beat): \(hit)")
            }
        }
        // Calm before, with the end of the pattern leading into the drop.
        let calm = joins.filter { Double($0.frame) / fps < drop - 6 * beat - 0.1 }
        #expect(!calm.isEmpty && calm.allSatisfy { $0.kind == .cut })
        #expect(joins.contains { $0.kind == .lensWhip && Double($0.frame) / fps < drop })
        #expect(zip(joins, joins.dropFirst()).allSatisfy { $0.frame < $1.frame && $0.endFrame <= $1.startFrame + 1 }, "transitions don't run into each other")
        #expect(r.notes.contains { $0.contains("repeats every 16 beats") })
    }

    @Test func worksWithoutMusicAndAtOtherTempos() throws {
        let plan = Self.fan.plan(duration: 24, audio: nil), bursts = plan.transitions.filter { $0.kind == .zoomBurst }.map { Double($0.frame) / plan.frameRate }
        #expect(bursts.contains { abs($0 - 24 * 0.34) < 0.05 } && bursts.count >= 8)
        // A slow or very fast song is counted in half or double beats, never as a slide show or a strobe.
        for bpm in [62.0, 200] {
            let (_, a) = autoSong(60, bpm: bpm), p = Self.fan.plan(duration: 30, audio: a)
            let first = p.transitions.filter { $0.kind == .liquid }.map { Double($0.frame) / p.frameRate }
            #expect(first.count >= 2 && (5...12.1).contains(first[1] - first[0]), "\(bpm): \(first)")
        }
        #expect(Phrase(steps: []).cues(duration: 10, audio: nil, frameRate: 30).isEmpty)
    }

    @Test func splitScreenKeepsTheOldClipRunning() throws {
        let assets = autoFootage(), (song, beats) = Self.song()
        let c = try AutoEditor.make(Self.fan, assets: assets, music: song, audio: beats).composition
        var p = Project(name: "T", composition: c); p.assets = assets + [song]
        let below = c.layers.indices.filter { c.layers[$0].name.hasSuffix(Reconstructor.splitSuffix) }
        #expect(below.count == 2)
        for i in below {
            let under = c.layers[i], over = c.layers[i + 1], before = c.layers.first { $0.referenceShot == over.referenceShot! - 1 }!
            #expect(under.startFrame == over.startFrame && under.endFrame == over.endFrame && under.content == before.content && over.content != under.content)
            if case .video = under.content, under.sourceStart > 0.01 {
                #expect(abs(under.sourceTime(atCompFrame: Double(under.startFrame), frameRate: c.frameRate) - before.sourceTime(atCompFrame: Double(under.startFrame), frameRate: c.frameRate)) < 0.05, "no jump in the footage")
            }
            let panel = over.effects.first { $0.type == "slantedPanel" }!
            #expect(!under.effects.contains { $0.type == "slantedPanel" })
            // Outside at first, resting on the right half afterwards.
            func inner(_ f: Double) -> Double { panel.parameters["position"]!.value(at: f) - panel.parameters["width"]!.value(at: f) }
            #expect(inner(0) >= 1 && abs(inner(Double(over.durationFrames) * 0.7) - (1 - 2 * 0.46)) < 0.08)
            // Both halves take part in the burst that ends the shot, and both have the bars.
            for l in [under, over] {
                #expect(l.effects.contains { $0.type == "zoomBlur" } && l.effects.contains { $0.parameters["sides"]?.base == 0.07 } && l.transform.scale == over.transform.scale)
            }
        }
        #expect(try ProjectArchive.decode(ProjectArchive.encode(p)).main == c)
        // Building a style through the reference workflow makes the same split, once, also after building again.
        let plan = Self.fan.plan(duration: 24, audio: nil), picks = MediaMatcher.assign(plan, assets: assets, fixed: [])
        let one = Reconstructor.build(plan, assignments: picks, assets: assets), two = Reconstructor.build(plan, assignments: picks, assets: assets, existing: one)
        func splits(_ c: Composition) -> Int { c.layers.filter { $0.name.hasSuffix(Reconstructor.splitSuffix) }.count }
        #expect(splits(one) == 2 && splits(two) == 2)
    }

    @Test func learnsThePatternOfAnEdit() throws {
        // What the style makes is what gets learned from it, although the clips differ.
        let (song, beats) = Self.song(), plan = try AutoEditor.make(Self.fan, assets: autoFootage(), music: song, audio: beats, options: { var o = AutoEditOptions(); o.duration = 38; return o }()).plan
        var bp = plan
        // Splits are only cuts to a viewer.
        for i in bp.shots.indices { bp.shots[i].effects.removeAll { $0.type == Reconstructor.splitType } }
        let p = try #require(Phrase(learnedFrom: bp))
        #expect(p.beats == 16)
        let wanted = Self.fan.phrase!.steps.filter { $0.beat != 9.3 }
        for s in wanted { #expect(p.steps.contains { abs($0.beat - s.beat) < 0.2 && $0.kind == s.kind && abs($0.angle - s.angle) < 1 && abs($0.bars - s.bars) < 0.01 }, "beat \(s.beat) \(s.transition) missing from \(p.steps.map { ($0.beat, $0.transition) })") }
        let learned = EditStyle(from: bp, name: "Learned", category: "Mine")
        #expect(learned.phrase == p && learned.clipLengths.count < bp.shots.count / 3, "clips before the drop become the opening")
        #expect(try EditStyle.decode(learned.encoded()) == learned)
        // An edit that never repeats has no pattern.
        var free = bp
        var g = SplitMix(seed: 3)
        let kinds = TransitionKind.allCases
        for i in free.transitions.indices { free.transitions[i].kind = kinds[Int(g.unit() * Double(kinds.count))] }
        #expect(Phrase(learnedFrom: free) == nil)
        #expect(Phrase(learnedFrom: EditStyle.coreStyles[0].plan(duration: 8, audio: nil)) == nil)
    }

    @Test func amountsApplyToThePattern() throws {
        func tuned(_ f: (inout AutoEditOptions) -> Void) -> Phrase { var o = AutoEditOptions(); f(&o); return AutoEditor.tuned(Self.fan, o).phrase! }
        #expect(tuned { _ in } == Self.fan.phrase)
        #expect(tuned { $0.transitionFrequency = 0 }.steps.allSatisfy { $0.kind == .cut })
        let half = tuned { $0.transitionFrequency = 0.5 }.steps.filter { $0.kind != .cut }.count
        #expect(half > 3 && half < 9)
        #expect(tuned { $0.clipLength = 2 }.beats == 32 && tuned { $0.clipLength = 0.5 }.beats == 8 && tuned { $0.clipLength = 1.2 }.beats == 16)
        #expect(tuned { $0.glow = 0 }.steps.allSatisfy { $0.flash == 0 })
        #expect(EditStyle.hybrid([EditStyle.coreStyles[0], Self.fan], name: "H")?.phrase == Self.fan.phrase)
        #expect(EditStyle.fromPrompt("a fan edit like on instagram").phrase != nil && EditStyle.fromPrompt("slow sad edit").phrase == nil)
        var bad = Self.fan
        bad.phrase!.steps[0].length = -1
        #expect(throws: ProjectArchiveError.self) { try EditStyle.decode(bad.encoded()) }
    }

    @Test func versionTwoStylesOpen() throws {
        var j = try JSONSerialization.jsonObject(with: EditStyle.coreStyles[1].encoded()) as! [String: Any]
        j["phrase"] = nil; j["version"] = 2
        let s = try EditStyle.decode(JSONSerialization.data(withJSONObject: j))
        #expect(s.phrase == nil && s.version == EditStyle.currentVersion && s.beatHits == EditStyle.coreStyles[1].beatHits)
    }
}

@Suite struct TransitionTests {
    /// Two clips of 40 frames, cut at 40.
    func pair(_ kind: TransitionKind, angle: Double = 0, wide: Bool = false, frames: Int = 18) throws -> (Project, Layer, Layer) {
        var a = MediaAsset(name: "A", kind: .video, fileName: "a", duration: 60), b = a
        a.width = wide ? 1920 : 1080; a.height = wide ? 1080 : 1920; b.id = UUID(); b.name = "B"; b.width = a.width; b.height = a.height
        var c = Composition(name: "C", width: 1080, height: 1920, frameRate: 30, durationFrames: 80)
        var x = Layer(name: "A", content: .video(assetID: a.id), durationFrames: 40), y = Layer(name: "B", content: .video(assetID: b.id), startFrame: 40, durationFrames: 40)
        x.sourceStart = 5; y.sourceStart = 5; c.layers = [x, y]
        try TransitionBuilder.apply(kind, to: &c, outgoing: x.id, incoming: y.id, frames: frames, angle: angle)
        var p = Project(name: "P", composition: c); p.assets = [a, b]
        return (p, x, y)
    }

    @Test func everyKindIsListedOnce() {
        let all = TransitionKind.allCases.filter { $0 != .cut }
        #expect(all.count == 64 && TransitionPreset.basics.count == 64 && Set(TransitionPreset.basics.map(\.kind)) == Set(all))
        #expect(Set(all.map(\.title)).count == 64)
        for l in TransitionKind.Level.allCases { #expect(all.filter { $0.level == l }.count >= 12, "\(l)") }
        #expect(all.filter { $0.level == .threeD }.allSatisfy { $0.family == .space })
        #expect(TransitionPreset.library.allSatisfy { !$0.name.contains("°") }, "every direction has a name")
    }

    /// The clips look untouched before and after, whatever the direction or shape of the footage.
    @Test(arguments: TransitionKind.allCases.filter { $0 != .cut }) func onlyChangesItsOwnWindow(_ k: TransitionKind) throws {
        for wide in [false, true] {
            for angle in k.isDirectional ? k.directions : [0] {
                let (p, x, y) = try pair(k, angle: angle, wide: wide), ev = FrameEvaluator(project: p)
                var plain = p
                plain.main.layers = [x, y]
                let base = FrameEvaluator(project: plain)
                // Light may take a moment longer to fade than the movement.
                for f in [0.0, 15, 29, 62, 70, 79] {
                    let now = ev.evaluate(p.main, frame: f).layers, was = base.evaluate(plain.main, frame: f).layers
                    #expect(now.map(\.layer.name) == was.map(\.layer.name), "\(k) \(angle) at \(f)")
                    guard let n = now.first, let w = was.first else { continue }
                    #expect(n.crop == nil && n.opacity == w.opacity && abs(n.sourceTime - w.sourceTime) < 0.02 && n.effects.allSatisfy(\.isIdentity), "\(k) \(angle) at \(f): \(n.effects.filter { !$0.isIdentity }.map(\.type))")
                    for q in [(0.0, 0.0), (w.contentWidth, w.contentHeight)] {
                        let i = n.matrices[0].apply(q.0, q.1), j = w.matrices[0].apply(q.0, q.1)
                        #expect(abs(i.0 - j.0) < 0.6 && abs(i.1 - j.1) < 0.6, "\(k) \(angle) at \(f)")
                    }
                }
            }
        }
    }

    @Test func wideFootageIsCutToTheFrameWhileItTurns() throws {
        for k in [TransitionKind.cube, .liquid, .splitPanel, .doors, .pageTurn] {
            let (p, _, _) = try pair(k, angle: k.directions.first ?? 0, wide: true)
            let l = FrameEvaluator(project: p).evaluate(p.main, frame: 40).layers
            #expect(l.count == 2 && l.allSatisfy { $0.crop != nil && $0.contentWidth == 1080 && $0.contentHeight == 1920 }, "\(k)")
            #expect(l.allSatisfy { abs($0.crop!.width - 1080 / (1920.0 * 1920 / 1080)) < 0.001 && $0.crop!.height == 1 }, "\(k): \(l.map(\.crop))")
        }
    }

    @Test func cubeFacesShareAnEdge() throws {
        for angle in [0.0, 180, 90, -90] {
            let (p, x, y) = try pair(.cube, angle: angle), ev = FrameEvaluator(project: p)
            for f in [34.0, 38, 40, 43, 46] {
                let l = ev.evaluate(p.main, frame: f).layers, a = l.first { $0.layer.id == x.id }!, b = l.first { $0.layer.id == y.id }!
                // Nearest pair of corners, twice: the common edge.
                func corners(_ r: ResolvedLayer) -> [(Double, Double)] { [(0.0, 0.0), (1080, 0), (1080, 1920), (0, 1920)].map { r.matrices[0].apply($0.0, $0.1) } }
                let gaps = corners(a).map { q in corners(b).map { hypot($0.0 - q.0, $0.1 - q.1) }.min()! }.sorted()
                #expect(gaps[1] < 3, "\(angle) at \(f): \(gaps)")
            }
        }
    }

    @Test func threeDKindsUsePerspective() throws {
        for k in TransitionKind.allCases where k.level == .threeD {
            let (p, _, _) = try pair(k, angle: k.directions.first ?? 0), ev = FrameEvaluator(project: p)
            let deep = (32...48).contains { f in
                ev.evaluate(p.main, frame: Double(f)).layers.contains { l in
                    let shader = l.effects.contains { ["doorSwing", "tileTurn", "shatter", "pageCurl", "tunnel"].contains($0.type) && !$0.isIdentity }
                    return shader || abs(l.matrices[0].p) + abs(l.matrices[0].q) > 1e-6 || l.layer.transform.positionZ.isAnimated
                }
            }
            #expect(deep, "\(k)")
        }
    }

    @Test func worksOnShortClipsAndAfterEachOther() throws {
        for k in TransitionKind.allCases where k != .cut {
            var c = Composition(name: "C", width: 1080, height: 1920, frameRate: 30, durationFrames: 40)
            c.layers = (0..<5).map { Layer(name: "\($0)", content: .solid(.white), startFrame: $0 * 8, durationFrames: 8) }
            let ids = c.layers.map(\.id)
            for i in 1..<5 { try TransitionBuilder.apply(k, to: &c, outgoing: ids[i - 1], incoming: ids[i], frames: 8, angle: k.directions.last ?? 0) }
            let p = Project(name: "P", composition: c), ev = FrameEvaluator(project: p)
            for f in 0..<40 {
                let l = ev.evaluate(c, frame: Double(f)).layers
                #expect(!l.isEmpty && l.allSatisfy { r in r.matrices.allSatisfy { $0.a.isFinite && $0.tx.isFinite } && r.effects.allSatisfy { $0.values.values.allSatisfy(\.isFinite) } }, "\(k) at \(f)")
            }
        }
    }
}
