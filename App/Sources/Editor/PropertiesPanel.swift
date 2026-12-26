import SwiftUI
import ZMFCore

struct PropertyRow: View {
    let session: ProjectSession, layer: Layer, path: PropertyPath, title: String, unit: String, range: ClosedRange<Double>
    var body: some View {
        let f = Double(session.playhead - layer.startFrame), v = layer[path] ?? AnimatedValue(0)
        ValueRow(title: title, unit: unit, value: v.value(at: f), range: range, animated: v.isAnimated,
                 onKeyframe: { session.toggleKeyframe(path, on: layer.id); return true },
                 onBegin: { session.beginGesture() }, onChange: { session.set(path, on: layer.id, to: $0) }, onEnd: { session.endGesture("Change \(title)") },
                 isKeyed: v.keyframes.contains { abs($0.frame - f) < 0.5 }, onSelect: { session.focusedPath = path })
    }
}

/// Undoable binding to one field of a layer.
@MainActor func layerBinding<T: Equatable>(_ s: ProjectSession, _ l: Layer, _ label: String, _ k: WritableKeyPath<Layer, T>) -> Binding<T> {
    Binding(get: { s.comp.layer(l.id)?[keyPath: k] ?? l[keyPath: k] }, set: { v in s.editLayer(l.id, label) { $0[keyPath: k] = v } })
}

struct PropertiesPanel: View {
    let session: ProjectSession
    @Environment(AppModel.self) private var model

    var body: some View {
        if let l = session.selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Layer name", text: layerBinding(session, l, "Rename", \.name)).font(.headline)
                    content(l)
                    if case .audio = l.content {} else { transform(l); compositing(l); masks(l) }
                    timing(l)
                }.padding(12)
            }
        } else if session.selection.count > 1 {
            ContentUnavailableView("\(session.selection.count) layers selected", systemImage: "square.stack", description: Text("Use the timeline tools, or select one layer to change its properties."))
        } else {
            ScrollView { CompositionSettings(session: session).padding(12) }
        }
    }

    @ViewBuilder private func content(_ l: Layer) -> some View {
        switch l.content {
        case .text(let t):
            DisclosureGroup("Text") {
                TextField("Text", text: Binding(get: { t.string }, set: { s in update(l) { if case .text(var t) = $0 { t.string = s; $0 = .text(t) } } }), axis: .vertical).textFieldStyle(.roundedBorder)
                number("Size", t.size, 8...600) { v in update(l) { if case .text(var t) = $0 { t.size = max(1, v); $0 = .text(t) } } }
                number("Outline", t.strokeWidth, 0...40) { v in update(l) { if case .text(var t) = $0 { t.strokeWidth = max(0, v); $0 = .text(t) } } }
                MenuRow("Font", selection: Binding(get: { t.fontName }, set: { f in update(l) { if case .text(var t) = $0 { t.fontName = f; $0 = .text(t) } } })) {
                    ForEach(["HelveticaNeue-Bold", "HelveticaNeue-CondensedBlack", "AvenirNext-Heavy", "Futura-CondensedExtraBold", "Georgia-Bold", "Didot-Bold", "Baskerville-SemiBoldItalic", "MarkerFelt-Wide", "Menlo-Bold", "SnellRoundhand-Bold"], id: \.self) { Text($0.replacingOccurrences(of: "-", with: " ")).tag($0) }
                }
                color("Fill", t.color) { c in update(l) { if case .text(var t) = $0 { t.color = c; $0 = .text(t) } } }
                color("Outline color", t.strokeColor) { c in update(l) { if case .text(var t) = $0 { t.strokeColor = c; $0 = .text(t) } } }
            }
        case .shape(let s):
            DisclosureGroup("Shape") {
                number("Width", s.width, 1...4000) { v in update(l) { if case .shape(var s) = $0 { s.width = max(1, v); $0 = .shape(s) } } }
                number("Height", s.height, 1...4000) { v in update(l) { if case .shape(var s) = $0 { s.height = max(1, v); $0 = .shape(s) } } }
                if s.kind == .rectangle { number("Corner radius", s.cornerRadius, 0...1000) { v in update(l) { if case .shape(var s) = $0 { s.cornerRadius = max(0, v); $0 = .shape(s) } } } }
                color("Fill", s.fill) { c in update(l) { if case .shape(var s) = $0 { s.fill = c; $0 = .shape(s) } } }
            }
        case .solid(let c): color("Color", c) { c in update(l) { $0 = .solid(c) } }
        case .video, .image, .placeholder:
            Menu {
                ForEach(session.footage) { a in Button(a.name) { replace(l, a) } }
            } label: { Label("Replace footage", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity) }.buttonStyle(.bordered).disabled(session.footage.isEmpty)
        default: EmptyView()
        }
    }

    private func replace(_ l: Layer, _ a: MediaAsset) {
        let target = session.project.blueprint.flatMap { b in l.referenceShot.flatMap { b.shots.indices.contains($0) ? b.shots[$0].color : nil } }
        session.editLayer(l.id, "Replace footage") { $0.replaceMedia(with: a, targetColor: target) }
    }

    private func update(_ l: Layer, _ f: (inout LayerContent) -> Void) { session.editLayer(l.id, "Edit \(l.name)") { f(&$0.content) } }

    private func number(_ t: String, _ v: Double, _ r: ClosedRange<Double>, _ set: @escaping (Double) -> Void) -> some View {
        ValueRow(title: t, value: v, range: r, onBegin: { session.beginGesture() }, onChange: set, onEnd: { session.endGesture("Change \(t)") })
    }

    private func color(_ t: String, _ c: RGBA, _ set: @escaping (RGBA) -> Void) -> some View {
        ColorPicker(t, selection: Binding(get: { Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a) }, set: { n in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(n).getRed(&r, green: &g, blue: &b, alpha: &a)
            set(RGBA(min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1), a))
        }))
    }

    private func transform(_ l: Layer) -> some View {
        let w = Double(session.comp.width), h = Double(session.comp.height)
        return DisclosureGroup("Transform", isExpanded: .constant(true)) {
            ForEach(TransformProperty.allCases, id: \.self) { p in
                let r: ClosedRange<Double> = switch p {
                case .anchorX, .positionX: -w...w
                case .anchorY, .positionY: -h...h
                case .scale, .scaleX, .scaleY: 0...400
                case .rotation: -360...360
                case .opacity: 0...100
                }
                PropertyRow(session: session, layer: l, path: .transform(p), title: p.title, unit: p.unit, range: r)
            }
        }
    }

    private func compositing(_ l: Layer) -> some View {
        DisclosureGroup("Compositing") {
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
            if l.content.assetID != nil { MenuRow("Fit", selection: layerBinding(session, l, "Fit", \.fit)) { Text("Fill").tag(FitMode.fill); Text("Fit").tag(FitMode.fit); Text("Original").tag(FitMode.none) } }
            Toggle("Motion blur", isOn: layerBinding(session, l, "Motion blur", \.motionBlur))
            if l.motionBlur { number("Shutter angle", l.shutterAngle, 0...720) { v in session.editLayer(l.id, "Shutter") { $0.shutterAngle = min(max(v, 0), 720) } } }
        }
    }

    private func masks(_ l: Layer) -> some View {
        DisclosureGroup("Masks (\(l.masks.count))") {
            ForEach(Array(l.masks.enumerated()), id: \.element.id) { i, m in
                HStack {
                    Text(m.shape.rawValue.capitalized).font(.subheadline.weight(.semibold)); Spacer()
                    Toggle("Invert", isOn: Binding(get: { m.inverted }, set: { v in mask(l, i) { $0.inverted = v } })).fixedSize()
                    IconButton("Remove mask", "trash") { session.editLayer(l.id, "Remove mask") { if $0.masks.indices.contains(i) { $0.masks.remove(at: i) } } }
                }
                number("Centre X", m.centerX, 0...1) { v in mask(l, i) { $0.centerX = v } }
                number("Centre Y", m.centerY, 0...1) { v in mask(l, i) { $0.centerY = v } }
                number("Width", m.width, 0...2) { v in mask(l, i) { $0.width = max(0, v) } }
                number("Height", m.height, 0...2) { v in mask(l, i) { $0.height = max(0, v) } }
                number("Feather", m.feather, 0...1) { v in mask(l, i) { $0.feather = max(0, v) } }
            }
            HStack { ForEach(Mask.Shape.allCases, id: \.self) { s in Button("Add \(s.rawValue)") { session.editLayer(l.id, "Add mask") { $0.masks.append(Mask(shape: s)) } }.buttonStyle(.bordered) } }
        }
    }
    private func mask(_ l: Layer, _ i: Int, _ f: (inout Mask) -> Void) { session.editLayer(l.id, "Edit mask") { if $0.masks.indices.contains(i) { f(&$0.masks[i]) } } }

    private func timing(_ l: Layer) -> some View {
        DisclosureGroup("Timing") {
            LabeledContent("Start", value: "f \(l.startFrame)"); LabeledContent("Duration", value: "\(l.durationFrames) frames")
            if l.content.isTimeBased, l.timeRemap == nil {
                number("Speed", l.speed, -4...8) { v in if abs(v) >= 0.05 { session.editComp("Speed") { try $0.setSpeed(l.id, v) } } }
            }
            if case .video = l.content {
                Menu("Velocity preset") { ForEach(VelocityPreset.allCases, id: \.self) { p in Button(p.title) { session.editComp("Velocity") { try $0.applyVelocity(l.id, p) } } } }
                Button("Freeze at playhead") {
                    let t = l.sourceTime(atCompFrame: Double(session.playhead), frameRate: session.comp.frameRate)
                    session.editLayer(l.id, "Freeze frame") { $0.timeRemap = AnimatedValue(t) }
                }
                if l.timeRemap != nil { Button("Remove time remap") { session.editLayer(l.id, "Remove time remap") { $0.timeRemap = nil } } }
                MenuRow("Slow motion", selection: layerBinding(session, l, "Slow motion", \.interpolation)) { ForEach(FrameInterpolationMode.allCases, id: \.self) { Text($0.title).tag($0) } }
            }
        }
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
                ForEach([("9:16", 1080, 1920), ("16:9", 1920, 1080), ("1:1", 1080, 1080), ("4:5", 1080, 1350), ("21:9", 2520, 1080), ("4K 16:9", 3840, 2160)], id: \.0) { s in
                    Button("\(s.0) · \(s.1)×\(s.2)") { session.editComp("Resize") { $0.width = s.1; $0.height = s.2 } }
                }
            }
            MenuRow("Frame rate", selection: Binding(get: { c.frameRate }, set: { v in session.editComp("Frame rate") { $0.convert(toFrameRate: v) } })) {
                ForEach(Array(Set([24, 25, 30, 50, 60, 120, c.frameRate])).sorted(), id: \.self) { Text("\($0.formatted(.number.precision(.fractionLength(0...2)))) fps").tag($0) }
            }
            ValueRow(title: "Length", unit: " s", value: c.duration, range: 0.5...max(60, c.duration * 1.5), onBegin: { session.beginGesture() },
                     onChange: { v in session.editComp("Length") { $0.durationFrames = max(1, $0.frame(max(0.05, v))) } }, onEnd: { session.endGesture("Length") })
            Text("Select a layer in the timeline to edit it.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct EffectsPanel: View {
    let session: ProjectSession, colorOnly: Bool
    @Environment(AppModel.self) private var model
    @State private var browsing = false
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        if let l = session.selected {
            if case .audio = l.content { ContentUnavailableView("No visual effects on audio", systemImage: "waveform") } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Button { browsing = true } label: { Label(colorOnly ? "Add color tool" : "Add effect", systemImage: "plus").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).accessibilityIdentifier("addEffect")
                            Menu {
                                ForEach(EffectPreset.builtIn + model.presets) { p in Button(p.name) { apply(p, l) } }
                                Divider()
                                Button("Save these effects as a preset") { name = ""; naming = true }.disabled(l.effects.isEmpty)
                            } label: { Label("Presets", systemImage: "square.stack") }.buttonStyle(.bordered)
                        }
                        ForEach(l.effects.filter { !colorOnly || EffectCatalog[$0.type]?.category == "Color" }) { EffectCard(session: session, layer: l, effect: $0) }
                        if !colorOnly { transitions(l) }
                    }.padding(12)
                }
                .sheet(isPresented: $browsing) { EffectBrowser(category: colorOnly ? "Color" : nil) { d in session.editLayer(l.id, "Add \(d.title)") { $0.effects.append(d.make()) } } }
                .alert("Save preset", isPresented: $naming) {
                    TextField("Name", text: $name)
                    Button("Save") { if !name.isEmpty { model.savePreset(EffectPreset(name: name, category: "Mine", effects: l.effects)) } }
                    Button("Cancel", role: .cancel) {}
                }
            }
        } else { ContentUnavailableView("Select one layer", systemImage: colorOnly ? "camera.filters" : "sparkles", description: Text("To grade the whole edit, add an adjustment layer from the Add panel.")) }
    }

    private func apply(_ p: EffectPreset, _ l: Layer) { session.editLayer(l.id, p.name) { $0.effects += p.effects.map { var e = $0; e.id = UUID(); return e } } }

    /// Offered only when a clip really follows this one.
    @ViewBuilder private func transitions(_ l: Layer) -> some View {
        let next = EditingAssistant.clips(session.comp).first { abs($0.startFrame - l.endFrame) <= 1 && $0.id != l.id }
        if let next {
            Text("Transition into “\(next.name)”").font(.subheadline.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104))]) {
                ForEach(TransitionKind.allCases.filter { $0 != .cut }, id: \.self) { k in
                    Button(k.title) { session.editComp(k.title) { try TransitionBuilder.apply(k, to: &$0, outgoing: l.id, incoming: next.id, frames: max(4, Int($0.frameRate * 0.4))) } }.buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
    }
}

struct EffectCard: View {
    let session: ProjectSession, layer: Layer, effect: Effect
    @State private var open = true
    var body: some View {
        if let d = EffectCatalog[effect.type] {
            DisclosureGroup(isExpanded: $open) {
                ForEach(d.parameters) { s in PropertyRow(session: session, layer: layer, path: .effect(effect.id, s.id), title: s.title, unit: s.isLength ? "px" : "", range: s.range) }
            } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(d.title).font(.subheadline.weight(.semibold)).foregroundStyle(effect.enabled ? .primary : .secondary)
                        if let c = effect.confidence { Text("Detected, \(Int(c * 100))% confidence").font(.caption2).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    IconButton(effect.enabled ? "Turn off" : "Turn on", effect.enabled ? "eye" : "eye.slash") { change { $0.effects[$1].enabled.toggle() } }
                    Menu {
                        Button("Move up", systemImage: "arrow.up") { change { l, i in if i > 0 { l.effects.swapAt(i, i - 1) } } }
                        Button("Move down", systemImage: "arrow.down") { change { l, i in if i + 1 < l.effects.count { l.effects.swapAt(i, i + 1) } } }
                        Button("Reset", systemImage: "arrow.counterclockwise") { change { l, i in l.effects[i].parameters = d.make().parameters } }
                        Button("Remove", systemImage: "trash", role: .destructive) { change { $0.effects.remove(at: $1) } }
                    } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36) }.accessibilityLabel("\(d.title) options")
                }
            }.padding(10).background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private func change(_ f: (inout Layer, Int) -> Void) { session.editLayer(layer.id, "Edit effect") { l in if let i = l.effects.firstIndex(where: { $0.id == effect.id }) { f(&l, i) } } }
}

struct EffectBrowser: View {
    @Environment(\.dismiss) private var dismiss
    var category: String?
    let pick: (EffectDescriptor) -> Void
    @State private var search = ""
    var body: some View {
        let items = EffectCatalog.all.filter { (category == nil || $0.category == category) && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.suite.localizedCaseInsensitiveContains(search)) }
        NavigationStack {
            List {
                ForEach(Array(Set(items.map(\.category))).sorted(), id: \.self) { c in
                    Section(c) { ForEach(items.filter { $0.category == c }) { d in Button { pick(d); dismiss() } label: { VStack(alignment: .leading) { Text(d.title); Text(d.suite).font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityIdentifier("effect-\(d.id)") } }
                }
            }.searchable(text: $search).navigationTitle("Effects").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

private extension ZMFCore.BlendMode {
    /// "softLight" becomes "Soft light".
    var label: String { rawValue.replacingOccurrences(of: "([A-Z])", with: " $1", options: .regularExpression).lowercased().capitalized(first: true) }
}
private extension String { func capitalized(first: Bool) -> String { prefix(1).uppercased() + dropFirst() } }
