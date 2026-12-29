import AVFoundation
import XCTest
import ZMFCore
@testable import ZMFAfterFXStudio

class RenderTestCase: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).zmfproject")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func comp(_ layers: [Layer], w: Int = 128, h: Int = 128, frames: Int = 30) -> Project {
        var p = Project(name: "T", composition: Composition(name: "Main", width: w, height: h, frameRate: 30, durationFrames: frames))
        p.main.layers = layers
        return p
    }
    func pixel(_ f: RenderedFrame, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
        let d = f.bytes(), i = (y * f.texture.width + x) * 4
        return (Int(d[i + 2]), Int(d[i + 1]), Int(d[i]))
    }
    func mean(_ a: RenderedFrame, _ b: RenderedFrame) -> Double {
        let x = a.bytes(), y = b.bytes()
        return zip(x, y).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(x.count)
    }
    /// Keeps a picture with the results, so that a person can look at it too.
    func keep(_ image: CGImage?, _ name: String) {
        guard let image, let png = UIImage(cgImage: image).pngData() else { return XCTFail("no picture for \(name)") }
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png"); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    func keep(_ f: RenderedFrame, _ name: String) { keep(f.cgImage(), name) }
    func renderer() throws -> CompositionRenderer { try CompositionRenderer(package: folder) }

    /// Moving shapes over a grainy gradient: something for every kind of effect to work on.
    func busyScene() -> (project: Project, layer: UUID) {
        func shape(_ k: ShapeSpec.Kind, _ size: Double, _ x: ClosedRange<Double>, _ y: Double, _ c: RGBA) -> Layer {
            var q = ShapeSpec(k); q.width = size; q.height = size; q.fill = c
            var l = Layer(name: "S", content: .shape(q), durationFrames: 30)
            l.transform.positionX = AnimatedValue(keyframes: [Keyframe(0, x.lowerBound, .linear), Keyframe(29, x.upperBound, .linear)]); l.transform.positionY = AnimatedValue(y)
            return l
        }
        var grain = Layer(name: "Grain", content: .adjustment, durationFrames: 30)
        grain.effects = [EffectCatalog["analogNoise"]!.make()]
        var p = comp([Layer(name: "BG", content: .solid(RGBA(0.35, 0.3, 0.55)), durationFrames: 30), shape(.rectangle, 90, -50...(-30), 40, RGBA(0.15, 0.3, 0.62)), shape(.ellipse, 70, 10...40, -30, RGBA(0.86, 0.62, 0.48)),
                      shape(.star, 40, -40...20, -40, RGBA(1, 0.97, 0.85)), shape(.triangle, 34, 45...50, 45, RGBA(0.9, 0.2, 0.2)), grain], w: 192, h: 192)
        let id = p.precompose(Set(p.main.layers.map(\.id)), name: "Scene")!
        return (p, id)
    }
    func writeLUT(_ name: String, _ f: (Double) -> Double) throws {
        let u = MediaPool.lutURL(name, in: folder)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        var t = "LUT_3D_SIZE 5\n"
        for b in 0..<5 { for g in 0..<5 { for r in 0..<5 { t += [r, g, b].map { String(f(Double($0) / 4)) }.joined(separator: " ") + "\n" } } }
        try t.write(to: u, atomically: true, encoding: .utf8)
    }
    /// Files the workflow uploads with the test results.
    static var samples: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/samples")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

final class AppTests: RenderTestCase {
    // MARK: Rendering

    func testEveryEffectHasAShader() throws {
        let gpu = try MetalContext()
        for d in EffectCatalog.all { XCTAssertNoThrow(try gpu.pipeline("fx_\(d.id)"), d.id) }
        XCTAssertNoThrow(try gpu.pipeline("difference"))
    }

    func testSolidLayerPlacementAndOpacity() async throws {
        var s = Layer(name: "S", content: .shape(ShapeSpec(.rectangle)), durationFrames: 30)
        s.content = .shape({ var q = ShapeSpec(.rectangle); q.width = 40; q.height = 40; q.cornerRadius = 0; q.fill = RGBA(1, 0, 0, 1); return q }())
        s.transform.positionX = AnimatedValue(30)
        let p = comp([s]), r = try renderer()
        var f = try await r.render(p, p.main, frame: 0, settings: RenderSettings())
        XCTAssertGreaterThan(pixel(f, 94, 64).r, 245); XCTAssertLessThan(pixel(f, 94, 64).g, 10)
        XCTAssertLessThan(pixel(f, 30, 64).r, 10)
        var q = p; q.main.layers[0].transform.opacity = AnimatedValue(50)
        f = try await r.render(q, q.main, frame: 0, settings: RenderSettings())
        XCTAssertEqual(Double(pixel(f, 94, 64).r), 128, accuracy: 4)
    }

    func testPositiveYMovesDown() async throws {
        var q = ShapeSpec(.rectangle); q.width = 20; q.height = 20; q.fill = .white
        var s = Layer(name: "S", content: .shape(q), durationFrames: 30); s.transform.positionY = AnimatedValue(40)
        let p = comp([s]), f = try await renderer().render(p, p.main, frame: 0, settings: RenderSettings())
        XCTAssertGreaterThan(pixel(f, 64, 104).g, 240); XCTAssertLessThan(pixel(f, 64, 24).g, 10)
    }

    func testEveryEffectChangesTheImageAtTypicalSettings() async throws {
        executionTimeAllowance = 600
        let r = try renderer(), (base, id) = busyScene()
        try writeLUT("invert.cube") { 1 - $0 }
        var plain: [Double: RenderedFrame] = [:]
        // Effects that come and go get several moments to show themselves.
        let moments = [7.0, 13, 22, 3]
        for f in moments { plain[f] = try await r.render(base, base.main, frame: f, settings: RenderSettings()) }
        // These two work outside transparent edges, and the busy scene has none.
        let edges: Set = ["dropShadow", "outline"]
        var q = ShapeSpec(.star); q.width = 80; q.height = 80; q.fill = RGBA(0.9, 0.5, 0.2)
        let star = Layer(name: "Star", content: .shape(q), durationFrames: 30)
        let cut = comp([Layer(name: "BG", content: .solid(RGBA(0.5, 0.5, 0.5)), durationFrames: 30), star], w: 192, h: 192)
        let cutPlain = try await r.render(cut, cut.main, frame: 7, settings: RenderSettings())
        for d in EffectCatalog.all where edges.contains(d.id) {
            var p = cut
            p.main.layers[1].effects = [EffectPreviewer.typicalValues(d)]
            let f = try await r.render(p, p.main, frame: 7, settings: RenderSettings())
            XCTAssertGreaterThan(mean(cutPlain, f), 0.5, "\(d.id) did nothing"); keep(f, d.id)
            let a = pixel(cutPlain, 96, 96), b = pixel(f, 96, 96)
            XCTAssertLessThan(abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b), 6, "\(d.id) changed the inside")
        }
        for d in EffectCatalog.all where !edges.contains(d.id) {
            // First as the browser shows it, then with everything far from neutral.
            let far = d.make(Dictionary(uniqueKeysWithValues: d.parameters.map { ($0.id, $0.range.lowerBound + ($0.range.upperBound - $0.range.lowerBound) * 0.7) }))
            var best = 0.0
            search: for var e in [EffectPreviewer.typicalValues(d), far] {
                e.resource = d.needs == .lut ? "invert.cube" : nil
                var p = base
                p.main.layers[p.main.index(of: id)!].effects = [e]
                for f in moments {
                    best = max(best, mean(plain[f]!, try await r.render(p, p.main, frame: f, settings: RenderSettings())))
                    if best > 0.15 { break search }
                }
            }
            XCTAssertGreaterThan(best, 0.15, "\(d.id) did nothing")
        }
    }

    func testGlowReachesPastTheShapeWithoutMovingIt() async throws {
        var q = ShapeSpec(.rectangle); q.width = 40; q.height = 40; q.fill = .white
        var s = Layer(name: "S", content: .shape(q), durationFrames: 30)
        s.transform.positionX = AnimatedValue(20); s.transform.rotation = AnimatedValue(90)
        let r = try renderer(), p = comp([s]), plain = try await r.render(p, p.main, frame: 0, settings: RenderSettings())
        s.effects = [EffectCatalog["glow"]!.make()]
        let g = comp([s]), glow = try await r.render(g, g.main, frame: 0, settings: RenderSettings())
        XCTAssertLessThan(pixel(plain, 84, 36).g, 5)
        for (x, y) in [(84, 36), (84, 92), (56, 64), (112, 64)] { XCTAssertGreaterThan(pixel(glow, x, y).g, 5, "no glow at \(x),\(y)") }
        XCTAssertGreaterThan(pixel(glow, 84, 64).g, 245)
        // A crop mask must stay put as well.
        var m = Mask(shape: .rectangle); m.centerX = AnimatedValue(0.25); m.width = AnimatedValue(0.5); m.height = AnimatedValue(3); m.feather = AnimatedValue(0.001)
        s.transform.rotation = AnimatedValue(0); s.masks = [m]
        let c = comp([s]), cut = try await r.render(c, c.main, frame: 0, settings: RenderSettings())
        XCTAssertGreaterThan(pixel(cut, 74, 64).g, 245); XCTAssertLessThan(pixel(cut, 94, 64).g, 5)
    }

    func testMotionBlurSmearsMovement() async throws {
        var q = ShapeSpec(.rectangle); q.width = 20; q.height = 60; q.fill = .white
        var s = Layer(name: "S", content: .shape(q), durationFrames: 30)
        s.transform.positionX = AnimatedValue(keyframes: [Keyframe(0, -50, .linear), Keyframe(5, 50, .linear)])
        s.motionBlur = true; s.shutterAngle = 360
        let p = comp([s]), r = try renderer()
        let f = try await r.render(p, p.main, frame: 2, settings: RenderSettings(motionBlurSamples: 16))
        let row = (0..<128).map { pixel(f, $0, 64).r }
        XCTAssertGreaterThan(row.filter { $0 > 20 && $0 < 235 }.count, 12)
    }

    func testMatteAndBlendModes() async throws {
        var q = ShapeSpec(.rectangle); q.width = 40; q.height = 128; q.fill = .white
        let matte = Layer(name: "M", content: .shape(q), durationFrames: 30)
        var top = Layer(name: "T", content: .solid(RGBA(0, 1, 0, 1)), durationFrames: 30); top.trackMatte = TrackMatte(layerID: matte.id, mode: .alpha)
        let p = comp([matte, top]), r = try renderer(), f = try await r.render(p, p.main, frame: 0, settings: RenderSettings())
        XCTAssertGreaterThan(pixel(f, 64, 64).g, 240); XCTAssertLessThan(pixel(f, 10, 64).g, 10)
        var m = Layer(name: "Mul", content: .solid(RGBA(0.5, 0.5, 0.5, 1)), durationFrames: 30); m.blendMode = .multiply
        let p2 = comp([Layer(name: "B", content: .solid(RGBA(0.8, 0.4, 0.2, 1)), durationFrames: 30), m]), g = try await r.render(p2, p2.main, frame: 0, settings: RenderSettings())
        XCTAssertEqual(Double(pixel(g, 64, 64).r), 102, accuracy: 3)
    }

    // MARK: Media

    func testDecodesTheRequestedFrame() async throws {
        let url = folder.appendingPathComponent("a.mov"), start = Date()
        func step(_ s: String) { print("STEP", s, String(format: "%.1fs", -start.timeIntervalSinceNow)) }
        try await SampleMedia.movie(url, shots: [.init(seed: 1, frames: 10, tint: (0.9, 0.1, 0.1)), .init(seed: 2, frames: 10, tint: (0.1, 0.1, 0.9))], clicks: false)
        step("encoded")
        let a = try await ProjectStore.importMedia(url, into: folder)
        step("imported")
        XCTAssertEqual(a.frameRate, 30, accuracy: 0.05); XCTAssertEqual(a.duration, 20.0 / 30, accuracy: 0.04)
        let r = try VideoFrameReaderProxy(try await VideoFrameReader(url: ProjectArchive.mediaURL(a, in: folder), maxSide: 320))
        step("reader open")
        // Out of order on purpose: scrubbing backwards must stay exact.
        for (i, red) in [(9, true), (10, false), (0, true), (19, false), (8, true)] { XCTAssertEqual(try r.isRed(i), red, "frame \(i)"); step("frame \(i)") }
    }

    private struct VideoFrameReaderProxy {
        let r: VideoFrameReader
        init(_ r: VideoFrameReader) throws { self.r = r }
        func isRed(_ i: Int) throws -> Bool {
            let b = try XCTUnwrap(try r.frame(i)), f = try XCTUnwrap(AnalysisService.analysisFrame(b))
            func sum(_ c: Int) -> Int { stride(from: c, to: f.rgba.count, by: 4).reduce(0) { $0 + Int(f.rgba[$1]) } }
            return sum(0) > sum(2)
        }
    }

    // MARK: End to end

    func testReferenceToExportedVideo() async throws {
        executionTimeAllowance = 900
        let t = FileManager.default.temporaryDirectory, ref = t.appendingPathComponent("ref.mov"); let start = Date()
        func step(_ s: String) { print("STEP", s, String(format: "%.1fs", -start.timeIntervalSinceNow)) }
        try await SampleMedia.movie(ref, shots: SampleMedia.referenceShots, clicks: true)
        let refAsset = try await ProjectStore.importMedia(ref, into: folder)
        // Three different clips: cuts inside one unchanging clip would be invisible.
        var clips: [MediaAsset] = []
        for (i, tint) in [(0.8, 0.5, 0.35), (0.4, 0.75, 0.45), (0.7, 0.7, 0.3)].enumerated() {
            let u = t.appendingPathComponent("clip\(i).mov")
            try await SampleMedia.movie(u, shots: [.init(seed: 21 + i, frames: 60, tint: tint)], clicks: false)
            clips.append(try await ProjectStore.importMedia(u, into: folder))
        }

        step("media ready")
        let bp = try await AnalysisService.reference(url: ProjectArchive.mediaURL(refAsset, in: folder), assetID: refAsset.id) { _ in }
        XCTAssertEqual(bp.shots.map(\.startFrame), [0, 30, 60], "cuts must be frame exact")
        XCTAssertEqual(bp.shots[0].motion.rawScale.last ?? 0, 1.35, accuracy: 0.07)
        XCTAssertTrue(bp.shots[1].motion.isStatic)
        XCTAssertEqual(try XCTUnwrap(bp.audio).bpm, 120, accuracy: 3)

        step("analyzed")
        for i in clips.indices {
            clips[i].descriptors = try await AnalysisService.descriptors(clips[i], url: ProjectArchive.mediaURL(clips[i], in: folder)) { _ in }
            XCTAssertFalse(clips[i].descriptors.isEmpty)
        }
        let picks = MediaMatcher.assign(bp, assets: clips)
        XCTAssertEqual(Set(picks.map(\.assetID)).count, 3, "every clip should be used")
        let comp = Reconstructor.build(bp, assignments: picks, assets: [refAsset] + clips, audioAssetID: refAsset.id)
        var p = Project(name: "E2E", composition: comp); p.assets = [refAsset] + clips; p.blueprint = bp
        XCTAssertEqual(p.main.durationFrames, 105); XCTAssertEqual(min(p.main.width, p.main.height), 1080)

        let r = try renderer()
        step("reconstructed")
        let measured = try await AnalysisService.reconstruction(p, package: folder, renderer: r) { _ in }
        XCTAssertEqual(measured.shots.map(\.startFrame), [0, 30, 60])
        let score = MatchScorer.compare(reference: bp, result: measured)
        print("MATCH", score.overall ?? -1, score.items.map { "\($0.title)=\($0.score.map { String(format: "%.2f", $0) } ?? "n/a")" })
        XCTAssertGreaterThan(try XCTUnwrap(score.overall), 0.7)

        step("measured")
        let out = t.appendingPathComponent("out.mp4"); try? FileManager.default.removeItem(at: out)
        var s = ExportSettings(); s.frameRate = 30
        let seen = Box()
        try await ExportEngine.export(p, package: folder, settings: s, to: out, renderer: r) { seen.add($0) }
        step("exported")
        let made = AVURLAsset(url: out), v = try await made.loadTracks(withMediaType: .video), a = try await made.loadTracks(withMediaType: .audio)
        let size = try await v[0].load(.naturalSize), d = try await made.load(.duration).seconds
        XCTAssertEqual(size, CGSize(width: 1080, height: 1920)); XCTAssertEqual(d, 3.5, accuracy: 0.06); XCTAssertEqual(a.count, 1)
        XCTAssertGreaterThan(seen.values.count, 3); XCTAssertEqual(seen.values, seen.values.sorted())
        // The exported file itself must still contain the same cuts.
        let again = try await AnalysisService.reference(url: out, assetID: UUID()) { _ in }
        XCTAssertEqual(again.shots.map(\.startFrame), [0, 30, 60])
        XCTAssertEqual(try XCTUnwrap(again.audio).bpm, 120, accuracy: 3)
    }

    private final class Box: @unchecked Sendable {
        private let l = NSLock(); private var v: [Double] = []
        func add(_ x: Double) { l.withLock { v.append(x) } }
        var values: [Double] { l.withLock { v } }
    }

    func testEveryOfferedExportFormatWritesAFile() async throws {
        var t = Layer(name: "T", content: .text(TextSpec("Hi")), durationFrames: 10); t.transform.scale = AnimatedValue(50)
        let p = comp([t], w: 1080, h: 1080, frames: 10)
        for f in ExportSettings.Format.allCases where ExportEngine.isSupported(f, width: 720, height: 720) {
            var s = ExportSettings(); s.format = f; s.shortSide = 720; s.transparent = f.hasAlpha
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("fmt-\(f.rawValue).\(s.fileExtension)")
            try? FileManager.default.removeItem(at: out)
            if f.isAudioOnly { continue }
            do { try await ExportEngine.export(p, package: folder, settings: s, to: out) { _ in } } catch { XCTFail("\(f): \(error)"); continue }
            print("FORMAT", f.rawValue, "ok")
            XCTAssertGreaterThan(ProjectStore.size(of: out), 500, f.rawValue)
        }
    }

    // MARK: Session

    @MainActor func testSessionEditUndoSaveReopen() async throws {
        let model = AppModel()
        model.newProject(name: "Session test", width: 540, height: 960, fps: 30, seconds: 2, open: .motion)
        let s = try XCTUnwrap(model.session)
        s.addLayer("Title", .text(TextSpec("Hello")))
        let id = try XCTUnwrap(s.comp.layers.first?.id)
        s.selection = [id]; s.seek(10)
        s.toggleKeyframe(.transform(.scale), on: id)
        XCTAssertEqual(s.selected?.transform.scale.keyframes.count, 1)
        s.beginGesture(); for v in 1...5 { s.set(.transform(.scale), on: id, to: 100 + Double(v)) }; s.endGesture("Drag")
        XCTAssertEqual(s.selected?.transform.scale.value(at: 10), 105)
        s.undo(); XCTAssertEqual(s.selected?.transform.scale.value(at: 10), 100, "a drag is one undo step")
        s.redo(); s.saveNow()
        let again = try ProjectSession(package: s.package, quality: .balanced)
        XCTAssertEqual(again.project.main, s.project.main)
        if let row = model.projects.first(where: { $0.url.lastPathComponent == s.package.lastPathComponent }) { model.delete(row) }
    }
}
