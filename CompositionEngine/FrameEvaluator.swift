import Foundation

public struct ResolvedEffect: Equatable, Sendable {
    public var type: String
    public var values: [String: Double]
    public var resource: String?
    /// True when the effect would hand its input back unchanged, so the renderer can skip it.
    public var isIdentity: Bool {
        if type == "shake" { return self["amplitude"] == 0 && self["rotation"] == 0 }
        if type == "vortex" { return self["angle"] == 0 && self["pull"] == 0 }
        // Cropping to the frame has happened by the time effects run; only the bars are left to draw.
        if type == "frameCrop" { return self["sides"] == 0 && self["ends"] == 0 }
        if type == "slantedPanel" { return self["width"] >= 1 && self["position"] == 0 }
        if type == "deepBloom" { return self["intensity"] == 0 }
        if type == "pixelate" { return self["size"] <= 1 }
        if type == "kaleidoscope" { return self["mix"] == 0 }
        if type == "motionTile" { return self["scale"] == 1 && self["offsetX"] == 0 && self["offsetY"] == 0 && self["rotation"] == 0 }
        guard let first = EffectCatalog[type]?.parameters.first?.id else { return true }
        let strengths: Set = ["amount", "intensity", "progress", "length", "radius", "amplitude", "opacity", "shutter"]
        guard strengths.contains(first) || ["swirl", "spinBlur"].contains(type) else { return false }
        return abs(self[first]) < 1e-6
    }
    public subscript(_ key: String) -> Double { values[key] ?? EffectCatalog[type]?.spec(key)?.defaultValue ?? 0 }
}

/// A mask with its animation already evaluated.
public struct ResolvedMask: Equatable, Sendable {
    public var shape: Mask.Shape
    public var mode: Mask.Mode
    public var centerX, centerY, width, height, feather, expansion, opacity: Double
    public var inverted: Bool
    public var points: [Double]
}

/// A light as seen from one layer.
public struct ResolvedLight: Equatable, Sendable {
    /// In the layer's own pixels; nil for ambient light.
    public var position: (x: Double, y: Double, z: Double)?
    public var color: RGBA
    public var intensity: Double
    public var falloff: Double
    public static func == (a: Self, b: Self) -> Bool {
        a.position?.x == b.position?.x && a.position?.y == b.position?.y && a.position?.z == b.position?.z && a.color == b.color && a.intensity == b.intensity && a.falloff == b.falloff
    }
}

/// Part of a picture: corner and size, 0…1.
public struct UnitRect: Equatable, Sendable {
    public var x, y, width, height: Double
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
    public var matrices: [Homography]
    public var opacity: Double
    public var effects: [ResolvedEffect]
    public var masks: [ResolvedMask] = []
    /// Empty when the composition has no lights: the layer then keeps its own colours.
    public var lights: [ResolvedLight] = []
    /// Depth-of-field blur radius in composition pixels.
    public var defocus = 0.0
    /// X and Y turn, in degrees, of a real 3D object (model or extruded text) inside its own picture.
    public var objectRotation = (x: 0.0, y: 0.0)
    /// Distance from the camera, for ordering 3D layers.
    public var depth = 0.0
    /// The part of the source that is used as the layer's picture; nil is all of it.
    public var crop: UnitRect?
    /// Set only when the matte layer is itself active at this frame.
    public var matte: ResolvedMatte?

    public static func == (a: Self, b: Self) -> Bool {
        a.layer == b.layer && a.sourceTime == b.sourceTime && a.contentWidth == b.contentWidth && a.contentHeight == b.contentHeight && a.matrices == b.matrices && a.opacity == b.opacity
            && a.effects == b.effects && a.masks == b.masks && a.lights == b.lights && a.defocus == b.defocus && a.objectRotation == b.objectRotation && a.depth == b.depth && a.crop == b.crop && a.matte == b.matte
    }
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

/// Where the composition is viewed from.
struct CameraPose: Equatable {
    /// World → camera space.
    var view: Matrix4
    /// Pixels from the eye to the image plane.
    var focal: Double
    /// Default eye distance from the z = 0 plane.
    var distance: Double
    var spec: CameraSpec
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
        return ResolvedFrame(width: comp.width, height: comp.height, background: comp.background, time: frame / comp.frameRate,
                             layers: Self.depthSorted(visible.compactMap { resolve($0, comp, frame, matte: true) }))
    }

    /// Neighbouring 3D layers are drawn far to near; a 2D layer between them separates the groups.
    static func depthSorted(_ layers: [ResolvedLayer]) -> [ResolvedLayer] {
        var out: [ResolvedLayer] = [], run: [ResolvedLayer] = []
        func flush() { out += run.enumerated().sorted { ($1.element.depth, $0.offset) < ($0.element.depth, $1.offset) }.map(\.element); run = [] }
        for l in layers { if l.layer.is3D { run.append(l) } else { flush(); out.append(l) } }
        flush()
        return out
    }

    // MARK: Values

    /// The animated value, or its expression when there is one. A failing expression
    /// falls back to the animated value, so a typo can never blank the picture.
    public func value(_ layer: Layer, _ path: PropertyPath, at f: Double, in comp: Composition, depth: Int = 0) -> Double {
        let plain = layer[path] ?? AnimatedValue(0)
        guard !layer.expressions.isEmpty, depth < 8, let source = layer.expressions[path.key], let program = Expression.compiled(source) else { return plain.value(at: f) }
        let ctx = ExpressionContext(evaluator: self, comp: comp, layer: layer, path: path, value: plain, frame: f, depth: depth)
        return (try? program.evaluate(ctx)) ?? plain.value(at: f)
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

    /// Layer-space → comp-space mapping including parents and, for 3D layers, the camera.
    /// `cropped` layers are exactly as large as the frame.
    public func matrix(_ layer: Layer, in comp: Composition, frame: Double, cropped: Bool = false) -> Homography {
        let (w, h) = contentSize(layer, comp), cx = Double(comp.width) / 2, cy = Double(comp.height) / 2
        let place = cropped ? Affine.translate(-cx, -cy) : framing(layer, comp, w, h)
        guard layer.is3D else {
            var m = place.then(local(layer, frame, comp))
            for p in parents(layer, comp) { m = m.then(local(p, frame, comp)) }
            return Homography(m.then(.translate(cx, cy)))
        }
        let cam = camera(comp, frame)
        return Homography(plane: Matrix4(place).then(world(layer, frame, comp)).then(cam.view), focal: cam.focal, cx: cx, cy: cy)
    }

    /// Fill crops overflow around the focus point, never past an edge.
    private func framing(_ layer: Layer, _ comp: Composition, _ w: Double, _ h: Double) -> Affine {
        var cropX = 0.0, cropY = 0.0
        if layer.fit == .fill, layer.content.assetID != nil {
            let ox = max(0, (w - Double(comp.width)) / 2), oy = max(0, (h - Double(comp.height)) / 2)
            cropX = min(max((0.5 - layer.focusX) * w, -ox), ox)
            cropY = min(max((0.5 - layer.focusY) * h, -oy), oy)
        }
        return .translate(-w / 2 + cropX, -h / 2 + cropY)
    }

    /// What “Crop to Frame” leaves of footage that is larger than the frame.
    private func frameCrop(_ layer: Layer, _ comp: Composition, _ w: Double, _ h: Double, at f: Double) -> UnitRect? {
        let cw = Double(comp.width), ch = Double(comp.height)
        guard w >= cw, h >= ch, w > cw + 0.5 || h > ch + 0.5,
              layer.effects.contains(where: { $0.type == "frameCrop" && $0.enabled && value(layer, .effect($0.id, "toFrame"), at: f, in: comp) >= 0.5 }) else { return nil }
        let corner = framing(layer, comp, w, h).apply(0, 0)
        return UnitRect(x: (-cw / 2 - corner.x) / w, y: (-ch / 2 - corner.y) / h, width: cw / w, height: ch / h)
    }

    private func parents(_ layer: Layer, _ comp: Composition) -> [Layer] {
        guard layer.parentID != nil else { return [] }
        var out: [Layer] = [], next = layer.parentID, seen: Set<UUID> = [layer.id]
        while let id = next, let p = comp.layer(id), seen.insert(id).inserted { out.append(p); next = p.parentID }
        return out
    }

    /// Centre-relative transform of one layer.
    func local(_ layer: Layer, _ frame: Double, _ comp: Composition) -> Affine {
        let f = frame - Double(layer.startFrame)
        func v(_ p: TransformProperty) -> Double { value(layer, .transform(p), at: f, in: comp) }
        let s = v(.scale) / 100
        var m = Affine.translate(-v(.anchorX), -v(.anchorY)).then(.scale(s * v(.scaleX) / 100, s * v(.scaleY) / 100))
        let kx = v(.skewX), ky = v(.skewY)
        if kx != 0 || ky != 0 { m = m.then(Affine(1, tan(min(max(ky, -89), 89) * .pi / 180), tan(min(max(kx, -89), 89) * .pi / 180), 1, 0, 0)) }
        return m.then(.rotate(degrees: v(.rotation))).then(.translate(v(.positionX), v(.positionY)))
    }

    /// The same transform in 3D: X, Y and Z rotation around the anchor, then position.
    func world(_ layer: Layer, _ frame: Double, _ comp: Composition) -> Matrix4 {
        parents(layer, comp).reduce(own3D(layer, frame, comp)) { $0.then(own3D($1, frame, comp)) }
    }

    private func own3D(_ l: Layer, _ frame: Double, _ comp: Composition) -> Matrix4 {
        let f = frame - Double(l.startFrame)
        func v(_ p: TransformProperty) -> Double { value(l, .transform(p), at: f, in: comp) }
        let s = v(.scale) / 100
        return Matrix4.translate(-v(.anchorX), -v(.anchorY), 0).then(.scale(s * v(.scaleX) / 100, s * v(.scaleY) / 100, 1))
            .then(.rotateZ(v(.rotation))).then(.rotateY(v(.rotationY))).then(.rotateX(v(.rotationX)))
            .then(.translate(v(.positionX), v(.positionY), v(.positionZ)))
    }

    /// The front-most active camera, or the default view in which z = 0 looks exactly like 2D.
    func camera(_ comp: Composition, _ frame: Double) -> CameraPose {
        func distance(_ fov: Double) -> Double { Double(comp.height) / 2 / tan(min(max(fov, 1), 170) * .pi / 360) }
        for l in comp.layers.reversed() where l.isVisible && l.contains(frame) {
            guard case .camera(let spec) = l.content else { continue }
            let d = distance(spec.fieldOfView)
            var pose = l
            // Zoom scales the lens, not the camera body.
            pose.transform.scale = AnimatedValue(100); pose.transform.scaleX = AnimatedValue(100); pose.transform.scaleY = AnimatedValue(100)
            let zoom = max(0.01, value(l, .transform(.scale), at: frame - Double(l.startFrame), in: comp) / 100)
            // Its own rotation turns the camera where it stands; a parent's swings it around the scene.
            var body = own3D(pose, frame, comp)
            body.m[11] -= d
            guard let view = parents(l, comp).reduce(body, { $0.then(own3D($1, frame, comp)) }).inverted() else { continue }
            return CameraPose(view: view, focal: d * zoom, distance: d, spec: spec)
        }
        let d = distance(CameraSpec().fieldOfView)
        return CameraPose(view: .translate(0, 0, d), focal: d, distance: d, spec: CameraSpec())
    }

    private func lights(for layer: Layer, _ comp: Composition, _ frame: Double, plane: Matrix4) -> [ResolvedLight] {
        let sources = comp.layers.filter { l in if case .light = l.content { return l.isVisible && l.contains(frame) }; return false }
        guard !sources.isEmpty, let toLayer = plane.inverted() else { return [] }
        return sources.compactMap { l in
            guard case .light(let s) = l.content else { return nil }
            let power = s.intensity * value(l, .transform(.opacity), at: frame - Double(l.startFrame), in: comp) / 100
            guard s.kind == .point else { return ResolvedLight(position: nil, color: s.color, intensity: power, falloff: 0) }
            let p = world(l, frame, comp).apply(0, 0, 0)
            return ResolvedLight(position: toLayer.apply(p.x, p.y, p.z), color: s.color, intensity: power, falloff: s.falloff)
        }
    }

    func resolve(_ original: Layer, _ comp: Composition, _ frame: Double, matte allowMatte: Bool) -> ResolvedLayer? {
        var layer = original, turn = (x: 0.0, y: 0.0)
        if layer.content.isObject {
            // The object itself turns; its picture stays flat towards the camera.
            let f = frame - Double(layer.startFrame)
            turn = (value(layer, .transform(.rotationX), at: f, in: comp), value(layer, .transform(.rotationY), at: f, in: comp))
            layer.transform.rotationX = AnimatedValue(0); layer.transform.rotationY = AnimatedValue(0)
            layer.expressions["transform.rotationX"] = nil; layer.expressions["transform.rotationY"] = nil
        }
        switch layer.content {
        case .null, .audio, .camera, .light: return nil
        default: break
        }
        let f = frame - Double(layer.startFrame)
        var opacity = min(max(value(layer, .transform(.opacity), at: f, in: comp) / 100, 0), 1)
        if case .composition(let id) = layer.content, id == comp.id { opacity = 0 }
        guard opacity > 0 else { return nil }
        var (w, h) = contentSize(layer, comp)
        let crop = frameCrop(layer, comp, w, h, at: f)
        if crop != nil { w = Double(comp.width); h = Double(comp.height) }

        var matrices = [matrix(layer, in: comp, frame: frame, cropped: crop != nil)]
        if layer.motionBlur, layer.shutterAngle > 0, motionBlurSamples > 1 {
            let span = layer.shutterAngle / 360, phase = layer.shutterPhase / 360
            // Centred shutter; clamped so blur never samples past the layer's own cut.
            let all = (0..<motionBlurSamples).map { i -> Homography in
                let o = (Double(i) / Double(motionBlurSamples - 1) - 0.5) * span + phase
                let t = min(max(frame + o, Double(layer.startFrame)), Double(layer.endFrame) - 0.001)
                return matrix(layer, in: comp, frame: t, cropped: crop != nil)
            }
            if all.contains(where: { $0 != matrices[0] }) { matrices = all }
        }

        var matte: ResolvedMatte?
        if allowMatte, let tm = layer.trackMatte, let source = comp.layer(tm.layerID), source.id != layer.id {
            let resolved = source.contains(frame) ? resolve(source, comp, frame, matte: false) : nil
            matte = ResolvedMatte(layers: resolved.map { [$0] } ?? [], mode: tm.mode)
        }
        var out = ResolvedLayer(
            layer: layer, sourceTime: layer.sourceTime(atCompFrame: frame, frameRate: comp.frameRate),
            contentWidth: w, contentHeight: h, matrices: matrices, opacity: opacity,
            effects: layer.effects.filter { $0.enabled && EffectCatalog[$0.type] != nil }.map { e in
                ResolvedEffect(type: e.type, values: Dictionary(uniqueKeysWithValues: e.parameters.keys.map { ($0, value(layer, .effect(e.id, $0), at: f, in: comp)) }), resource: e.resource)
            },
            matte: matte)
        out.objectRotation = turn; out.crop = crop
        out.masks = layer.masks.map { m in
            func v(_ p: Mask.Property) -> Double { value(layer, .mask(m.id, p), at: f, in: comp) }
            return ResolvedMask(shape: m.shape, mode: m.mode, centerX: v(.centerX), centerY: v(.centerY), width: v(.width), height: v(.height),
                                feather: max(0, v(.feather)), expansion: v(.expansion), opacity: min(max(v(.opacity), 0), 1), inverted: m.inverted, points: m.points)
        }
        if let c = crop {
            // Masks are drawn on the whole picture.
            for k in out.masks.indices {
                out.masks[k].centerX = (out.masks[k].centerX - c.x) / c.width; out.masks[k].centerY = (out.masks[k].centerY - c.y) / c.height
                out.masks[k].width /= c.width; out.masks[k].height /= c.height
                out.masks[k].feather /= max(c.width, c.height); out.masks[k].expansion /= max(c.width, c.height)
            }
        }
        if layer.is3D {
            let cam = camera(comp, frame), plane = Matrix4(crop != nil ? .translate(-w / 2, -h / 2) : framing(layer, comp, w, h)).then(world(layer, frame, comp))
            out.depth = plane.then(cam.view).apply(w / 2, h / 2, 0).z
            // Behind the eye.
            guard out.depth > 1 else { return nil }
            if cam.spec.depthOfField { out.defocus = abs(out.depth - cam.distance - cam.spec.focus) / 1000 * cam.spec.aperture }
            out.lights = lights(for: layer, comp, frame, plane: plane)
        }
        return out
    }
}
