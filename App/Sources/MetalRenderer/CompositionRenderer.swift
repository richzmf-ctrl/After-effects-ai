import CoreGraphics
import CoreVideo
import Metal
import ZMFCore

enum RenderQuality: Int, Codable, CaseIterable, Sendable {
    case batterySaver, balanced, maximum
    var title: String {
        switch self { case .batterySaver: "Battery Saver"; case .balanced: "Balanced"; case .maximum: "Maximum Quality" }
    }
    /// Longest preview side in pixels.
    var previewSide: Int { switch self { case .batterySaver: 640; case .balanced: 1080; case .maximum: 1920 } }
    var motionBlurSamples: Int { switch self { case .batterySaver: 5; case .balanced: 9; case .maximum: 16 } }
    /// Optical flow is too slow for smooth playback below maximum quality.
    var liveOpticalFlow: Bool { self == .maximum }
}

struct RenderSettings: Sendable {
    /// Output pixels per composition pixel.
    var scale = 1.0
    var motionBlurSamples = 12
    var opticalFlow = true
    var transparentBackground = false
    /// When set, only this layer is drawn (used by isolated effect previews).
    var onlyLayer: UUID?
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

    private func compose(_ cb: FrameScope, _ project: Project, _ comp: Composition, _ frame: Double, _ s: RenderSettings,
                         width: Int, height: Int, depth: Int) async throws -> MTLTexture {
        var ev = FrameEvaluator(project: project)
        ev.motionBlurSamples = s.motionBlurSamples
        var resolved = ev.evaluate(comp, frame: frame)
        if depth == 0, let only = s.onlyLayer { resolved.layers.removeAll { $0.layer.id != only } }
        var back = try cb.temp(width, height)
        var bg = depth == 0 && !s.transparentBackground ? resolved.background : RGBA(0, 0, 0, 0)
        if depth == 0 && !s.transparentBackground { bg.a = 1 }
        try clear(cb, back, bg)
        for l in resolved.layers {
            back = try await draw(cb, l, over: back, project, comp, resolved.time, s, depth)
        }
        return back
    }

    private func clear(_ cb: FrameScope, _ t: MTLTexture, _ c: RGBA) throws {
        guard let e = cb.makeComputeCommandEncoder() else { throw RenderError.outOfMemory }
        var v = SIMD4<Float>(Float(c.r * c.a), Float(c.g * c.a), Float(c.b * c.a), Float(c.a))
        e.setTexture(t, index: 0); e.setBytes(&v, length: 16, index: 0)
        try gpu.dispatch(e, "clearTo", t)
        e.endEncoding()
    }

    private func draw(_ cb: FrameScope, _ plain: ResolvedLayer, over back: MTLTexture, _ project: Project, _ comp: Composition,
                      _ time: Double, _ s: RenderSettings, _ depth: Int) async throws -> MTLTexture {
        let room = Self.effectRoom(plain), l = room > 0 ? plain.padded(by: room) : plain
        let isAdjustment = l.layer.content == .adjustment
        var matte: MTLTexture?
        if let m = l.matte {
            var t = try cb.temp(back.width, back.height)
            try clear(cb, t, RGBA(0, 0, 0, 0))
            for ml in m.layers { t = try await draw(cb, ml, over: t, project, comp, time, s, depth) }
            matte = t
        }
        let source: MTLTexture
        if isAdjustment { source = back } else {
            guard let t = try await content(cb, l, inset: room, project, comp, s, depth) else { return back }
            source = t
        }
        // Effect lengths are in composition pixels of the untransformed layer.
        let pixelScale = Double(source.width) / max(1, isAdjustment ? Double(comp.width) : l.contentWidth)
        let local = time - Double(l.layer.startFrame) / comp.frameRate
        let fx = try applyEffects(cb, l.effects, to: source, scale: pixelScale, time: local)
        if isAdjustment && fx === back { return back }
        return try composite(cb, fx, l, over: back, matte: matte, replace: isAdjustment, comp: comp)
    }

    /// The layer's own picture before effects, or nil when media is missing.
    private func content(_ cb: FrameScope, _ l: ResolvedLayer, inset: Double, _ project: Project, _ comp: Composition, _ s: RenderSettings, _ depth: Int) async throws -> MTLTexture? {
        switch l.layer.content {
        case .video(let id):
            guard let a = project.asset(id) else { return nil }
            // Decode no larger than the layer appears.
            let zoom = min(4, max(1, l.layer.transform.scale.value(at: 0) / 100))
            let side = Int((max(l.contentWidth, l.contentHeight) * s.scale * zoom).rounded(.up))
            let mode: FrameInterpolationMode = l.layer.interpolation == .opticalFlow && !s.opticalFlow ? .blend : l.layer.interpolation
            guard let f = try await media.video(a, at: l.sourceTime, maxSide: side, mode: mode) else { return nil }
            cb.holds.append(f)
            guard let b = f.next, f.mix > 0.02, f.mix < 0.98 else { return f.mix >= 0.98 ? f.next ?? f.current : f.current }
            let out = try cb.temp(f.current.width, f.current.height)
            guard let e = cb.makeComputeCommandEncoder() else { throw RenderError.outOfMemory }
            var u = SIMD4<Float>(Float(f.mix), f.flowSign, 0, 0)
            e.setTexture(f.current, index: 0); e.setTexture(b, index: 1); e.setTexture(out, index: 2); e.setBytes(&u, length: 16, index: 0)
            if let ab = f.forward, let ba = f.backward {
                e.setTexture(ab, index: 3); e.setTexture(ba, index: 4)
                try gpu.dispatch(e, "flowWarp", out)
            } else { try gpu.dispatch(e, "frameBlend", out) }
            e.endEncoding()
            return out
        case .image(let id):
            guard let a = project.asset(id) else { return nil }
            return try media.image(a, maxSide: Int(max(l.contentWidth, l.contentHeight) * max(1, s.scale) * 1.5))
        case .text, .shape, .solid, .placeholder:
            return try media.raster(l.layer.content, width: l.contentWidth, height: l.contentHeight, inset: inset, scale: s.scale)
        case .composition(let id):
            guard depth < 8, let c = project.composition(id) else { return nil }
            let (w, h) = Self.outputSize(c, scale: s.scale)
            return try await compose(cb, project, c, l.sourceTime * c.frameRate, s, width: w, height: h, depth: depth + 1)
        case .audio, .null, .adjustment: return nil
        }
    }

    // MARK: Effects

    /// Text and shapes get transparent room when an effect reaches past their edges;
    /// otherwise a glow or blur would stop at the layer's box. Effects that are laid
    /// out relative to the box keep it as it is.
    private static func effectRoom(_ l: ResolvedLayer) -> Double {
        switch l.layer.content { case .text, .shape: break; default: return 0 }
        let spreading: Set = ["glow", "edgeGlow", "gaussianBlur", "directionalBlur", "zoomBlur", "spinBlur", "rgbSplit", "chromaticAberration", "shake", "glitch"]
        let boxed: Set = ["vignette", "kaleidoscope", "motionTile", "lensDistortion", "lightLeak", "lensFlare"]
        let types = Set(l.effects.map(\.type))
        // A fixed size, so animating an effect doesn't redraw the text every frame.
        return !types.isDisjoint(with: spreading) && types.isDisjoint(with: boxed) ? 240 : 0
    }

    private struct FXUniforms {
        var time: Float, scale: Float
        var size: SIMD2<Float>
        var p: (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private func applyEffects(_ cb: FrameScope, _ fx: [ResolvedEffect], to source: MTLTexture, scale: Double, time: Double) throws -> MTLTexture {
        var t = source
        for e in fx {
            guard let d = EffectCatalog[e.type] else { continue }
            if isIdentity(e) { continue }
            var u = FXUniforms(time: Float(time), scale: Float(scale), size: SIMD2(Float(t.width), Float(t.height)))
            withUnsafeMutableBytes(of: &u.p) { raw in
                let p = raw.bindMemory(to: Float.self)
                for (i, s) in d.parameters.enumerated() where i < 16 { p[i] = Float(e[s.id] * (s.isLength ? scale : 1)) }
            }
            switch e.type {
            case "gaussianBlur": t = try blur(cb, t, sigma: Double(u.p.0) / 2, full: true)
            case "glow": t = try glow(cb, t, &u)
            default: t = try pass(cb, "fx_" + e.type, [t], &u, t.width, t.height)
            }
        }
        return t
    }

    /// Effects whose leading strength parameter is zero change nothing.
    private func isIdentity(_ e: ResolvedEffect) -> Bool {
        switch e.type {
        case "colorGrade", "colorWheels", "colorMatch", "splitTone", "kaleidoscope", "motionTile", "posterize", "pixelate": return false
        case "shake": return e["amplitude"] == 0 && e["rotation"] == 0
        default: return EffectCatalog[e.type]?.parameters.first.map { abs(e[$0.id]) < 1e-6 } ?? true
        }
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

    private struct LayerUniforms {
        var contentSize: SIMD2<Float>, renderScale: SIMD2<Float>
        var opacity: Float, blend: Int32, matrixCount: Int32, maskCount: Int32, matteMode: Int32, pad: Int32 = 0
    }
    private struct MatUniform { var abcd: SIMD4<Float>; var t: SIMD2<Float>; var pad = SIMD2<Float>() }
    private struct MaskUniform { var rect: SIMD4<Float>; var feather: Float; var shape: Int32; var inverted: Int32; var pad: Int32 = 0 }

    private func composite(_ cb: FrameScope, _ tex: MTLTexture, _ l: ResolvedLayer, over back: MTLTexture, matte: MTLTexture?, replace: Bool, comp: Composition) throws -> MTLTexture {
        var mats = replace ? [MatUniform(abcd: SIMD4(1, 0, 0, 1), t: .zero)] : l.matrices.prefix(32).compactMap { m -> MatUniform? in
            m.inverted().map { MatUniform(abcd: SIMD4(Float($0.a), Float($0.b), Float($0.c), Float($0.d)), t: SIMD2(Float($0.tx), Float($0.ty))) }
        }
        guard !mats.isEmpty else { return back }
        var masks = l.layer.masks.prefix(16).map {
            MaskUniform(rect: SIMD4(Float($0.centerX), Float($0.centerY), Float($0.width), Float($0.height)), feather: Float($0.feather), shape: $0.shape == .rectangle ? 0 : 1, inverted: $0.inverted ? 1 : 0)
        }
        let size = replace ? SIMD2(Float(comp.width), Float(comp.height)) : SIMD2(Float(l.contentWidth), Float(l.contentHeight))
        var u = LayerUniforms(contentSize: size, renderScale: SIMD2(Float(back.width) / Float(comp.width), Float(back.height) / Float(comp.height)),
                              opacity: Float(l.opacity), blend: replace ? -1 : Int32(l.layer.blendMode.shaderIndex), matrixCount: Int32(mats.count),
                              maskCount: Int32(masks.count), matteMode: matte == nil ? -1 : Int32(MatteMode.allCases.firstIndex(of: l.matte!.mode)!))
        if masks.isEmpty { masks = [MaskUniform(rect: .zero, feather: 0, shape: 0, inverted: 0)] }
        let out = try cb.temp(back.width, back.height)
        guard let e = cb.makeComputeCommandEncoder() else { throw RenderError.outOfMemory }
        e.setTexture(back, index: 0); e.setTexture(out, index: 1); e.setTexture(tex, index: 2); e.setTexture(matte ?? back, index: 3)
        e.setBytes(&u, length: MemoryLayout<LayerUniforms>.stride, index: 0)
        e.setBytes(&mats, length: MemoryLayout<MatUniform>.stride * mats.count, index: 1)
        e.setBytes(&masks, length: MemoryLayout<MaskUniform>.stride * masks.count, index: 2)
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
        o.matrices = matrices.map { Affine.translate(-p, -p).then($0) }
        let kx = contentWidth / o.contentWidth, ky = contentHeight / o.contentHeight
        for i in o.layer.masks.indices {
            o.layer.masks[i].centerX = (o.layer.masks[i].centerX * contentWidth + p) / o.contentWidth
            o.layer.masks[i].centerY = (o.layer.masks[i].centerY * contentHeight + p) / o.contentHeight
            o.layer.masks[i].width *= kx; o.layer.masks[i].height *= ky
            o.layer.masks[i].feather *= min(kx, ky)
        }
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
