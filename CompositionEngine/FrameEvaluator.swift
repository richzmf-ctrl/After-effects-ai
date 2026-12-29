import Foundation

public struct ResolvedEffect: Equatable, Sendable {
    public var type: String
    public var values: [String: Double]
    public subscript(_ key: String) -> Double { values[key] ?? EffectCatalog[type]?.spec(key)?.defaultValue ?? 0 }
}

/// Everything a renderer needs for one layer at one instant.
public struct ResolvedLayer: Equatable, Sendable {
    public var layer: Layer
    public var sourceTime: Double
    /// Natural content size in composition pixels, before the transform.
    public var contentWidth: Double
    public var contentHeight: Double
    /// Layer pixels (origin top-left of content) → composition pixels.
    /// More than one entry when transform motion blur is on.
    public var matrices: [Affine]
    public var opacity: Double
    public var effects: [ResolvedEffect]
    /// Set only when the matte layer is itself active at this frame.
    public var matte: ResolvedMatte?
}

public struct ResolvedMatte: Equatable, Sendable {
    public var layers: [ResolvedLayer]
    public var mode: MatteMode
}

public struct ResolvedFrame: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var background: RGBA
    public var time: Double
    public var layers: [ResolvedLayer]
}

public struct FrameEvaluator: Sendable {
    public var project: Project
    public var motionBlurSamples = 12
    public init(project: Project) { self.project = project }

    public func evaluate(_ comp: Composition, frame: Double) -> ResolvedFrame {
        let anySolo = comp.layers.contains { $0.isSolo }
        let matteIDs = Set(comp.layers.compactMap { $0.trackMatte?.layerID })
        let visible = comp.layers.filter {
            $0.isVisible && (!anySolo || $0.isSolo) && !matteIDs.contains($0.id) && $0.contains(frame)
        }
        return ResolvedFrame(width: comp.width, height: comp.height, background: comp.background,
                             time: frame / comp.frameRate, layers: visible.compactMap { resolve($0, comp, frame, matte: true) })
    }

    func contentSize(_ layer: Layer, _ comp: Composition) -> (Double, Double) {
        let cw = Double(comp.width), ch = Double(comp.height)
        func fitted(_ w: Int, _ h: Int) -> (Double, Double) {
            guard w > 0, h > 0 else { return (cw, ch) }
            let sx = cw / Double(w), sy = ch / Double(h)
            let s: Double = switch layer.fit { case .fill: max(sx, sy); case .fit: min(sx, sy); case .none: 1 }
            return (Double(w) * s, Double(h) * s)
        }
        switch layer.content {
        case .video(let id), .image(let id):
            guard let a = project.asset(id) else { return (cw, ch) }
            return fitted(a.width, a.height)
        case .composition(let id):
            guard let c = project.composition(id) else { return (cw, ch) }
            return fitted(c.width, c.height)
        case .shape(let s): return (s.width, s.height)
        default: return (cw, ch)
        }
    }

    /// Layer-space → comp-space matrix including parents.
    public func matrix(_ layer: Layer, in comp: Composition, frame: Double) -> Affine {
        let (w, h) = contentSize(layer, comp)
        // Fill crops overflow around the focus point, never past an edge.
        var cropX = 0.0, cropY = 0.0
        if layer.fit == .fill, layer.content.assetID != nil {
            let ox = max(0, (w - Double(comp.width)) / 2), oy = max(0, (h - Double(comp.height)) / 2)
            cropX = min(max((0.5 - layer.focusX) * w, -ox), ox)
            cropY = min(max((0.5 - layer.focusY) * h, -oy), oy)
        }
        var m = Affine.translate(-w / 2, -h / 2).then(.translate(cropX, cropY)).then(local(layer, frame))
        var next = layer.parentID, seen: Set<UUID> = [layer.id]
        while let id = next, let p = comp.layer(id), seen.insert(id).inserted {
            m = m.then(local(p, frame))
            next = p.parentID
        }
        return m.then(.translate(Double(comp.width) / 2, Double(comp.height) / 2))
    }

    /// Centre-relative transform of one layer.
    func local(_ layer: Layer, _ frame: Double) -> Affine {
        let t = layer.transform, f = frame - Double(layer.startFrame)
        let s = t.scale.value(at: f) / 100
        return Affine.translate(-t.anchorX.value(at: f), -t.anchorY.value(at: f))
            .then(.scale(s * t.scaleX.value(at: f) / 100, s * t.scaleY.value(at: f) / 100))
            .then(.rotate(degrees: t.rotation.value(at: f)))
            .then(.translate(t.positionX.value(at: f), t.positionY.value(at: f)))
    }

    func resolve(_ layer: Layer, _ comp: Composition, _ frame: Double, matte allowMatte: Bool) -> ResolvedLayer? {
        switch layer.content {
        case .null, .audio: return nil
        default: break
        }
        let f = frame - Double(layer.startFrame)
        var opacity = min(max(layer.transform.opacity.value(at: f) / 100, 0), 1)
        if case .composition(let id) = layer.content, id == comp.id { opacity = 0 }
        guard opacity > 0 else { return nil }
        let (w, h) = contentSize(layer, comp)

        var matrices = [matrix(layer, in: comp, frame: frame)]
        if layer.motionBlur, layer.shutterAngle > 0, motionBlurSamples > 1 {
            let span = layer.shutterAngle / 360
            // Centred shutter; clamped so blur never samples past the layer's own cut.
            let all = (0..<motionBlurSamples).map { i -> Affine in
                let o = (Double(i) / Double(motionBlurSamples - 1) - 0.5) * span
                let t = min(max(frame + o, Double(layer.startFrame)), Double(layer.endFrame) - 0.001)
                return matrix(layer, in: comp, frame: t)
            }
            if all.contains(where: { $0 != matrices[0] }) { matrices = all }
        }

        var matte: ResolvedMatte?
        if allowMatte, let tm = layer.trackMatte, let source = comp.layer(tm.layerID), source.id != layer.id {
            let resolved = source.contains(frame) ? resolve(source, comp, frame, matte: false) : nil
            matte = ResolvedMatte(layers: resolved.map { [$0] } ?? [], mode: tm.mode)
        }
        return ResolvedLayer(
            layer: layer, sourceTime: layer.sourceTime(atCompFrame: frame, frameRate: comp.frameRate),
            contentWidth: w, contentHeight: h, matrices: matrices, opacity: opacity,
            effects: layer.effects.filter { $0.enabled && EffectCatalog[$0.type] != nil }.map { e in
                ResolvedEffect(type: e.type, values: e.parameters.mapValues { $0.value(at: f) })
            },
            matte: matte)
    }
}
