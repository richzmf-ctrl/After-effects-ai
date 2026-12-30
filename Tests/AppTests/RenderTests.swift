import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
import ZMFCore
@testable import ZMFAfterFXStudio

/// Reference renders: every expected value is computed here, not copied from a previous run.
final class RenderTests: RenderTestCase {
    private func solid(_ r: Double, _ g: Double, _ b: Double, _ mode: ZMFCore.BlendMode = .normal) -> Layer {
        var l = Layer(name: "Solid", content: .solid(RGBA(r, g, b)), durationFrames: 30); l.blendMode = mode; return l
    }
    private func box(_ w: Double, _ h: Double, _ c: RGBA = .white) -> Layer {
        var q = ShapeSpec(.rectangle); q.width = w; q.height = h; q.cornerRadius = 0; q.fill = c
        return Layer(name: "Box", content: .shape(q), durationFrames: 30)
    }

    func testBlendModesMatchTheirFormulas() async throws {
        let r = try renderer()
        // Backdrop and source per channel.
        let b = [0.8, 0.4, 0.2], s = [0.3, 0.6, 0.9]
        func soft(_ b: Double, _ s: Double) -> Double {
            if s <= 0.5 { return b - (1 - 2 * s) * b * (1 - b) }
            let d = b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()
            return b + (2 * s - 1) * (d - b)
        }
        func hard(_ b: Double, _ s: Double) -> Double { s <= 0.5 ? 2 * b * s : 1 - 2 * (1 - b) * (1 - s) }
        let formulas: [ZMFCore.BlendMode: (Double, Double) -> Double] = [
            .normal: { $1 }, .add: { $0 + $1 }, .screen: { $0 + $1 - $0 * $1 }, .multiply: { $0 * $1 }, .overlay: { hard($1, $0) }, .softLight: soft, .hardLight: hard, .difference: { abs($0 - $1) },
            .darken: { min($0, $1) }, .lighten: { max($0, $1) }, .colorDodge: { min(1, $0 / (1 - $1)) }, .colorBurn: { 1 - min(1, (1 - $0) / $1) }, .exclusion: { $0 + $1 - 2 * $0 * $1 }, .subtract: { $0 - $1 },
            .divide: { min(1, $0 / $1) }, .linearBurn: { $0 + $1 - 1 }, .linearLight: { $0 + 2 * $1 - 1 },
        ]
        for m in ZMFCore.BlendMode.allCases {
            let p = comp([solid(b[0], b[1], b[2]), solid(s[0], s[1], s[2], m)], w: 32, h: 32)
            let v = pixel(try await r.render(p, p.main, frame: 0, settings: RenderSettings()), 16, 16)
            if let f = formulas[m] {
                for (got, i) in [(v.r, 0), (v.g, 1), (v.b, 2)] { XCTAssertEqual(Double(got), min(max(f(b[i], s[i]), 0), 1) * 255, accuracy: 3, "\(m) channel \(i)") }
            } else { XCTAssertNotEqual(v.r + v.g + v.b, 0, "\(m)") }
        }
        // Luminosity keeps the backdrop's hue and takes the source's brightness.
        let p = comp([solid(b[0], b[1], b[2]), solid(0.5, 0.5, 0.5, .luminosity)], w: 32, h: 32), v = pixel(try await r.render(p, p.main, frame: 0, settings: RenderSettings()), 16, 16)
        XCTAssertTrue(v.r > v.g && v.g > v.b, "\(v)")
    }

    func testDrawnAndCombinedMasks() async throws {
        let r = try renderer()
        var l = solid(1, 1, 1)
        // The left half, as a drawn outline.
        var m = Mask(path: [(0, 0), (0.5, 0), (0.5, 0.5), (0.5, 1), (0, 1), (0, 0.5)]); m.feather = AnimatedValue(0.001)
        l.masks = [m]
        var f = try await r.render(comp([l]), comp([l]).main, frame: 0, settings: RenderSettings())
        XCTAssertGreaterThan(pixel(f, 30, 64).g, 245); XCTAssertLessThan(pixel(f, 100, 64).g, 10)
        // Minus a circle in the middle of it.
        var hole = Mask(shape: .ellipse); hole.mode = .subtract; hole.centerX = AnimatedValue(0.25); hole.width = AnimatedValue(0.2); hole.height = AnimatedValue(0.2); hole.feather = AnimatedValue(0.001)
        l.masks = [m, hole]
        f = try await r.render(comp([l]), comp([l]).main, frame: 0, settings: RenderSettings())
        XCTAssertLessThan(pixel(f, 32, 64).g, 10); XCTAssertGreaterThan(pixel(f, 32, 20).g, 245); XCTAssertLessThan(pixel(f, 100, 64).g, 10)
        // Feathering makes a soft edge.
        m.feather = AnimatedValue(0.2); l.masks = [m]
        f = try await r.render(comp([l]), comp([l]).main, frame: 0, settings: RenderSettings())
        let soft = (0..<128).filter { (30...225).contains(pixel(f, $0, 64).g) }.count
        XCTAssertGreaterThan(soft, 8)
    }

    func testPerspectiveCameraAndLight() async throws {
        let r = try renderer()
        func height(_ f: RenderedFrame, _ x: Int) -> Int { (0..<128).filter { pixel(f, x, $0).g > 128 }.count }
        func width(_ f: RenderedFrame) -> Int { (0..<128).filter { pixel(f, $0, 64).g > 128 }.count }
        var l = box(80, 60); l.is3D = true; l.transform.rotationY = AnimatedValue(55)
        var f = try await r.render(comp([l]), comp([l]).main, frame: 0, settings: RenderSettings())
        let w = width(f), xs = (0..<128).filter { pixel(f, $0, 64).g > 128 }
        XCTAssertTrue((38...58).contains(w), "foreshortened to \(w)")
        XCTAssertGreaterThan(abs(height(f, xs.first! + 2) - height(f, xs.last! - 2)), 5, "one side is nearer")
        // A camera that moves in makes a flat card larger, by the amount perspective predicts.
        l.transform.rotationY = AnimatedValue(0)
        var cam = Layer(name: "Cam", content: .camera(CameraSpec()), durationFrames: 30); cam.is3D = true
        let d = 64 / tan(39.6 / 2 * .pi / 180); cam.transform.positionZ = AnimatedValue(d * 0.25)
        f = try await r.render(comp([l, cam]), comp([l, cam]).main, frame: 0, settings: RenderSettings())
        XCTAssertEqual(Double(width(f)), 80 / 0.75, accuracy: 3)
        // Half-strength ambient light halves a 3D layer and leaves 2D layers alone.
        var light = LightSpec(.ambient); light.intensity = 0.5
        let lamp = Layer(name: "Lamp", content: .light(light), durationFrames: 30)
        f = try await r.render(comp([l, lamp]), comp([l, lamp]).main, frame: 0, settings: RenderSettings())
        XCTAssertEqual(Double(pixel(f, 64, 64).g), 128, accuracy: 6)
        l.is3D = false
        f = try await r.render(comp([l, lamp]), comp([l, lamp]).main, frame: 0, settings: RenderSettings())
        XCTAssertGreaterThan(pixel(f, 64, 64).g, 245)
    }

    func testParticlesAreVisibleAndRepeatable() async throws {
        let r = try renderer()
        for s in ParticleSpec.presets {
            // The presets are made for a 1080 × 1920 frame.
            let l = Layer(name: s.preset, content: .particles(s), durationFrames: 60), p = comp([l], w: 1080, h: 1920, frames: 60), set = RenderSettings(scale: 0.5)
            let a = try await r.render(p, p.main, frame: 40, settings: set), b = try await r.render(p, p.main, frame: 40, settings: set)
            XCTAssertEqual(mean(a, b), 0, "\(s.preset)")
            // Sparks are tiny, so an average over the frame says little: count the pixels one can see.
            let d = a.bytes()
            var lit = 0
            for i in stride(from: 0, to: d.count, by: 4) where max(d[i], d[i + 1], d[i + 2]) > 40 { lit += 1 }
            XCTAssertGreaterThan(lit, 200, "\(s.preset) shows nothing")
            if ["Fire", "Embers", "Magic"].contains(s.preset) { keep(a, "particles-\(s.preset)") }
        }
    }

    func testExtrudedTextAndModels() async throws {
        let r = try renderer()
        var t = TextSpec("H"); t.fontName = "HelveticaNeue-Bold"; t.size = 150; t.extrusion = 30; t.color = RGBA(0.5, 0.5, 0.5)
        var l = Layer(name: "3D", content: .text(t), durationFrames: 30); l.is3D = true
        let lamp = Layer(name: "Lamp", content: .light(LightSpec(.ambient)), durationFrames: 30)
        var p = comp([l, lamp], w: 200, h: 200)
        let front = try await r.render(p, p.main, frame: 0, settings: RenderSettings())
        let v = pixel(front, 100, 100)
        print("SCENEKIT grey", v)
        // Full ambient light shows the colour as chosen: this fails if gamma is handled wrongly.
        XCTAssertEqual(Double(v.r), 128, accuracy: 24, "\(v)")
        p.main.layers[0].transform.rotationY = AnimatedValue(50)
        let side = try await r.render(p, p.main, frame: 0, settings: RenderSettings())
        XCTAssertGreaterThan(mean(front, side), 3)
        keep(front, "text-front"); keep(side, "text-side")

        // A cube from an OBJ file.
        let url = folder.appendingPathComponent("cube.obj")
        var o = ""
        for z in [-1, 1] { for y in [-1, 1] { for x in [-1, 1] { o += "v \(x) \(y) \(z)\n" } } }
        o += ["1 3 4 2", "5 6 8 7", "1 2 6 5", "3 7 8 4", "1 5 7 3", "2 4 8 6"].map { "f \($0)\n" }.joined()
        try o.write(to: url, atomically: true, encoding: .utf8)
        let a = try await ProjectStore.importMedia(url, into: folder)
        XCTAssertEqual(a.kind, .model)
        var m = Layer(name: "Cube", content: .model(assetID: a.id), durationFrames: 30); m.is3D = true
        p = comp([m], w: 200, h: 200); p.assets = [a]
        func covered(_ f: RenderedFrame) -> Int { stride(from: 0, to: 200, by: 2).reduce(0) { n, x in n + (pixel(f, x, 100).g > 12 ? 1 : 0) } }
        // The cube is 0.66 of the frame: 132 pixels. Seen from 278 pixels away its front face measures 173 across,
        // and turned by 45° its side edges are 187 apart. Every second pixel is counted.
        let flat = covered(try await r.render(p, p.main, frame: 0, settings: RenderSettings()))
        p.main.layers[0].transform.rotationY = AnimatedValue(45)
        let edge = try await r.render(p, p.main, frame: 0, settings: RenderSettings()), turned = covered(edge)
        keep(edge, "cube-turned")
        XCTAssertEqual(Double(flat), 86.6, accuracy: 2); XCTAssertEqual(Double(turned), 93.3, accuracy: 2)
        // And back, so a stale pose can't pass.
        p.main.layers[0].transform.rotationY = AnimatedValue(0)
        let back = covered(try await r.render(p, p.main, frame: 0, settings: RenderSettings()))
        XCTAssertEqual(back, flat)
    }

    func testTextAnimatesByLetter() async throws {
        var t = TextSpec("ABCDEF"); t.size = 30; t.animator = TextAnimator(.typewriter, stagger: 0.1, duration: 0.03)
        let l = Layer(name: "T", content: .text(t), durationFrames: 60), p = comp([l], w: 200, h: 60, frames: 60), r = try renderer()
        func ink(_ f: Double) async throws -> Int {
            let d = try await r.render(p, p.main, frame: f, settings: RenderSettings()).bytes()
            var n = 0
            for i in stride(from: 1, to: d.count, by: 4) where d[i] > 128 { n += 1 }
            return n
        }
        let a = try await ink(4), b = try await ink(12), c = try await ink(40)
        XCTAssertGreaterThan(a, 0); XCTAssertGreaterThan(b, a + 20); XCTAssertGreaterThan(c, b + 20)
    }

    func testLUTAndExpressions() async throws {
        try writeLUT("half.cube") { $0 * 0.5 }
        var e = EffectCatalog["lut"]!.make(["amount": 1]); e.resource = "half.cube"
        var l = solid(0.8, 0.4, 0.2); l.effects = [e]
        let r = try renderer(), v = pixel(try await r.render(comp([l]), comp([l]).main, frame: 0, settings: RenderSettings()), 64, 64)
        XCTAssertEqual(Double(v.r), 102, accuracy: 3); XCTAssertEqual(Double(v.g), 51, accuracy: 3)
        var b = box(20, 20); b.expressions[PropertyPath.transform(.positionX).key] = "time * 60"
        let f = try await r.render(comp([b]), comp([b]).main, frame: 20, settings: RenderSettings())
        XCTAssertGreaterThan(pixel(f, 104, 64).g, 245); XCTAssertLessThan(pixel(f, 64, 64).g, 10)
    }

    func testGPUFlowFollowsMovement() async throws {
        // Vector blur along measured motion smears a moving scene sideways but leaves a still one alone.
        let r = try renderer()
        var (p, id) = busyScene()
        var e = EffectCatalog["vectorBlur"]!.make(); e.enabled = true
        p.main.layers[p.main.index(of: id)!].effects = [e]
        var still = p
        for i in still.compositions.indices { for k in still.compositions[i].layers.indices {
            still.compositions[i].layers[k].transform.positionX = AnimatedValue(still.compositions[i].layers[k].transform.positionX.value(at: 10))
            if case .adjustment = still.compositions[i].layers[k].content { still.compositions[i].layers[k].isVisible = false }
        } }
        func change(_ p: Project) async throws -> Double {
            var q = p; q.main.layers[q.main.index(of: id)!].effects = []
            return mean(try await r.render(p, p.main, frame: 10, settings: RenderSettings()), try await r.render(q, q.main, frame: 10, settings: RenderSettings()))
        }
        let moving = try await change(p), quiet = try await change(still)
        XCTAssertGreaterThan(moving, quiet * 2 + 0.05)
    }

    // MARK: Clip tools

    func testCameraMeasurementProxyAndBackups() async throws {
        let u = folder.appendingPathComponent("pan.mov")
        try await SampleMedia.movie(u, shots: [.init(seed: 5, frames: 30, pan: 0.12)], clicks: false)
        let m = try await ClipAnalysis.camera(u, from: 0, to: 1) { _ in }
        XCTAssertEqual(m.rate, 30, accuracy: 0.1)
        XCTAssertEqual(m.steps.reduce(0) { $0 + $1.x }, 0.12, accuracy: 0.02, "the pan is measured in fractions of the width")
        let a = try await ProjectStore.importMedia(u, into: folder), small = MediaPool.proxyURL(a, in: folder)
        try await ClipAnalysis.proxy(ProjectArchive.mediaURL(a, in: folder), to: small)
        let d = try await AVURLAsset(url: small).load(.duration).seconds
        XCTAssertEqual(d, a.duration, accuracy: 0.05)
        // Drawn from the proxy, the picture is nearly the same.
        var l = Layer(name: "V", content: .video(assetID: a.id), durationFrames: 30); l.fit = .fill
        var p = comp([l], w: 180, h: 320); p.assets = [a]
        let r = try renderer(), full = try await r.render(p, p.main, frame: 12, settings: RenderSettings()), light = try await r.render(p, p.main, frame: 12, settings: RenderSettings(useProxies: true))
        XCTAssertLessThan(mean(full, light), 8)

        try ProjectArchive.save(p, to: folder)
        ProjectStore.backUp(folder); ProjectStore.backUp(folder)
        let kept = ProjectStore.backups(folder)
        XCTAssertEqual(kept.count, 1, "at most one every five minutes")
        XCTAssertEqual(try ProjectArchive.decode(Data(contentsOf: kept[0].url)).main, p.main)
    }

    /// iPhones store upright video as a sideways picture with a rotation.
    func testFootageRecordedSidewaysIsUpright() async throws {
        let shot = SampleMedia.Shot(seed: 8, frames: 10), flat = folder.appendingPathComponent("flat.mov"), turned = folder.appendingPathComponent("turned.mov")
        try await SampleMedia.movie(flat, width: 320, height: 180, shots: [shot], clicks: false)
        try await SampleMedia.movie(turned, width: 320, height: 180, shots: [shot], clicks: false, transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0))
        let a = try await ProjectStore.importMedia(turned, into: folder)
        XCTAssertEqual(a.width, 180); XCTAssertEqual(a.height, 320)
        let one = try await VideoFrameReader(url: flat, maxSide: 320), two = try await VideoFrameReader(url: turned, maxSide: 320)
        let f = try XCTUnwrap(AnalysisService.analysisFrame(try XCTUnwrap(try one.frame(4)))), g = try XCTUnwrap(AnalysisService.analysisFrame(try XCTUnwrap(try two.frame(4))))
        XCTAssertGreaterThan(g.height, g.width)
        // Source (x, y) is shown at (height - y, x).
        var error = 0.0, n = 0.0
        for y in stride(from: 2, to: f.height - 2, by: 3) { for x in stride(from: 2, to: f.width - 2, by: 3) {
            let X = g.width - 1 - y * g.width / f.height, Y = x * g.height / f.width
            let p = Int(f.rgba[(y * f.width + x) * 4 + 1]), q = Int(g.rgba[(Y * g.width + X) * 4 + 1])
            error += Double(abs(p - q)); n += 1
        } }
        XCTAssertLessThan(error / n, 14)
    }

    func testAnimatedGIFBecomesAClip() async throws {
        let u = folder.appendingPathComponent("a.gif"), n = 4
        let d = try XCTUnwrap(CGImageDestinationCreateWithURL(u as CFURL, UTType.gif.identifier as CFString, n, nil))
        for i in 0..<n {
            let c = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor(gray: Double(i) / 3, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
            CGImageDestinationAddImage(d, c.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 0.2, kCGImagePropertyGIFDelayTime: 0.2]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(d))
        let a = try await ProjectStore.importMedia(u, into: folder)
        XCTAssertEqual(a.kind, .video); XCTAssertEqual(a.duration, 0.8, accuracy: 0.03)
        let r = try await VideoFrameReader(url: ProjectArchive.mediaURL(a, in: folder), maxSide: 64)
        for i in 0..<n {
            let f = try XCTUnwrap(AnalysisService.analysisFrame(try XCTUnwrap(try r.frame(r.index(at: Double(i) * 0.2 + 0.1)))))
            XCTAssertEqual(Double(f.rgba[0]), Double(i) * 85, accuracy: 10, "frame \(i)")
        }
    }

    // MARK: Transitions

    /// Every transition as the browser shows it: untouched before and after, different from both clips in the middle.
    func testEveryTransitionPlays() async throws {
        executionTimeAllowance = 900
        let r = try renderer(), s = RenderSettings(scale: 1, motionBlurSamples: 4, flow: .fast), all = TransitionPreset.basics
        var plain = await EffectPreviewer.sample(all[0])
        plain.main.layers.sort { $0.startFrame < $1.startFrame }
        for i in 0..<2 { plain.main.layers[i].effects = []; plain.main.layers[i].transform = Transform(); plain.main.layers[i].startFrame = i * 30; plain.main.layers[i].durationFrames = 30; plain.main.layers[i].sourceStart = 0 }
        let before = try await r.render(plain, plain.main, frame: 12, settings: s), after = try await r.render(plain, plain.main, frame: 55, settings: s)
        XCTAssertGreaterThan(mean(before, after), 25)
        let cell = CGSize(width: 120, height: 80), times = [24.0, 27, 30, 33, 36]
        for level in TransitionKind.Level.allCases {
            let shown = all.filter { $0.kind.level == level }
            var stills: [[CGImage]] = []
            for t in shown {
                let p = await EffectPreviewer.sample(t)
                let a = try await r.render(p, p.main, frame: 12, settings: s), b = try await r.render(p, p.main, frame: 55, settings: s)
                XCTAssertLessThan(mean(a, before), 1, "\(t.name) changes the first clip outside its window")
                XCTAssertLessThan(mean(b, after), 1.5, "\(t.name) changes the second clip outside its window")
                var row: [CGImage] = [], change = 0.0
                for f in times {
                    let m = try await r.render(p, p.main, frame: f, settings: s)
                    let x = try await r.render(plain, plain.main, frame: f, settings: s)
                    change = max(change, mean(m, x))
                    row.append(try XCTUnwrap(m.cgImage()))
                }
                XCTAssertGreaterThan(change, 4, "\(t.name) looks like a hard cut")
                stills.append(row)
            }
            let two = (stills.count + 1) / 2, size = CGSize(width: cell.width * CGFloat(times.count) * 2 + 10, height: (cell.height + 14) * CGFloat(two))
            let sheet = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { c in
                UIColor.black.setFill(); c.fill(CGRect(origin: .zero, size: size))
                for (i, row) in stills.enumerated() {
                    let x0 = i < two ? 0 : cell.width * CGFloat(times.count) + 10, y = CGFloat(i % two) * (cell.height + 14)
                    (shown[i].kind.title as NSString).draw(at: CGPoint(x: x0 + 2, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.white])
                    for (k, m) in row.enumerated() { UIImage(cgImage: m).draw(in: CGRect(x: x0 + CGFloat(k) * cell.width, y: y + 13, width: cell.width, height: cell.height)) }
                }
            }
            keep(sheet.cgImage, "transitions-\(level.rawValue)")
        }
    }

    // MARK: Auto editor

    func testEveryStyleMakesARenderableEdit() async throws {
        executionTimeAllowance = 900
        var assets: [MediaAsset] = []
        for (i, tint) in [(0.8, 0.5, 0.35), (0.4, 0.75, 0.45)].enumerated() {
            let u = folder.appendingPathComponent("clip\(i).mov")
            try await SampleMedia.movie(u, shots: [.init(seed: 31 + i, frames: 60, pan: 0.05, tint: tint)], clicks: false)
            var a = try await ProjectStore.importMedia(u, into: folder)
            a.descriptors = try await AnalysisService.descriptors(a, url: ProjectArchive.mediaURL(a, in: folder)) { _ in }
            assets.append(a)
        }
        let song = folder.appendingPathComponent("song.wav")
        try SampleMedia.music(song, seconds: 10)
        let music = try await ProjectStore.importMedia(song, into: folder)
        let read = try await AudioDecoder.pcm(for: ProjectArchive.mediaURL(music, in: folder), id: music.id), pcm = try XCTUnwrap(read)
        let (x, rate) = AudioDecoder.analysisSamples(pcm), beats = AudioAnalyzer.analyze(x, sampleRate: rate)
        XCTAssertEqual(beats.bpm, 120, accuracy: 3)
        let r = try renderer()
        for style in EditStyle.builtIn {
            var o = AutoEditOptions(); o.duration = 6; o.quality = .balanced
            let made = try AutoEditor.make(style, assets: assets, music: music, audio: beats, options: o)
            var p = Project(name: style.name, composition: made.composition); p.assets = assets + [music]
            var seen = 0.0
            for t in [0.2, 0.55] {
                let f = try await r.render(p, p.main, frame: (Double(p.main.durationFrames) * t).rounded(), settings: RenderSettings(scale: 0.2, motionBlurSamples: 4, flow: .fast)), d = f.bytes()
                var sum = 0.0
                for i in stride(from: 1, to: d.count, by: 4) { sum += Double(d[i]) }
                seen = max(seen, sum / Double(d.count / 4))
            }
            XCTAssertGreaterThan(seen, 8, "\(style.name) is black")
        }
    }

    // MARK: Interrupted exports

    func testInterruptedExportContinuesWhereItStopped() async throws {
        let song = folder.appendingPathComponent("s.wav"); try SampleMedia.music(song, seconds: 6)
        let music = try await ProjectStore.importMedia(song, into: folder)
        var b = box(20, 80); b.durationFrames = 180
        b.transform.positionX = AnimatedValue(keyframes: [Keyframe(0, -90, .linear), Keyframe(179, 89, .linear)])
        var p = comp([b, Layer(name: "M", content: .audio(assetID: music.id), durationFrames: 180)], w: 240, h: 240, frames: 180); p.assets = [music]
        let project = p, package = folder!, parts = package.appendingPathComponent("parts"), out = package.appendingPathComponent("long.mp4")
        var s = ExportSettings(); s.shortSide = 240
        let settings = s, stopper = StopBox()
        let first = Task { try await ExportEngine.export(project, package: package, settings: settings, to: out, parts: parts, partSeconds: 1) { if $0 > 0.4 { stopper.stop() } } }
        stopper.set { first.cancel() }
        do { try await first.value; XCTFail("it should have stopped") } catch is CancellationError {} catch { XCTFail("\(error)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        let kept = try FileManager.default.contentsOfDirectory(atPath: parts.path).filter { $0.hasPrefix("part-") }.sorted()
        XCTAssertTrue((2...5).contains(kept.count), "\(kept)")
        func stamp() throws -> Date? { try FileManager.default.attributesOfItem(atPath: parts.appendingPathComponent(kept[0]).path)[.modificationDate] as? Date }
        let before = try stamp()
        try await ExportEngine.export(project, package: package, settings: settings, to: out, parts: parts, partSeconds: 1) { _ in }
        XCTAssertEqual(try stamp(), before, "finished parts are not rendered again")
        let made = AVURLAsset(url: out), length = try await made.load(.duration).seconds, sound = try await made.loadTracks(withMediaType: .audio)
        XCTAssertEqual(length, 6, accuracy: 0.05); XCTAssertEqual(sound.count, 1)
        // The bar moves one pixel per frame, also across the joins.
        let r = try await VideoFrameReader(url: out, maxSide: 240)
        XCTAssertEqual(r.frameCount, 180)
        for i in [0, 28, 29, 30, 31, 59, 60, 61, 119, 120, 150, 179] {
            let f = try XCTUnwrap(AnalysisService.analysisFrame(try XCTUnwrap(try r.frame(i))))
            var sum = 0.0, weighted = 0.0
            for x in 0..<f.width {
                let v = Double(f.rgba[(f.height / 2 * f.width + x) * 4])
                sum += v; weighted += v * (Double(x) + 0.5)
            }
            let centre: Double = weighted / max(1, sum) * 240 / Double(f.width)
            XCTAssertEqual(centre, 30 + Double(i), accuracy: 2, "frame \(i)")
        }
    }

    // MARK: Sample composition

    /// Ten seconds with several videos and stills, music, keyframes, a zoom and a slide transition,
    /// glow, motion blur and colour correction, exported and then read back.
    func testTenSecondSampleRendersToAPlayableVideo() async throws {
        executionTimeAllowance = 900
        var assets: [MediaAsset] = []
        for (i, tint) in [(0.85, 0.5, 0.35), (0.35, 0.55, 0.85)].enumerated() {
            let u = folder.appendingPathComponent("video\(i).mov")
            try await SampleMedia.movie(u, width: 540, height: 960, shots: [.init(seed: 51 + i, frames: 90, zoom: 1.1, pan: 0.05, tint: tint)], clicks: false)
            assets.append(try await ProjectStore.importMedia(u, into: folder))
        }
        for (i, tint) in [(0.5, 0.8, 0.5), (0.8, 0.7, 0.3)].enumerated() {
            let u = folder.appendingPathComponent("still\(i).png")
            try XCTUnwrap(UIImage(cgImage: SampleMedia.still(.init(seed: 61 + i, frames: 1, tint: tint), 1080, 1920)).pngData()).write(to: u)
            assets.append(try await ProjectStore.importMedia(u, into: folder))
        }
        let song = folder.appendingPathComponent("music.wav")
        try SampleMedia.music(song, seconds: 10)
        let music = try await ProjectStore.importMedia(song, into: folder)

        var c = Composition(name: "Sample", width: 1080, height: 1920, frameRate: 30, durationFrames: 300)
        for (i, a) in assets.enumerated() {
            var l = Layer(name: a.name, content: a.kind == .video ? .video(assetID: a.id) : .image(assetID: a.id), startFrame: i * 75, durationFrames: 75)
            l.fit = .fill; l.motionBlur = true
            l.transform.scale = AnimatedValue(keyframes: [Keyframe(0, 100), Keyframe(74, 115)])
            l.effects = [EffectCatalog["colorGrade"]!.make(["contrast": 0.15, "saturation": 0.2, "temperature": 0.1])]
            c.layers.append(l)
        }
        try TransitionBuilder.apply(.zoom, to: &c, outgoing: c.layers[0].id, incoming: c.layers[1].id, frames: 14)
        try TransitionBuilder.apply(.slide, to: &c, outgoing: c.layers[1].id, incoming: c.layers[2].id, frames: 14)
        try TransitionBuilder.apply(.zoom, to: &c, outgoing: c.layers[2].id, incoming: c.layers[3].id, frames: 14)
        var title = TextSpec("ZMF AfterFX"); title.size = 150; title.animator = TextAnimator(.pop, overshoot: true, out: true)
        var t = Layer(name: "Title", content: .text(title), startFrame: 15, durationFrames: 90); t.effects = [EffectCatalog["glow"]!.make()]
        let sound = Layer(name: "Music", content: .audio(assetID: music.id), durationFrames: 300)
        c.layers += [t, sound]
        var p = Project(name: "Ten second sample", composition: c); p.assets = assets + [music]

        let out = Self.samples.appendingPathComponent("ZMF-sample-10s.mp4"); try? FileManager.default.removeItem(at: out)
        var s = ExportSettings(); s.shortSide = 480; s.frameRate = 30
        let start = Date()
        try await ExportEngine.export(p, package: folder, settings: s, to: out) { _ in }
        print("SAMPLE exported in", -start.timeIntervalSinceNow, "s")

        let made = AVURLAsset(url: out), playable = try await made.load(.isPlayable), length = try await made.load(.duration).seconds
        let video = try await made.loadTracks(withMediaType: .video), audio = try await made.loadTracks(withMediaType: .audio), size = try await video[0].load(.naturalSize)
        XCTAssertTrue(playable); XCTAssertEqual(length, 10, accuracy: 0.05); XCTAssertEqual(audio.count, 1)
        XCTAssertEqual(min(size.width, size.height), 480)
        // Read back from the file: every shot is different, and the cuts are where they were put.
        let reader = try await VideoFrameReader(url: out, maxSide: 240)
        func average(_ i: Int) throws -> [Double] {
            let f = try XCTUnwrap(AnalysisService.analysisFrame(try XCTUnwrap(try reader.frame(i))))
            var sum = [0.0, 0.0, 0.0]
            for i in stride(from: 0, to: f.rgba.count, by: 4) { for k in 0..<3 { sum[k] += Double(f.rgba[i + k]) } }
            return sum.map { $0 / Double(f.rgba.count / 4) }
        }
        let shots = try [40, 110, 190, 260].map(average)
        XCTAssertGreaterThan(shots[0][0], shots[0][2], "the first clip is warm"); XCTAssertGreaterThan(shots[1][2], shots[1][0], "the second is blue")
        for i in 0..<3 {
            var most = 0.0
            for k in 0..<3 { most = max(most, abs(shots[i][k] - shots[i + 1][k])) }
            XCTAssertGreaterThan(most, 6, "shots \(i) and \(i + 1)")
        }
        let heard = try await AudioDecoder.pcm(for: out, id: UUID()), pcm = try XCTUnwrap(heard), (x, rate) = AudioDecoder.analysisSamples(pcm)
        XCTAssertEqual(AudioAnalyzer.analyze(x, sampleRate: rate).bpm, 120, accuracy: 3)
        let frames = AVAssetImageGenerator(asset: made)
        frames.requestedTimeToleranceBefore = .zero; frames.requestedTimeToleranceAfter = .zero
        for t in [1.0, 2.5, 4, 7.5, 9] { keep(try await frames.image(at: CMTime(seconds: t, preferredTimescale: 600)).image, "sample-\(Int(t * 10))") }
        let still = try await renderer().render(p, p.main, frame: 45, settings: RenderSettings(scale: 0.5))
        try still.jpeg()?.write(to: Self.samples.appendingPathComponent("sample-frame.jpg"))
    }
}

/// Runs an action once, whichever thread asks first.
private final class StopBox: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (() -> Void)?, wanted = false
    func set(_ a: @escaping () -> Void) { lock.lock(); action = a; let now = wanted; lock.unlock(); if now { a() } }
    func stop() { lock.lock(); let a = wanted ? nil : action; wanted = true; lock.unlock(); a?() }
}
