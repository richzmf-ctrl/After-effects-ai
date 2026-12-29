import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

/// Slider, keyframe button and exact value for any animatable property.
/// A long press on the name offers curves, expressions and keyframe tools.
struct PropertyRow: View {
    let session: ProjectSession, layer: Layer, path: PropertyPath, title: String, unit: String, range: ClosedRange<Double>
    var body: some View {
        let f = Double(session.playhead - layer.startFrame), v = layer[path] ?? AnimatedValue(0), source = layer.expressions[path.key]
        ValueRow(title: title, unit: unit, value: v.value(at: f), range: range, animated: v.isAnimated,
                 onKeyframe: { session.toggleKeyframe(path, on: layer.id); return true },
                 onBegin: { session.beginGesture() }, onChange: { session.set(path, on: layer.id, to: $0) }, onEnd: { session.endGesture("Change \(title)") },
                 isKeyed: v.keyframes.contains { abs($0.frame - f) < 0.5 }, onSelect: { session.focusedPath = path }, menu: AnyView(menu(v, f)), isDriven: source != nil)
    }

    @ViewBuilder private func menu(_ v: AnimatedValue, _ f: Double) -> some View {
        Button("Select for the graph editor", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { session.focusedPath = path }
        if path.supportsExpressions {
            Button(layer.expressions[path.key] == nil ? "Add expression" : "Edit expression", systemImage: "function") { session.editingExpression = ExpressionTarget(layer: layer.id, path: path) }
        }
        if v.isAnimated {
            Button("Copy keyframes", systemImage: "doc.on.doc") { session.keyClipboard = v.copied() }
            Button("Reverse keyframes", systemImage: "arrow.left.arrow.right") { change("Reverse keyframes") { $0 = $0.reversed() } }
            Button("Remove all keyframes", systemImage: "diamond", role: .destructive) { change("Remove keyframes") { $0 = AnimatedValue($0.value(at: f)) } }
        }
        if !session.keyClipboard.isEmpty { Button("Paste keyframes here", systemImage: "doc.on.clipboard") { change("Paste keyframes") { $0 = $0.pasting(session.keyClipboard, at: f) } } }
    }
    private func change(_ label: String, _ f: (inout AnimatedValue) -> Void) { session.editLayer(layer.id, label) { l in var v = l[path] ?? AnimatedValue(0); f(&v); l[path] = v } }
}

/// Undoable binding to one field of a layer.
@MainActor func layerBinding<T: Equatable>(_ s: ProjectSession, _ l: Layer, _ label: String, _ k: WritableKeyPath<Layer, T>) -> Binding<T> {
    Binding(get: { s.comp.layer(l.id)?[keyPath: k] ?? l[keyPath: k] }, set: { v in s.editLayer(l.id, label) { $0[keyPath: k] = v } })
}

struct PropertiesPanel: View {
    let session: ProjectSession
    @Environment(AppModel.self) private var model
    @State private var open: Set<String> = ["Transform", "Character", "Particles", "Camera", "Light"]
    @State private var velocity = false
    @State private var typography = false
    @State private var fonts = false
    @State private var picking: Picking?
    @State private var exchange: String?
    private enum Picking { case svg, csv }

    var body: some View {
        if let l = session.selected { panel(l) } else if session.selection.count > 1 { several } else { ScrollView { CompositionSettings(session: session).padding(12) } }
    }

    private func panel(_ l: Layer) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Layer name", text: layerBinding(session, l, "Rename", \.name)).font(.headline)
                content(l)
                if case .audio = l.content {} else { transform(l); compositing(l); masks(l) }
                timing(l)
                keyframeFiles(l)
            }.padding(12)
        }
        .sheet(isPresented: $velocity) { VelocityBrowser { v in session.editComp("Velocity: \(v.name)") { try $0.applyVelocity(l.id, speed: v.speed) } } }
        .sheet(isPresented: $typography) { TypographyBrowser { t in restyle(l, t) } }
        .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }), allowedContentTypes: picking == .svg ? [.svg] : [.commaSeparatedText, .plainText]) { [picking] in
            guard case .success(let u) = $0 else { return }
            picking == .svg ? importPath(u, l) : importCSV(u, l)
        }
        .alert("Keyframe file", isPresented: Binding(get: { exchange != nil }, set: { if !$0 { exchange = nil } })) { Button("OK") {} } message: { Text(exchange ?? "") }
    }

    private var several: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(session.selection.count) layers selected").font(.headline)
                AlignControls(session: session)
                HStack {
                    Button("Spread across") { session.distribute(horizontally: true) }
                    Button("Spread down") { session.distribute(horizontally: false) }
                }.buttonStyle(.bordered).disabled(session.selection.count < 3)
                Button("Stagger start times") {
                    session.editComp("Stagger") { c in
                        let ids = c.layers.map(\.id).filter(session.selection.contains), step = max(1, c.frame(0.1)), first = c.layers.filter { session.selection.contains($0.id) }.map(\.startFrame).min() ?? 0
                        for (i, id) in ids.enumerated() { try c.move(id, toStart: first + i * step) }
                    }
                }.buttonStyle(.bordered)
                Text("Use the timeline tools to split, nest or delete all of them.").font(.footnote).foregroundStyle(.secondary)
            }.padding(12)
        }
    }

    /// Remembers which sections are open while switching layers.
    private func section<C: View>(_ t: String, title: String? = nil, @ViewBuilder _ c: @escaping () -> C) -> some View {
        DisclosureGroup(title ?? t, isExpanded: Binding(get: { open.contains(t) }, set: { if $0 { open.insert(t) } else { open.remove(t) } })) { VStack(alignment: .leading, spacing: 10, content: c).padding(.top, 6) }
    }

    // MARK: Content

    @ViewBuilder private func content(_ l: Layer) -> some View {
        switch l.content {
        case .text(let t): text(l, t)
        case .shape(let s):
            section("Shape") {
                MenuRow("Kind", selection: field(l, s, \.kind, LayerContent.shape)) { ForEach(ShapeSpec.Kind.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
                number("Width", s.width, 1...4000) { v in var s = s; s.width = max(1, v); put(l, .shape(s)) }
                number("Height", s.height, 1...4000) { v in var s = s; s.height = max(1, v); put(l, .shape(s)) }
                if s.kind == .rectangle { number("Corner radius", s.cornerRadius, 0...1000) { v in var s = s; s.cornerRadius = max(0, v); put(l, .shape(s)) } }
                color("Fill", s.fill) { c in var s = s; s.fill = c; put(l, .shape(s)) }
            }
        case .solid(let c): color("Color", c) { put(l, .solid($0)) }
        case .particles(let p): particles(l, p)
        case .camera(let c):
            section("Camera") {
                number("Field of view", c.fieldOfView, 5...120) { v in var c = c; c.fieldOfView = min(max(v, 1), 170); put(l, .camera(c)) }
                Toggle("Depth of field", isOn: field(l, c, \.depthOfField, LayerContent.camera))
                if c.depthOfField {
                    number("Focus distance", c.focus, -3000...3000) { v in var c = c; c.focus = v; put(l, .camera(c)) }
                    number("Blur amount", c.aperture, 0...200) { v in var c = c; c.aperture = max(0, v); put(l, .camera(c)) }
                }
                Text("Moves only layers that have the 3D switch on. Keyframe Position and Rotation below to fly the camera.").font(.caption).foregroundStyle(.secondary)
            }
        case .light(let s):
            section("Light") {
                MenuRow("Kind", selection: field(l, s, \.kind, LayerContent.light)) { Text("Ambient").tag(LightSpec.Kind.ambient); Text("Point").tag(LightSpec.Kind.point) }
                color("Color", s.color) { c in var s = s; s.color = c; put(l, .light(s)) }
                number("Intensity", s.intensity, 0...4) { v in var s = s; s.intensity = max(0, v); put(l, .light(s)) }
                if s.kind == .point { number("Falloff", s.falloff, 0...4000) { v in var s = s; s.falloff = max(0, v); put(l, .light(s)) } }
                Text("Lights shade 3D layers. They do not cast shadows.").font(.caption).foregroundStyle(.secondary)
            }
        case .video, .image, .placeholder:
            Menu {
                ForEach(session.footage) { a in Button(a.name) { replace(l, a) } }
            } label: { Label("Replace footage", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity) }.buttonStyle(.bordered).disabled(session.footage.isEmpty)
        case .composition(let id):
            Button { session.edit("Open nested composition") { $0.mainCompositionID = id } } label: { Label("Open nested composition", systemImage: "arrow.down.right.square").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
        default: EmptyView()
        }
    }

    @ViewBuilder private func text(_ l: Layer, _ t: TextSpec) -> some View {
        TextField("Text", text: Binding(get: { t.string }, set: { s in var t = t; t.string = s; put(l, .text(t)) }), axis: .vertical).textFieldStyle(.roundedBorder).accessibilityIdentifier("layerText")
        Button { typography = true } label: { Label("Typography presets", systemImage: "textformat.alt").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
        section("Character") {
            Button { fonts = true } label: { LabeledContent("Font", value: t.fontName.replacingOccurrences(of: "-", with: " ")).font(.subheadline).contentShape(Rectangle()) }.buttonStyle(.plain)
                .sheet(isPresented: $fonts) { FontList(selected: t.fontName) { f in var t = t; t.fontName = f; put(l, .text(t)) } }
            number("Size", t.size, 8...600) { v in var t = t; t.size = max(1, v); put(l, .text(t)) }
            number("Tracking", t.tracking, -100...600) { v in var t = t; t.tracking = v; put(l, .text(t)) }
            color("Fill", t.color) { c in var t = t; t.color = c; put(l, .text(t)) }
            number("Outline", t.strokeWidth, 0...40) { v in var t = t; t.strokeWidth = max(0, v); put(l, .text(t)) }
            if t.strokeWidth > 0 || t.extrusion > 0 { color(t.extrusion > 0 ? "Side color" : "Outline color", t.strokeColor) { c in var t = t; t.strokeColor = c; put(l, .text(t)) } }
        }
        section("Paragraph") {
            Picker("Alignment", selection: field(l, t, \.alignment, LayerContent.text)) {
                Image(systemName: "text.alignleft").tag(TextSpec.Alignment.left); Image(systemName: "text.aligncenter").tag(TextSpec.Alignment.center); Image(systemName: "text.alignright").tag(TextSpec.Alignment.right)
            }.pickerStyle(.segmented)
            number("Line spacing", t.lineSpacing, 0.5...3) { v in var t = t; t.lineSpacing = min(max(v, 0.3), 5); put(l, .text(t)) }
        }
        section("Text animation") {
            Toggle("Animate text", isOn: Binding(get: { t.animator != nil }, set: { on in var t = t; t.animator = on ? TextAnimator(.rise) : nil; if on { t.extrusion = 0 }; put(l, .text(t)) }))
            if let a = t.animator { animation(l, t, a) }
        }
        section("3D text") {
            number("Depth", t.extrusion, 0...200) { v in var t = t; t.extrusion = max(0, v); if v > 0 { t.animator = nil }; put(l, .text(t)) }
            Text("Real extruded letters. Turn them with Rotation X and Y. Letter-by-letter animation is available for flat text only.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func animation(_ l: Layer, _ t: TextSpec, _ a: TextAnimator) -> some View {
        func edit(_ f: (inout TextAnimator) -> Void) { var t = t, a = a; f(&a); t.animator = a; put(l, .text(t)) }
        return Group {
                MenuRow("Movement", selection: Binding(get: { a.motion }, set: { v in edit { $0.motion = v } })) { ForEach(TextAnimator.Motion.allCases, id: \.self) { Text($0.title).tag($0) } }
                MenuRow("By", selection: Binding(get: { a.unit }, set: { v in edit { $0.unit = v } })) { ForEach(TextAnimator.Unit.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
                MenuRow("Order", selection: Binding(get: { a.order }, set: { v in edit { $0.order = v } })) { Text("Forward").tag(TextAnimator.Order.forward); Text("Backward").tag(TextAnimator.Order.backward); Text("From centre").tag(TextAnimator.Order.fromCenter); Text("Random").tag(TextAnimator.Order.random) }
                number("Delay between", a.stagger, 0...0.5) { v in edit { $0.stagger = max(0, v) } }
                number("Length of each", a.duration, 0.03...2) { v in edit { $0.duration = max(0.01, v) } }
                number("Amount", a.amount, 0...3) { v in edit { $0.amount = max(0, v) } }
                Toggle("Overshoot", isOn: Binding(get: { a.overshoot }, set: { v in edit { $0.overshoot = v } }))
                Toggle("Animate out as well", isOn: Binding(get: { a.out }, set: { v in edit { $0.out = v } }))
        }
    }

    private func particles(_ l: Layer, _ p: ParticleSpec) -> some View {
        func set(_ f: (inout ParticleSpec) -> Void) { var p = p; f(&p); put(l, .particles(p)) }
        return section("Particles") {
            MenuRow("Preset", selection: Binding(get: { p.preset }, set: { n in if let q = ParticleSpec.preset(n) { put(l, .particles(q)) } })) { ForEach(ParticleSpec.presets, id: \.preset) { Text($0.preset).tag($0.preset) } }
            MenuRow("Particle", selection: field(l, p, \.sprite, LayerContent.particles)) { ForEach(ParticleSpec.Sprite.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
            MenuRow("Emitter", selection: field(l, p, \.emitter, LayerContent.particles)) { ForEach(ParticleSpec.Emitter.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
            number("Particles per second", p.rate, 0...1000) { v in set { $0.rate = max(0, v) } }
            number("Lifetime", p.life, 0.1...12) { v in set { $0.life = max(0.05, v) } }
            number("Speed", p.speed, 0...3000) { v in set { $0.speed = max(0, v) } }
            number("Direction", p.direction, -180...180) { v in set { $0.direction = v } }
            number("Spread", p.spread, 0...360) { v in set { $0.spread = min(max(v, 0), 360) } }
            Group {
                number("Gravity", p.gravity, -2000...2000) { v in set { $0.gravity = v } }
                number("Wind", p.windX, -1500...1500) { v in set { $0.windX = v } }
                number("Turbulence", p.turbulence, 0...600) { v in set { $0.turbulence = max(0, v) } }
                number("Size at birth", p.sizeStart, 0...300) { v in set { $0.sizeStart = max(0, v) } }
                number("Size at death", p.sizeEnd, 0...300) { v in set { $0.sizeEnd = max(0, v) } }
                number("Depth", p.depth, 0...2000) { v in set { $0.depth = max(0, v) } }
                number("Opacity", p.opacity, 0...1) { v in set { $0.opacity = min(max(v, 0), 1) } }
            }
            Group {
                number("Emitter width", p.width, 0...3000) { v in set { $0.width = max(0, v) } }
                number("Emitter height", p.height, 0...3000) { v in set { $0.height = max(0, v) } }
                number("Reaction to sound", p.audioReaction, 0...3) { v in set { $0.audioReaction = max(0, v) } }
                if p.audioReaction > 0, session.comp.audioLevels == nil { Button("Measure the soundtrack") { session.measureLoudness() }.buttonStyle(.bordered) }
                color("Color at birth", p.colorStart) { c in set { $0.colorStart = c } }
                color("Color at death", p.colorEnd) { c in set { $0.colorEnd = c } }
                Toggle("Glowing (additive)", isOn: field(l, p, \.additive, LayerContent.particles))
                Button("New variation") { set { $0.seed += 1 } }.buttonStyle(.bordered)
            }
        }
    }

    private func replace(_ l: Layer, _ a: MediaAsset) {
        let target = session.project.blueprint.flatMap { b in l.referenceShot.flatMap { b.shots.indices.contains($0) ? b.shots[$0].color : nil } }
        session.editLayer(l.id, "Replace footage") { $0.replaceMedia(with: a, targetColor: target) }
    }

    private func restyle(_ l: Layer, _ t: PresetLibrary.Typography) {
        session.editLayer(l.id, "Typography: \(t.name)") { l in
            guard case .text(let old) = l.content else { return }
            var s = t.spec
            // Keep the words and the size relative to this composition.
            s.string = old.string; s.size *= Double(min(session.comp.width, session.comp.height)) / 1080
            l.content = .text(s); l.effects += t.effects
        }
    }

    private func put(_ l: Layer, _ c: LayerContent) { session.editLayer(l.id, "Edit \(l.name)") { $0.content = c } }
    /// Binding to one field of a layer's content.
    private func field<S, T>(_ l: Layer, _ s: S, _ k: WritableKeyPath<S, T>, _ wrap: @escaping (S) -> LayerContent) -> Binding<T> {
        Binding(get: { s[keyPath: k] }, set: { v in var s = s; s[keyPath: k] = v; put(l, wrap(s)) })
    }

    private func number(_ t: String, _ v: Double, _ r: ClosedRange<Double>, _ set: @escaping (Double) -> Void) -> some View {
        ValueRow(title: t, value: v, range: r, onBegin: { session.beginGesture() }, onChange: set, onEnd: { session.endGesture("Change \(t)") })
    }

    private func color(_ t: String, _ c: RGBA, _ set: @escaping (RGBA) -> Void) -> some View {
        ColorPicker(t, selection: Binding(get: { Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a) }, set: { set(RGBA($0)) })).font(.subheadline)
    }

    // MARK: Transform and compositing

    private func transform(_ l: Layer) -> some View {
        let w = Double(session.comp.width), h = Double(session.comp.height)
        return section("Transform") {
            HStack {
                Toggle(isOn: layerBinding(session, l, "3D layer", \.is3D)) { Label("3D layer", systemImage: "cube") }.toggleStyle(.button)
                Spacer()
                Button("Reset") { session.editLayer(l.id, "Reset transform") { $0.transform = Transform() } }.buttonStyle(.bordered)
                Menu {
                    Button("Follow an SVG path", systemImage: "scribble") { picking = .svg }
                    ForEach(SessionPaths.all, id: \.name) { p in Button(p.name) { follow(p.points(w, h), l) } }
                } label: { Label("Motion path", systemImage: "point.topleft.down.to.point.bottomright.curvepath").labelStyle(.iconOnly) }.buttonStyle(.bordered)
            }.controlSize(.small)
            AlignControls(session: session)
            ForEach(TransformProperty.allCases.filter { l.is3D || !$0.is3D || (l.content.isObject && $0 != .positionZ) }, id: \.self) { p in
                PropertyRow(session: session, layer: l, path: .transform(p), title: p.title, unit: p.unit, range: Self.range(p, w, h))
            }
        }
    }
    static func range(_ p: TransformProperty, _ w: Double, _ h: Double) -> ClosedRange<Double> {
        switch p {
        case .anchorX, .positionX: -w...w
        case .anchorY, .positionY: -h...h
        case .scale, .scaleX, .scaleY: 0...400
        case .rotation, .rotationX, .rotationY: -360...360
        case .skewX, .skewY: -80...80
        case .positionZ: -3000...3000
        case .opacity: 0...100
        }
    }

    private func compositing(_ l: Layer) -> some View {
        section("Compositing") {
            MenuRow("Blend mode", selection: layerBinding(session, l, "Blend mode", \.blendMode)) { ForEach(ZMFCore.BlendMode.allCases, id: \.self) { Text($0.label).tag($0) } }
            MenuRow("Parent", selection: Binding(get: { l.parentID }, set: { p in session.editComp("Parent") { try $0.setParent(l.id, to: p) } })) {
                Text("None").tag(UUID?.none)
                ForEach(session.comp.layers.filter { $0.id != l.id }) { Text($0.name).tag(Optional($0.id)) }
            }
            MenuRow("Track matte", selection: Binding(get: { l.trackMatte?.layerID }, set: { m in session.editLayer(l.id, "Track matte") { l in l.trackMatte = m.map { TrackMatte(layerID: $0, mode: l.trackMatte?.mode ?? .alpha) } } })) {
                Text("None").tag(UUID?.none)
                ForEach(session.comp.layers.filter { $0.id != l.id }) { Text($0.name).tag(Optional($0.id)) }
            }
            if let m = l.trackMatte {
                MenuRow("Matte type", selection: Binding(get: { m.mode }, set: { v in session.editLayer(l.id, "Matte type") { $0.trackMatte?.mode = v } })) {
                    Text("Alpha").tag(MatteMode.alpha); Text("Alpha inverted").tag(MatteMode.alphaInverted); Text("Luma").tag(MatteMode.luma); Text("Luma inverted").tag(MatteMode.lumaInverted)
                }
            }
            if l.content.assetID != nil, !l.content.isObject {
                MenuRow("Fit", selection: layerBinding(session, l, "Fit", \.fit)) { Text("Fill").tag(FitMode.fill); Text("Fit").tag(FitMode.fit); Text("Original").tag(FitMode.none) }
                if l.fit == .fill {
                    number("Framing X", l.focusX, 0...1) { v in session.editLayer(l.id, "Framing") { $0.focusX = min(max(v, 0), 1) } }
                    number("Framing Y", l.focusY, 0...1) { v in session.editLayer(l.id, "Framing") { $0.focusY = min(max(v, 0), 1) } }
                }
            }
            Toggle("Motion blur", isOn: layerBinding(session, l, "Motion blur", \.motionBlur))
            if l.motionBlur {
                number("Shutter angle", l.shutterAngle, 0...720) { v in session.editLayer(l.id, "Shutter") { $0.shutterAngle = min(max(v, 0), 720) } }
                number("Shutter phase", l.shutterPhase, -360...360) { v in session.editLayer(l.id, "Shutter") { $0.shutterPhase = v } }
            }
        }
    }

    private func masks(_ l: Layer) -> some View {
        section("Masks", title: "Masks (\(l.masks.count))") {
            ForEach(Array(l.masks.enumerated()), id: \.element.id) { i, m in
                HStack {
                    Text("\(i + 1). \(m.shape == .path ? "Drawn" : m.shape.rawValue.capitalized)").font(.subheadline.weight(.semibold)); Spacer()
                    Picker("Mode", selection: Binding(get: { m.mode }, set: { v in mask(l, i) { $0.mode = v } })) { ForEach(Mask.Mode.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }.labelsHidden()
                    IconButton("Invert mask", "circle.righthalf.filled", active: m.inverted) { mask(l, i) { $0.inverted.toggle() } }
                    IconButton("Remove mask", "trash") { session.editLayer(l.id, "Remove mask") { if $0.masks.indices.contains(i) { $0.masks.remove(at: i) } } }
                }
                ForEach(Mask.Property.allCases, id: \.self) { p in PropertyRow(session: session, layer: l, path: .mask(m.id, p), title: p.title, unit: "", range: p.range) }
            }
            HStack {
                Button("Rectangle") { addMask(l, .rectangle) }
                Button("Ellipse") { addMask(l, .ellipse) }
                Button { session.drawingMask = l.id } label: { Label("Draw", systemImage: "lasso") }
            }.buttonStyle(.bordered)
            if session.drawingMask == l.id { Text("Draw a closed shape on the preview.").font(.footnote).foregroundStyle(Theme.key) }
        }
    }
    private func addMask(_ l: Layer, _ s: Mask.Shape) { session.editLayer(l.id, "Add mask") { $0.masks.append(Mask(shape: s)) } }
    private func mask(_ l: Layer, _ i: Int, _ f: (inout Mask) -> Void) { session.editLayer(l.id, "Edit mask") { if $0.masks.indices.contains(i) { f(&$0.masks[i]) } } }

    // MARK: Timing

    private func timing(_ l: Layer) -> some View {
        section("Timing") {
            LabeledContent("Start", value: "f \(l.startFrame)"); LabeledContent("Duration", value: "\(l.durationFrames) frames")
            if l.content.isTimeBased, l.timeRemap == nil {
                number("Speed", l.speed, -4...8) { v in if abs(v) >= 0.05 { session.editComp("Speed") { try $0.setSpeed(l.id, v) } } }
            }
            if case .video = l.content {
                Button { velocity = true } label: { Label("Velocity presets", systemImage: "gauge.with.dots.needle.67percent").frame(maxWidth: .infinity) }.buttonStyle(.bordered).accessibilityIdentifier("velocityPresets")
                Menu("Quick velocity") { ForEach(VelocityPreset.allCases, id: \.self) { p in Button(p.title) { session.editComp("Velocity") { try $0.applyVelocity(l.id, p) } } } }
                Button("Freeze at playhead") {
                    let t = l.sourceTime(atCompFrame: Double(session.playhead), frameRate: session.comp.frameRate)
                    session.editLayer(l.id, "Freeze frame") { $0.timeRemap = AnimatedValue(t) }
                }
                if l.timeRemap != nil { Button("Remove time remap") { session.editLayer(l.id, "Remove time remap") { $0.timeRemap = nil } } }
                MenuRow("Slow motion", selection: layerBinding(session, l, "Slow motion", \.interpolation)) { ForEach(FrameInterpolationMode.allCases, id: \.self) { Text($0.title).tag($0) } }
            }
        }
    }

    // MARK: Files

    private func keyframeFiles(_ l: Layer) -> some View {
        section("Keyframe files") {
            HStack {
                if let u = ProjectSession.share("\(l.name)-keyframes.csv", Data(Exchange.csv(l, frameRate: session.comp.frameRate).utf8)) { ShareLink(item: u) { Label("Export CSV", systemImage: "square.and.arrow.up") } }
                Button { picking = .csv } label: { Label("Import CSV", systemImage: "square.and.arrow.down") }
            }.buttonStyle(.bordered)
            Text("Columns: \(Exchange.csvHeader)").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func read(_ u: URL) -> String? {
        let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
        return try? String(contentsOf: u, encoding: .utf8)
    }
    private func importCSV(_ u: URL, _ l: Layer) {
        guard let s = read(u) else { exchange = "That file could not be read as text."; return }
        do {
            var copy = l
            let r = try Exchange.importCSV(s, into: &copy, frameRate: session.comp.frameRate)
            session.editLayer(l.id, "Import keyframes") { $0 = copy }
            exchange = "\(r.properties) propert\(r.properties == 1 ? "y" : "ies") imported." + (r.skipped.isEmpty ? "" : "\nNot supported and left out: \(r.skipped.joined(separator: ", "))")
        } catch { exchange = error.localizedDescription }
    }
    private func importPath(_ u: URL, _ l: Layer) {
        guard let s = read(u) else { exchange = "That file could not be read as text."; return }
        do { follow(SVGPath.fitted(try SVGPath.outline(s), width: Double(session.comp.width) * 0.8, height: Double(session.comp.height) * 0.8), l) } catch { exchange = error.localizedDescription }
    }
    private func follow(_ p: [SVGPath.Point], _ l: Layer) { session.editLayer(l.id, "Motion path") { $0.followPath(p, compWidth: Double(session.comp.width), compHeight: Double(session.comp.height)) } }
}

/// Ready-made routes for the motion path menu, in composition pixels.
enum SessionPaths {
    struct Route { let name: String; let points: (Double, Double) -> [SVGPath.Point] }
    static let all: [Route] = [
        Route(name: "Circle") { w, h in ring(w, h) { (cos($0), sin($0)) } },
        Route(name: "Figure eight") { w, h in ring(w, h) { (sin($0), sin($0 * 2) * 0.5) } },
        Route(name: "Wave across") { w, h in (0...48).map { i in let t = Double(i) / 48; return (w * (0.1 + 0.8 * t), h / 2 + sin(t * 4 * .pi) * h * 0.08) } },
        Route(name: "Arc across") { w, h in (0...48).map { i in let t = Double(i) / 48; return (w * (0.12 + 0.76 * t), h * (0.6 - 0.25 * sin(t * .pi))) } },
    ]
    private static func ring(_ w: Double, _ h: Double, _ f: (Double) -> (Double, Double)) -> [SVGPath.Point] {
        (0...48).map { i in let q = f(Double(i) / 48 * 2 * .pi), r = min(w, h) * 0.32; return (w / 2 + q.0 * r, h / 2 + q.1 * r) }
    }
}

struct AlignControls: View {
    let session: ProjectSession
    var body: some View {
        HStack(spacing: 0) { ForEach(ProjectSession.Alignment.allCases, id: \.self) { a in IconButton("Align \(a.title.lowercased())", a.icon) { session.align(a) }.frame(maxWidth: .infinity) } }
    }
}

private struct FontList: View {
    let selected: String
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    private static let fonts: [String] = UIFont.familyNames.sorted().flatMap { UIFont.fontNames(forFamilyName: $0).sorted() }
    var body: some View {
        NavigationStack { List(Self.fonts.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { f in
            Button { pick(f); dismiss() } label: {
                HStack { Text(f.replacingOccurrences(of: "-", with: " ")).font(.custom(f, size: 18)); Spacer(); if f == selected { Image(systemName: "checkmark") } }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.searchable(text: $search).navigationTitle("Font").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } } }
    }
}

struct TypographyBrowser: View {
    let pick: (PresetLibrary.Typography) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var group: String?
    var body: some View {
        let all = PresetLibrary.typography, families = all.reduce(into: [String]()) { let f = Self.face($1); if !$0.contains(f) { $0.append(f) } }
        BrowserScaffold(title: "Typography", groups: families, group: $group, search: $search) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(all.filter { (group == nil || Self.face($0) == group) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }) { t in
                    Button { pick(t); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Aa Bb").font(.custom(t.spec.fontName, size: 26)).lineLimit(1)
                            Text(t.name).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Theme.raised, in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    private static func face(_ t: PresetLibrary.Typography) -> String { t.name.components(separatedBy: " – ").first ?? t.name }
}

/// Checks the text while typing and shows the value it gives at the playhead.
struct ExpressionEditor: View {
    let session: ProjectSession, target: ExpressionTarget
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""

    private var layer: Layer? { session.comp.layer(target.layer) }
    private var result: Result<Double, Error>? {
        guard let layer, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Result { try ZMFCore.Expression.check(source, on: layer, path: target.path, comp: session.comp, project: session.project, frame: Double(session.playhead)) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(layer?.title(target.path) ?? "") {
                    TextField("wiggle(3, 30)", text: $source, axis: .vertical).font(.body.monospaced()).lineLimit(3...10).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("expression")
                    switch result {
                    case .success(let v)?: LabeledContent("Value now", value: v.formatted(.number.precision(.fractionLength(0...2))))
                    case .failure(let e)?: Text(e.localizedDescription).font(.footnote).foregroundStyle(.orange)
                    case nil: Text("Leave empty to remove the expression.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Start from") {
                    ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(ZMFCore.Expression.presets, id: \.name) { p in Button(p.name) { source = p.source }.buttonStyle(.bordered) } } }
                }
                if source.contains("audio") || source.contains("bass"), session.comp.audioLevels == nil { Section { Button("Measure the soundtrack") { session.measureLoudness() } } footer: { Text("“audio” and “bass” stay at zero until the soundtrack has been measured.") } }
                Section { ForEach(ZMFCore.Expression.functions, id: \.self) { Text($0).font(.caption.monospaced()) } } header: { Text("Functions") } footer: { Text("A small, safe subset of the JavaScript expressions known from desktop tools. Loops, custom functions and files are not available.") }
                Section("Names you can use") { ForEach(ZMFCore.Expression.variables, id: \.self) { Text($0).font(.caption.monospaced()) } }
                if let layer, layer.expressions[target.path.key] != nil {
                    Section {
                        Button("Turn into keyframes") {
                            let v = FrameEvaluator(project: session.project).bakeExpression(layer, target.path, in: session.comp)
                            session.editLayer(layer.id, "Bake expression") { $0[target.path] = v; $0.expressions[target.path.key] = nil }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Expression").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        let s = source.trimmingCharacters(in: .whitespacesAndNewlines)
                        session.editLayer(target.layer, s.isEmpty ? "Remove expression" : "Expression") { $0.expressions[target.path.key] = s.isEmpty ? nil : s }
                        dismiss()
                    }.disabled({ if case .failure? = result { true } else { false } }())
                }
            }
        }.onAppear { source = layer?.expressions[target.path.key] ?? "" }
    }
}

struct CompositionSettings: View {
    let session: ProjectSession
    var body: some View {
        let c = session.comp
        VStack(alignment: .leading, spacing: 12) {
            Text("Composition").font(.headline)
            LabeledContent("Size", value: "\(c.width) × \(c.height)")
            Menu("Change size") {
                ForEach([("9:16", 1080, 1920), ("16:9", 1920, 1080), ("1:1", 1080, 1080), ("4:5", 1080, 1350), ("3:2", 1620, 1080), ("21:9", 2520, 1080), ("4K 16:9", 3840, 2160)], id: \.0) { s in
                    Button("\(s.0) · \(s.1)×\(s.2)") { session.editComp("Resize") { $0.width = s.1; $0.height = s.2 } }
                }
            }
            MenuRow("Frame rate", selection: Binding(get: { c.frameRate }, set: { v in session.editComp("Frame rate") { $0.convert(toFrameRate: v) } })) {
                ForEach(Array(Set([24, 25, 30, 48, 50, 60, 120, c.frameRate])).sorted(), id: \.self) { Text("\($0.formatted(.number.precision(.fractionLength(0...2)))) fps").tag($0) }
            }
            ValueRow(title: "Length", unit: " s", value: c.duration, range: 0.5...max(60, c.duration * 1.5), onBegin: { session.beginGesture() },
                     onChange: { v in session.editComp("Length") { $0.durationFrames = max(1, $0.frame(max(0.05, v))) } }, onEnd: { session.endGesture("Length") })
            ColorPicker("Background", selection: Binding(get: { Color(.sRGB, red: c.background.r, green: c.background.g, blue: c.background.b) }, set: { v in session.editComp("Background") { $0.background = RGBA(v) } }), supportsOpacity: false).font(.subheadline)
            HStack {
                Button("Measure loudness") { session.measureLoudness() }
                if c.audioLevels != nil { Label("Measured", systemImage: "checkmark").font(.caption).foregroundStyle(.green) }
            }.buttonStyle(.bordered)
            Text("Lets expressions and particles react to the soundtrack.").font(.caption).foregroundStyle(.secondary)
            Text("Select a layer in the timeline to edit it.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private extension ZMFCore.BlendMode {
    /// "softLight" becomes "Soft light".
    var label: String { let s = rawValue.replacingOccurrences(of: "([A-Z])", with: " $1", options: .regularExpression).lowercased(); return s.prefix(1).uppercased() + s.dropFirst() }
}
