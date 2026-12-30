import CoreGraphics
import CoreVideo
import Metal
import UIKit
import ZMFCore

enum RenderQuality: Int, Codable, CaseIterable, Sendable {
    // Raw values are stored in the settings.
    case batterySaver = 0, balanced = 1, highPerformance = 3, maximum = 2
    static let allCases: [RenderQuality] = [.batterySaver, .balanced, .highPerformance, .maximum]
    var title: String {
        switch self { case .batterySaver: "Battery Saver"; case .balanced: "Balanced"; case .highPerformance: "High Performance"; case .maximum: "Maximum Quality" }
    }
    /// Longest preview side in pixels.
    var previewSide: Int { switch self { case .batterySaver: 640; case .balanced: 1080; case .highPerformance: 1440; case .maximum: 1920 } }
    var motionBlurSamples: Int { switch self { case .batterySaver: 5; case .balanced: 9; case .highPerformance: 12; case .maximum: 16 } }
    var liveFlow: FlowQuality { switch self { case .batterySaver: .off; case .balanced, .highPerformance: .fast; case .maximum: .best } }
}

/// How in-between frames of slowed footage are made.
enum FlowQuality: Int, Sendable {
    /// Frame blending only.
    case off
    /// The app's own pyramidal flow shaders. Quick enough for playback.
    case fast
    /// Apple's Vision optical flow, falling back to `fast` where it is unavailable.
    case best
}

struct RenderSettings: Sendable {
    /// Output pixels per composition pixel.
    var scale = 1.0
    var motionBlurSamples = 12
    var flow = FlowQuality.best
    /// Read low-resolution copies of the media where they exist.
    var useProxies = false
    var transparentBackground = false
    /// When set, only this layer is drawn (used by isolated effect previews).
    var onlyLayer: UUID?
    /// Off while a neighbouring frame is drawn for a motion effect, so that never nests.
    var allowsNeighbours = true
}

/// A GPU texture handed across actors after its commands have completed.
struct RenderedFrame: @unchecked Sendable {
    let texture: MTLTexture
    let frame: Int
}

/// Resources owned by one frame in flight. Renders can interleave on the actor
/// while awaiting media, so none of this may live on the renderer itself.
private final class FrameScope {
    let buffer: MTLCommandBuffer
    let gpu: MetalContext
    var temps: [MTLTexture] = []
    var holds: [AnyObject] = []
    init(_ b: MTLCommandBuffer, _ g: MetalContext) { buffer = b; gpu = g }
    func makeComputeCommandEncoder() -> MTLComputeCommandEncoder? { buffer.makeComputeCommandEncoder() }
    func temp(_ w: Int, _ h: Int) throws -> MTLTexture { let t = try gpu.texture(w, h); temps.append(t); return t }
}

/// Turns a project and a frame number into pixels. Preview, thumbnails,
/// comparison analysis and export all go through here.
actor CompositionRenderer {
    nonisolated let gpu: MetalContext
    private let media: MediaPool

    init(package: URL) throws {
        let g = try MetalContext()
        gpu = g
        media = MediaPool(package: package, gpu: g)
    }

    func purge() { media.purge(); gpu.purge() }
    func forgetAsset(_ id: UUID) { media.forget(id) }

    static func outputSize(_ comp: Composition, scale: Double) -> (Int, Int) {
        (max(2, Int((Double(comp.width) * scale / 2).rounded()) * 2), max(2, Int((Double(comp.height) * scale / 2).rounded()) * 2))
    }

    /// Renders into a new CPU-readable BGRA texture.
    func render(_ project: Project, _ comp: Composition, frame: Double, settings: RenderSettings) async throws -> RenderedFrame {
        let (w, h) = Self.outputSize(comp, scale: settings.scale)
        let t = try gpu.sharedTexture(w, h)
        try await draw(project, comp, frame, settings, into: t)
        return RenderedFrame(texture: t, frame: Int(frame))
    }

    /// Renders directly into an encoder's pixel buffer.
    func render(_ project: Project, _ comp: Composition, frame: Double, settings: RenderSettings, into buffer: CVPixelBuffer) async throws {
        let (t, owner) = try gpu.texture(from: buffer)
        try await draw(project, comp, frame, settings, into: t)
        _ = owner
    }

    private func draw(_ project: Project, _ comp: Composition, _ frame: Double, _ s: RenderSettings, into out: MTLTexture) async throws {
        guard let buffer = gpu.queue.makeCommandBuffer() else { throw RenderError.outOfMemory }
        let scope = FrameScope(buffer, gpu)
        let result = try await compose(scope, project, comp, frame, s, width: out.width, height: out.height, depth: 0)
        guard let enc = buffer.makeComputeCommandEncoder() else { throw RenderError.outOfMemory }
        enc.setTexture(result, index: 0); enc.setTexture(out, index: 1)
        try gpu.dispatch(enc, "finish", out)
        enc.endEncoding()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            buffer.addCompletedHandler { _ in c.resume() }
            buffer.commit()
        }
        withExtendedLifetime(scope.holds) {}
        if let e = buffer.error { throw RenderError.gpu(e.localizedDescription) }
        gpu.recycle(scope.temps)
    }

    /// `below` stops under that layer, for effects that need the picture an adjustment layer sees.
    private func compose(_ cb: FrameScope, _ project: Project, _ comp: Composition, _ frame: Double, _ s: RenderSettings,
                         width: Int, height: Int, depth: Int, below: UUID? = nil) async throws -> MTLTexture {
        var ev = FrameEvaluator(project: project)
        ev.motionBlurSamples = s.motionBlurSamples
        var resolved = ev.evaluate(comp, frame: frame)
        if depth == 0, let only = s.onlyLayer { resolved.layers.removeAll { $0.layer.id != only } }
        if let below, let i = resolved.layers.firstIndex(where: { $0.layer.id == below }) { resolved.layers.removeSubrange(i...) }
        var back = try cb.temp(width, height)
        var bg = depth == 0 && !s.transparentBackground ? resolved.background : RGBA(0, 0, 0, 0)
        if depth == 0 && !s.transparentBackground { bg.a = 1 }
        try clear(cb, back, bg)
        for l in resolved.layers {
            back = try await draw(cb, l, over: back, Scene(project: project, comp: comp, frame: frame, settings: s, depth: depth))
        }
        return back
    }

    /// Everything a layer needs to know about where it is being drawn.
    private struct Scene {
        var project: Project, comp: Composition, frame: Double, settings: RenderSettings, depth: Int
    }

    private func clear(_ cb: FrameScope, _ t: MTLTexture, _ c: RGBA) throws {
        guard let e = cb.makeComputeCommandEncoder() else { throw RenderError.outOfMemory }
        var v = SIMD4<Float>(Float(c.r * c.a), Float(c.g * c.a), Float(c.b * c.a), Float(c.a))
        e.setTexture(t, index: 0); e.setBytes(&v, length: 16, index: 0)
        try gpu.dispatch(e, "clearTo", t)
        e.endEncoding()
    }

    private func draw(_ cb: FrameScope, _ plain: ResolvedLayer, over back: MTLTexture, _ sc: Scene) async throws -> MTLTexture {
        let room = Self.effectRoom(plain), l = room > 0 ? plain.padded(by: room) : plain
        let isAdjustment = l.layer.content == .adjustment
        var matte: MTLTexture?
        if let m = l.matte {
            var t = try cb.temp(back.width, back.height)
            try clear(cb, t, RGBA(0, 0, 0, 0))
            for ml in m.layers { t = try await draw(cb, ml, over: t, sc) }
            matte = t
        }
        let source: MTLTexture
        if isAdjustment { source = back } else {
            guard let t = try await content(cb, l, inset: room, sc) else { return back }
            source = try cropped(cb, t, l)
        }
        // Effect lengths are in composition pixels of the untransformed layer.
        let pixelScale = Double(source.width) / max(1, isAdjustment ? Double(sc.comp.width) : l.contentWidth)
        var fx = try await applyEffects(cb, l, to: source, scale: pixelScale, sc)
        if isAdjustment && fx === back { return back }
        if l.defocus > 0.5 {
            // Camera depth of field.
            var u = uniforms(time: 0, scale: pixelScale, fx)
            u.p.0 = Float(min(l.defocus, 120) * pixelScale); u.p.1 = 0.35
            fx = try pass(cb, "fx_lensBlur", [try blur(cb, fx, sigma: Double(u.p.0) * 0.07, full: true)], &u, fx.width, fx.height)
        }
        return try composite(cb, fx, l, over: back, matte: matte, replace: isAdjustment, comp: sc.comp)
    }

    /// The part of the picture that “Crop to Frame” keeps.
    private func cropped(_ cb: FrameScope, _ t: MTLTexture, _ l: ResolvedLayer) throws -> MTLTexture {
        guard let c = l.crop else { return t }
        var r = SIMD4<Float>(Float(c.x), Float(c.y), Float(c.width), Float(c.height))
        return try pass(cb, "cropRegion", [t], &r, max(1, Int((Double(t.width) * c.width).rounded())), max(1, Int((Double(t.height) * c.height).rounded())))
    }

    /// The layer's own picture before effects, or nil when media is missing.
    private func content(_ cb: FrameScope, _ l: ResolvedLayer, inset: Double, _ sc: Scene) async throws -> MTLTexture? {
        let s = sc.settings, project = sc.project
        let local = (sc.frame - Double(l.layer.startFrame)) / sc.comp.frameRate, length = Double(l.layer.durationFrames) / sc.comp.frameRate
        switch l.layer.content {
        case .video(let id):
            guard let a = project.asset(id) else { return nil }
            let mode: FrameInterpolationMode = l.layer.interpolation == .opticalFlow && s.flow == .off ? .blend : l.layer.interpolation
            guard let f = try await media.video(a, at: l.sourceTime, maxSide: decodeSide(l, s), mode: mode, vision: s.flow == .best, proxies: s.useProxies) else { return nil }
            cb.holds.append(f)
            guard let b = f.next, f.mix > 0.02, f.mix < 0.98 else { return f.mix >= 0.98 ? f.next ?? f.current : f.current }
            let out = try cb.temp(f.current.width, f.current.height)
            var forward = f.forward, backward = f.backward, sign = f.flowSign
            if mode == .opticalFlow, forward == nil { forward = try flow(cb, f.current, b); backward = try flow(cb, b, f.current); sign = 1 }
            guard let e = cb.makeComputeCommandEncoder() else { throw RenderError.outOfMemory }
            var u = SIMD4<Float>(Float(f.mix), sign, 0, 0)
            e.setTexture(f.current, index: 0); e.setTexture(b, index: 1); e.setTexture(out, index: 2); e.setBytes(&u, length: 16, index: 0)
            if let ab = forward, let ba = backward {
                e.setTexture(ab, index: 3); e.setTexture(ba, index: 4)
                try gpu.dispatch(e, "flowWarp", out)
            } else { try gpu.dispatch(e, "frameBlend", out) }
            e.endEncoding()
            return out
        case .image(let id):
            guard let a = project.asset(id) else { return nil }
            return try media.image(a, maxSide: Int(sourceSide(l) * max(1, s.scale) * 1.5))
        case .text(let t) where t.extrusion > 0:
            return try object(cb, .text(t), l, inset: inset, sc)
        case .model(let id):
            guard let a = project.asset(id) else { return nil }
            return try object(cb, .model(a), l, inset: inset, sc)
        case .solid(let c) where !l.effects.isEmpty:
            // Effects need real pixels to work on.
            let t = try cb.temp(max(1, Int(l.contentWidth * s.scale)), max(1, Int(l.contentHeight * s.scale)))
            try clear(cb, t, c)
            return t
        case .text, .shape, .solid, .placeholder:
            return try media.raster(l.layer.content, width: l.contentWidth, height: l.contentHeight, inset: inset, scale: s.scale, time: local, length: length)
        case .particles(let spec):
            return try particles(cb, spec, l, time: local, sc)
        case .composition(let id):
            guard sc.depth < 8, let c = project.composition(id) else { return nil }
            let (w, h) = Self.outputSize(c, scale: s.scale)
            // Like a video, it holds its first and last picture; a transition may ask for a little more than there is.
            let time = min(max(l.sourceTime * c.frameRate, 0), Double(max(c.durationFrames - 1, 0)))
            return try await compose(cb, project, c, time, s, width: w, height: h, depth: sc.depth + 1)
        case .audio, .null, .adjustment, .camera, .light: return nil
        }
    }

    /// Decode no larger than the layer appears.
    private func decodeSide(_ l: ResolvedLayer, _ s: RenderSettings) -> Int {
        let zoom = min(4, max(1, l.layer.transform.scale.value(at: 0) / 100))
        return Int((sourceSide(l) * s.scale * zoom).rounded(.up))
    }
    /// The longer side of the whole picture, of which a cropped layer shows only a part.
    private func sourceSide(_ l: ResolvedLayer) -> Double { max(l.contentWidth / (l.crop?.width ?? 1), l.contentHeight / (l.crop?.height ?? 1)) }

    // MARK: Particles and 3D objects

    private struct ParticleUniforms { var view: SIMD2<Float>; var pad = SIMD2<Float>(); var sprite: Int32; var pad2: Int32 = 0 }

    private func particles(_ cb: FrameScope, _ spec: ParticleSpec, _ l: ResolvedLayer, time: Double, _ sc: Scene) throws -> MTLTexture {
        let out = try cb.temp(max(1, Int(l.contentWidth * sc.settings.scale)), max(1, Int(l.contentHeight * sc.settings.scale)))
        let levels = sc.comp.audioLevels ?? [], first = l.layer.startFrame, rate = sc.comp.frameRate
        let list = ParticleSystem.instances(spec, time: time) { t in
            let i = first + Int(t * rate)
            return levels.indices.contains(i) ? Double(levels[i]) : 0
        }
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = out; d.colorAttachments[0].loadAction = .clear; d.colorAttachments[0].storeAction = .store
        d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let e = cb.buffer.makeRenderCommandEncoder(descriptor: d) else { throw RenderError.outOfMemory }
        if !list.isEmpty {
            guard let b = gpu.device.makeBuffer(bytes: list, length: MemoryLayout<ParticleInstance>.stride * list.count, options: .storageModeShared) else { e.endEncoding(); throw RenderError.outOfMemory }
            cb.holds.append(b)
            var u = ParticleUniforms(view: SIMD2(Float(l.contentWidth), Float(l.contentHeight)), sprite: Int32(ParticleSpec.Sprite.allCases.firstIndex(of: spec.sprite) ?? 0))
            e.setRenderPipelineState(try gpu.particlePipeline(additive: spec.additive))
            e.setVertexBuffer(b, offset: 0, index: 0)
            e.setVertexBytes(&u, length: MemoryLayout<ParticleUniforms>.stride, index: 1)
            e.setFragmentBytes(&u, length: MemoryLayout<ParticleUniforms>.stride, index: 1)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: list.count)
        }
        e.endEncoding()
        return out
    }

    private func object(_ cb: FrameScope, _ kind: ObjectRenderer.Kind, _ l: ResolvedLayer, inset: Double, _ sc: Scene) throws -> MTLTexture? {
        let k = sc.settings.scale
        let w = max(1, Int(l.contentWidth * k)), h = max(1, Int(l.contentHeight * k))
        // Drawn at twice the size and averaged, which gives smooth edges.
        let dense = max(w, h) <= 2048 ? 2 : 1, raw = try cb.temp(w * dense, h * dense)
        guard try media.objects.draw(kind, into: raw, commandBuffer: cb.buffer, frame: CGSize(width: l.contentWidth - inset * 2, height: l.contentHeight - inset * 2), inset: inset,
                                     rotation: l.objectRotation, lights: l.lights, holds: &cb.holds) else { return nil }
        var linear: Float = media.objects.isLinear ? 1 : 0
        return try pass(cb, "object_resolve", [raw], &linear, w, h)
    }

    // MARK: Effects

    /// Text, shapes and models get transparent room when an effect reaches past their edges;
    /// otherwise a glow or blur would stop at the layer's box. Effects that are laid
    /// out relative to the box keep it as it is.
    private static func effectRoom(_ l: ResolvedLayer) -> Double {
        switch l.layer.content { case .text, .shape, .model: break; default: return 0 }
        let spreading: Set = ["glow", "deepBloom", "edgeGlow", "gaussianBlur", "directionalBlur", "zoomBlur", "spinBlur", "lensBlur", "rgbSplit", "chromaticAberration", "shake", "glitch", "dropShadow", "outline",
                              "motionStreaks", "starGlow", "halation", "anamorphicFlare", "lightRays", "ripple", "waveWarp", "turbulentDisplace", "lumaDisplace", "channelShift", "rgbDisplacement", "digitalTear",
                              "pixelDisplacement", "twitchZoom", "twitchSlide", "twitchRotate", "twitchBlur", "gateWeave", "analogInterference", "displaceDissolve", "swirl", "vortex", "bulge"]
        let boxed: Set = ["vignette", "kaleidoscope", "motionTile", "lensDistortion", "lightLeak", "lensFlare", "opticalFlare", "lightBurst", "volumetricBeams", "energyBeam", "polar", "mirror", "crt", "camcorder", "oldTV",
                          "linearWipe", "radialWipe", "irisWipe", "blindsWipe", "gridWipe", "frameCrop", "slantedPanel", "liquidWipe", "shapeWipe", "lightWipe", "panelSlide", "paperRip", "pageCurl", "doorSwing",
                          "tileTurn", "shatter", "tunnel"]
        let types = Set(l.effects.map(\.type))
        var animated = false
        if case .text(let t) = l.layer.content { animated = t.animator != nil }
        // A fixed size, so animating an effect doesn't redraw the text every frame.
        return !types.isDisjoint(with: boxed) ? 0 : animated || l.defocus > 0.5 || !types.isDisjoint(with: spreading) ? 240 : 0
    }

    private struct FXUniforms {
        var time: Float, scale: Float
        var size: SIMD2<Float>
        var p: (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private func uniforms(time: Double, scale: Double, _ t: MTLTexture) -> FXUniforms {
        FXUniforms(time: Float(time), scale: Float(scale), size: SIMD2(Float(t.width), Float(t.height)))
    }

    private func applyEffects(_ cb: FrameScope, _ l: ResolvedLayer, to source: MTLTexture, scale base: Double, _ sc: Scene) async throws -> MTLTexture {
        var t = source, scale = base
        let time = (sc.frame - Double(l.layer.startFrame)) / sc.comp.frameRate
        // Neighbouring pictures are shared by all effects of the layer that need them.
        var around: (before: MTLTexture, now: MTLTexture, after: MTLTexture)??
        for e in l.effects {
            guard let d = EffectCatalog[e.type], !e.isIdentity else { continue }
            var u = uniforms(time: time, scale: scale, t)
            withUnsafeMutableBytes(of: &u.p) { raw in
                let p = raw.bindMemory(to: Float.self)
                for (i, s) in d.parameters.enumerated() where i < 16 { p[i] = Float(e[s.id] * (s.isLength ? scale : 1)) }
            }
            let name = "fx_" + e.type, w = t.width, h = t.height
            if d.needs == .motion || d.needs == .neighbours {
                if around == nil { around = .some(try await neighbours(cb, l, sc)) }
                guard let n = around ?? nil else { continue }
                if d.needs == .motion { t = try pass(cb, name, [t, try flow(cb, n.now, n.after)], &u, w, h) }
                else { t = try pass(cb, name, [t, n.now, n.before, n.after], &u, w, h) }
                continue
            }
            switch e.type {
            case "gaussianBlur": t = try blur(cb, t, sigma: Double(u.p.0) / 2, full: true)
            case "glow": t = try glow(cb, t, &u)
            case "deepBloom": t = try pass(cb, name, [t, try bloom(cb, t, &u)], &u, w, h)
            case "lensBlur": t = try pass(cb, name, [try blur(cb, t, sigma: Double(u.p.0) * 0.07, full: true)], &u, w, h)
            case "dropShadow": t = try pass(cb, name, [t, try blur(cb, t, sigma: Double(u.p.3) / 2, full: false)], &u, w, h)
            case "clarity", "halation": t = try pass(cb, name, [t, try blur(cb, t, sigma: Double(u.p.1) / 2, full: false)], &u, w, h)
            case "lut":
                guard let file = e.resource, let table = try media.lut(file) else { continue }
                t = try pass(cb, name, [t, table], &u, w, h)
            case "edgeUpscale":
                // Pointless, and expensive, once the picture is as large as it gets.
                guard max(w, h) <= 2048 else { continue }
                t = try pass(cb, name, [t], &u, w * 2, h * 2); scale *= 2
            default: t = try pass(cb, name, [t], &u, w, h)
            }
        }
        return t
    }

    /// The pictures just before and after this one: the clip's own frames for video,
    /// a re-render one frame earlier and later for everything else.
    private func neighbours(_ cb: FrameScope, _ l: ResolvedLayer, _ sc: Scene) async throws -> (before: MTLTexture, now: MTLTexture, after: MTLTexture)? {
        guard sc.settings.allowsNeighbours else { return nil }
        if case .video(let id) = l.layer.content {
            guard let a = sc.project.asset(id), let n = try await media.neighbours(a, at: l.sourceTime, maxSide: decodeSide(l, sc.settings), proxies: sc.settings.useProxies) else { return nil }
            cb.holds.append(n)
            return (try cropped(cb, n.before, l), try cropped(cb, n.now, l), try cropped(cb, n.after, l))
        }
        var s = sc.settings; s.allowsNeighbours = false; s.flow = .off; s.motionBlurSamples = 1
        func picture(_ offset: Double) async throws -> MTLTexture? {
            switch l.layer.content {
            case .adjustment:
                let (w, h) = Self.outputSize(sc.comp, scale: s.scale)
                return try await compose(cb, sc.project, sc.comp, min(max(sc.frame + offset, 0), Double(sc.comp.durationFrames - 1)), s, width: w, height: h, depth: sc.depth, below: l.layer.id)
            case .composition(let id):
                guard sc.depth < 7, let c = sc.project.composition(id) else { return nil }
                let (w, h) = Self.outputSize(c, scale: s.scale)
                return try await compose(cb, sc.project, c, min(max(l.sourceTime * c.frameRate + offset, 0), Double(c.durationFrames - 1)), s, width: w, height: h, depth: sc.depth + 1)
            case .particles(let spec):
                return try particles(cb, spec, l, time: (sc.frame + offset - Double(l.layer.startFrame)) / sc.comp.frameRate, sc)
            default: return nil
            }
        }
        guard let a = try await picture(-1), let b = try await picture(0), let c = try await picture(1) else { return nil }
        return (try cropped(cb, a, l), try cropped(cb, b, l), try cropped(cb, c, l))
    }

    private struct FlowUniforms { var hasCoarse: Float; var ratio: Float = 2; var pad = SIMD2<Float>() }

    /// Dense motion from `a` to `b` in pixels of the returned map, by pyramidal Lucas–Kanade on the GPU.
    private func flow(_ cb: FrameScope, _ a: MTLTexture, _ b: MTLTexture) throws -> MTLTexture {
        var none: Float = 0
        func pyramid(_ t: MTLTexture) throws -> [MTLTexture] {
            var t = t
            while max(t.width, t.height) > 1100 { t = try pass(cb, "resample", [t], &none, max(1, t.width / 2), max(1, t.height / 2)) }
            var levels: [MTLTexture] = []
            for _ in 0..<5 {
                t = try pass(cb, "lumaLevel", [t], &none, max(1, t.width / 2), max(1, t.height / 2)); levels.append(t)
                if min(t.width, t.height) < 16 { break }
            }
            return levels
        }
        let pa = try pyramid(a), pb = try pyramid(b)
        var out: MTLTexture?
        for i in pa.indices.reversed() {
            var u = FlowUniforms(hasCoarse: out == nil ? 0 : 1)
            let raw = try pass(cb, "lkFlow", [pa[i], pb[i], out ?? pa[i]], &u, pa[i].width, pa[i].height)
            out = try pass(cb, "flowSmooth", [raw, pa[i]], &none, raw.width, raw.height)
        }
        return out!
    }

    private struct BloomUniforms { var weight: Float; var carry: Float; var pad = SIMD2<Float>() }

    /// Light gathered at several sizes and added back up from the widest.
    private func bloom(_ cb: FrameScope, _ src: MTLTexture, _ u: inout FXUniforms) throws -> MTLTexture {
        let falloff = Double(u.p.4), wanted = min(max(Int(u.p.8), 3), 8)
        var levels = [try pass(cb, "bloomPrefilter", [src], &u, max(1, src.width / 2), max(1, src.height / 2))], none: Float = 0
        while levels.count < wanted, min(levels.last!.width, levels.last!.height) > 6 {
            let p = levels.last!, half = try pass(cb, "resample", [p], &none, max(1, p.width / 2), max(1, p.height / 2))
            levels.append(try blur(cb, half, sigma: 1.2, full: false))
        }
        let weights = levels.indices.map { pow(1 - 0.75 * falloff, Double($0)) }, total = max(weights.reduce(0, +), 1e-6)
        var acc = levels.last!
        for i in levels.indices.dropLast().reversed() {
            var b = BloomUniforms(weight: Float(weights[i] / total), carry: i == levels.count - 2 ? Float(weights[levels.count - 1] / total) : 1)
            guard let e = cb.makeComputeCommandEncoder() else { throw RenderError.outOfMemory }
            let out = try cb.temp(levels[i].width, levels[i].height)
            e.setTexture(acc, index: 0); e.setTexture(out, index: 1); e.setTexture(levels[i], index: 2)
            e.setBytes(&b, length: MemoryLayout<BloomUniforms>.stride, index: 0)
            try gpu.dispatch(e, "bloomUp", out)
            e.endEncoding()
            acc = out
        }
        return acc
    }

    private func pass<U>(_ cb: FrameScope, _ kernel: String, _ inputs: [MTLTexture], _ u: inout U, _ w: Int, _ h: Int) throws -> MTLTexture {
        let out = try cb.temp(w, h)
        guard let e = cb.makeComputeCommandEncoder() else { throw RenderError.outOfMemory }
        e.setTexture(inputs[0], index: 0); e.setTexture(out, index: 1)
        for (i, t) in inputs.dropFirst().enumerated() { e.setTexture(t, index: 2 + i) }
        e.setBytes(&u, length: MemoryLayout<U>.stride, index: 0)
        try gpu.dispatch(e, kernel, out)
        e.endEncoding()
        return out
    }

    private struct BlurUniforms { var dir: SIMD2<Float>; var sigma: Float; var pad: Float = 0 }

    /// Wide blurs run on a halved copy so cost stays flat with radius.
    private func blur(_ cb: FrameScope, _ src: MTLTexture, sigma: Double, full: Bool) throws -> MTLTexture {
        guard sigma > 0.3 else { return src }
        var t = src, sg = sigma, none: Float = 0
        while sg > 6, min(t.width, t.height) > 16 { t = try pass(cb, "resample", [t], &none, t.width / 2, t.height / 2); sg /= 2 }
        var h = BlurUniforms(dir: SIMD2(1 / Float(t.width), 0), sigma: Float(sg)), v = BlurUniforms(dir: SIMD2(0, 1 / Float(t.height)), sigma: Float(sg))
        t = try pass(cb, "blur1D", [t], &h, t.width, t.height)
        t = try pass(cb, "blur1D", [t], &v, t.width, t.height)
        if full, t.width != src.width { t = try pass(cb, "fx_gaussianBlur", [t], &none, src.width, src.height) }
        return t
    }

    private func glow(_ cb: FrameScope, _ src: MTLTexture, _ u: inout FXUniforms) throws -> MTLTexture {
        var threshold = u.p.1
        let bright = try pass(cb, "glowThreshold", [src], &threshold, max(1, src.width / 2), max(1, src.height / 2))
        let r = Double(u.p.2) / 2
        let g = try [0.12, 0.4, 1].map { try blur(cb, bright, sigma: max(0.4, r * $0 / 2), full: false) }
        return try pass(cb, "glowCombine", [src] + g, &u, src.width, src.height)
    }

    // MARK: Compositing

    // Field order and padding match the structs at the top of Shaders.metal.
    private struct LayerUniforms {
        var contentSize: SIMD2<Float>, renderScale: SIMD2<Float>
        var opacity: Float, blend: Int32, matrixCount: Int32, maskCount: Int32, matteMode: Int32, lightCount: Int32
    }
    private struct MatUniform { var x = SIMD4<Float>(1, 0, 0, 0), y = SIMD4<Float>(0, 1, 0, 0), w = SIMD4<Float>(0, 0, 1, 0) }
    private struct MaskUniform {
        var rect = SIMD4<Float>(), feather: Float = 0, expansion: Float = 0, opacity: Float = 0
        var shape: Int32 = 0, mode: Int32 = 0, inverted: Int32 = 0, first: Int32 = 0, count: Int32 = 0
    }
    private struct LightUniform { var position = SIMD4<Float>(), color = SIMD4<Float>() }

    private func composite(_ cb: FrameScope, _ tex: MTLTexture, _ l: ResolvedLayer, over back: MTLTexture, matte: MTLTexture?, replace: Bool, comp: Composition) throws -> MTLTexture {
        var mats = replace ? [MatUniform()] : l.matrices.prefix(32).compactMap { m -> MatUniform? in
            m.inverted().map { i in
                MatUniform(x: SIMD4(Float(i.a), Float(i.c), Float(i.tx), 0), y: SIMD4(Float(i.b), Float(i.d), Float(i.ty), 0), w: SIMD4(Float(i.p), Float(i.q), Float(i.r), 0))
            }
        }
        guard !mats.isEmpty else { return back }
        var points: [SIMD2<Float>] = []
        var masks = l.masks.prefix(16).map { m -> MaskUniform in
            let first = points.count
            if m.shape == .path { for i in stride(from: 0, to: min(m.points.count - 1, 256), by: 2) { points.append(SIMD2(Float(m.points[i]), Float(m.points[i + 1]))) } }
            return MaskUniform(rect: SIMD4(Float(m.centerX), Float(m.centerY), Float(m.width), Float(m.height)), feather: Float(m.feather), expansion: Float(m.expansion), opacity: Float(m.opacity),
                               shape: Int32(Mask.Shape.allCases.firstIndex(of: m.shape)!), mode: Int32(Mask.Mode.allCases.firstIndex(of: m.mode)!), inverted: m.inverted ? 1 : 0, first: Int32(first), count: Int32(points.count - first))
        }
        let isObject = l.layer.content.isObject
        var lights = isObject ? [] : l.lights.prefix(16).map { i -> LightUniform in
            let c = SIMD4(Float(i.color.r * i.intensity), Float(i.color.g * i.intensity), Float(i.color.b * i.intensity), Float(i.falloff))
            return LightUniform(position: i.position.map { SIMD4(Float($0.x), Float($0.y), Float($0.z), 1) } ?? .zero, color: c)
        }
        let size = replace ? SIMD2(Float(comp.width), Float(comp.height)) : SIMD2(Float(l.contentWidth), Float(l.contentHeight))
        var u = LayerUniforms(contentSize: size, renderScale: SIMD2(Float(back.width) / Float(comp.width), Float(back.height) / Float(comp.height)),
                              opacity: Float(l.opacity), blend: replace ? -1 : Int32(l.layer.blendMode.shaderIndex), matrixCount: Int32(mats.count),
                              maskCount: Int32(masks.count), matteMode: matte == nil ? -1 : Int32(MatteMode.allCases.firstIndex(of: l.matte!.mode)!), lightCount: Int32(lights.count))
        // Bound even when unused: Metal checks every buffer the kernel names.
        if masks.isEmpty { masks = [MaskUniform()] }
        if lights.isEmpty { lights = [LightUniform()] }
        if points.isEmpty { points = [.zero] }
        let out = try cb.temp(back.width, back.height)
        guard let e = cb.makeComputeCommandEncoder() else { throw RenderError.outOfMemory }
        e.setTexture(back, index: 0); e.setTexture(out, index: 1); e.setTexture(tex, index: 2); e.setTexture(matte ?? back, index: 3)
        e.setBytes(&u, length: MemoryLayout<LayerUniforms>.stride, index: 0)
        e.setBytes(&mats, length: MemoryLayout<MatUniform>.stride * mats.count, index: 1)
        e.setBytes(&masks, length: MemoryLayout<MaskUniform>.stride * masks.count, index: 2)
        // Up to 16 masks of 128 points would not fit setBytes' 4 KB.
        if points.count * MemoryLayout<SIMD2<Float>>.stride <= 4096 { e.setBytes(&points, length: MemoryLayout<SIMD2<Float>>.stride * points.count, index: 3) } else {
            guard let b = gpu.device.makeBuffer(bytes: points, length: MemoryLayout<SIMD2<Float>>.stride * points.count, options: .storageModeShared) else { e.endEncoding(); throw RenderError.outOfMemory }
            cb.holds.append(b); e.setBuffer(b, offset: 0, index: 3)
        }
        e.setBytes(&lights, length: MemoryLayout<LightUniform>.stride * lights.count, index: 4)
        try gpu.dispatch(e, "compositeLayer", out)
        e.endEncoding()
        return out
    }
}

private extension ResolvedLayer {
    /// The same picture inside a larger box: everything stays where it was on screen.
    func padded(by p: Double) -> ResolvedLayer {
        var o = self
        o.contentWidth += p * 2; o.contentHeight += p * 2
        o.matrices = matrices.map { $0.preTranslated(-p, -p) }
        let kx = contentWidth / o.contentWidth, ky = contentHeight / o.contentHeight, k = min(kx, ky)
        for i in o.masks.indices {
            o.masks[i].centerX = (o.masks[i].centerX * contentWidth + p) / o.contentWidth
            o.masks[i].centerY = (o.masks[i].centerY * contentHeight + p) / o.contentHeight
            o.masks[i].width *= kx; o.masks[i].height *= ky
            o.masks[i].feather *= k; o.masks[i].expansion *= k
        }
        for i in o.lights.indices { if let q = o.lights[i].position { o.lights[i].position = (q.x + p, q.y + p, q.z) } }
        return o
    }
}

extension RenderedFrame {
    /// Tightly packed BGRA bytes.
    func bytes() -> [UInt8] {
        var out = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        out.withUnsafeMutableBytes { texture.getBytes($0.baseAddress!, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0) }
        return out
    }

    func jpeg() -> Data? { cgImage().flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.8) } }

    func cgImage() -> CGImage? {
        let b = bytes()
        guard let p = CGDataProvider(data: Data(b) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: texture.width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension CompositionRenderer {
    /// Heat map of how far apart two finished frames are.
    func difference(_ a: RenderedFrame, _ b: RenderedFrame) async throws -> RenderedFrame {
        let out = try gpu.sharedTexture(b.texture.width, b.texture.height)
        guard let cb = gpu.queue.makeCommandBuffer(), let e = cb.makeComputeCommandEncoder() else { throw RenderError.outOfMemory }
        e.setTexture(a.texture, index: 0); e.setTexture(b.texture, index: 1); e.setTexture(out, index: 2)
        try gpu.dispatch(e, "difference", out)
        e.endEncoding()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in cb.addCompletedHandler { _ in c.resume() }; cb.commit() }
        return RenderedFrame(texture: out, frame: b.frame)
    }
}
