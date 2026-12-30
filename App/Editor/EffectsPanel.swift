import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

struct EffectsPanel: View {
    let session: ProjectSession, colorOnly: Bool
    @Environment(AppModel.self) private var model
    @State private var sheet: Sheet?
    @State private var naming = false
    @State private var name = ""
    @State private var picking: Picking?

    private enum Sheet: Identifiable { case effects, presets, transitions(UUID, UUID); var id: String { "\(self)" } }
    private enum Picking { case lut, preset }

    var body: some View {
        if let l = session.selected {
            if case .audio = l.content { ContentUnavailableView("No visual effects on audio", systemImage: "waveform") } else { stack(l) }
        } else { ContentUnavailableView("Select one layer", systemImage: colorOnly ? "camera.filters" : "sparkles", description: Text("To grade the whole edit, add an adjustment layer from the Add panel.")) }
    }

    private func shown(_ e: Effect) -> Bool { !colorOnly || EffectCatalog[e.type]?.category == "Color" }

    private func stack(_ l: Layer) -> some View {
        List {
            Group {
                HStack {
                    Button { sheet = .effects } label: { Label(colorOnly ? "Add color tool" : "Add effect", systemImage: "plus").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).accessibilityIdentifier("addEffect")
                    Button { sheet = .presets } label: { Label("Presets", systemImage: "square.stack") }.buttonStyle(.bordered).accessibilityIdentifier("effectPresets")
                    Menu {
                        Button("Save these effects as a preset", systemImage: "square.and.arrow.down") { name = ""; naming = true }.disabled(l.effects.isEmpty)
                        Button("Import a preset file", systemImage: "folder") { picking = .preset }
                        Button("Load a LUT (.cube)", systemImage: "cube.transparent") { picking = .lut }
                        Button("Copy effects", systemImage: "doc.on.doc") { model.effectClipboard = l.effects }.disabled(l.effects.isEmpty)
                        Button("Paste effects", systemImage: "doc.on.clipboard") { add(model.effectClipboard, l, "Paste effects") }.disabled(model.effectClipboard.isEmpty)
                        Button("Remove all effects", systemImage: "trash", role: .destructive) { session.editLayer(l.id, "Remove all effects") { $0.effects = [] } }.disabled(l.effects.isEmpty)
                    } label: { Image(systemName: "ellipsis.circle").font(.title3) }.accessibilityLabel("More effect tools")
                }
                if colorOnly { Text("Use the Presets button for \(PresetLibrary.color.count) grades and \(PresetLibrary.looks.count) looks.").font(.footnote).foregroundStyle(.secondary) }
            }.listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(.init(top: 6, leading: 12, bottom: 6, trailing: 12))
            ForEach(l.effects.filter(shown)) { e in
                EffectCard(session: session, layer: l, effect: e).listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(.init(top: 4, leading: 12, bottom: 4, trailing: 12))
            }.onMove { from, to in if !colorOnly { session.editLayer(l.id, "Reorder effects") { $0.effects.move(fromOffsets: from, toOffset: to) } } }
            if !colorOnly { transitions(l).listRowBackground(Color.clear).listRowSeparator(.hidden) }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 10)
        .sheet(item: $sheet) { s in
            switch s {
            case .effects: EffectBrowser(category: colorOnly ? "Color" : nil) { d in session.editLayer(l.id, "Add \(d.title)") { $0.effects.append(d.make()) } }
            case .presets: PresetBrowser(colorOnly: colorOnly) { p in add(p.effects, l, p.name) }
            case .transitions(let a, let b): TransitionBrowser(fps: session.comp.frameRate) { t, seconds in
                session.editComp(t.name) { try TransitionBuilder.apply(t.kind, to: &$0, outgoing: a, incoming: b, frames: max(2, $0.frame(seconds)), angle: t.angle, strength: t.strength) }
            }
            }
        }
        .alert("Save preset", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { if !name.isEmpty { model.savePreset(EffectPreset(name: name, category: "Mine", effects: l.effects)) } }
            Button("Cancel", role: .cancel) {}
        }
        .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }), allowedContentTypes: picking == .lut ? [.cubeLUT, .plainText, .data] : [.zmfpreset, .json]) { [picking] in
            guard case .success(let u) = $0 else { return }
            if picking == .lut { session.importLUT(u) } else if let p = model.importPreset(u) { add(p.effects, l, p.name) }
        }
    }

    private func add(_ e: [Effect], _ l: Layer, _ label: String) { session.editLayer(l.id, label) { $0.effects += e.map { var e = $0; e.id = UUID(); return e } } }

    /// Offered only when a clip really follows this one.
    @ViewBuilder private func transitions(_ l: Layer) -> some View {
        if let next = EditingAssistant.clips(session.comp).first(where: { abs($0.startFrame - l.endFrame) <= 1 && $0.id != l.id }) {
            Button { sheet = .transitions(l.id, next.id) } label: { Label("Transition into “\(next.name)”", systemImage: "rectangle.on.rectangle.angled").frame(maxWidth: .infinity) }.buttonStyle(.bordered).accessibilityIdentifier("addTransition")
        }
    }
}

struct EffectCard: View {
    let session: ProjectSession, layer: Layer, effect: Effect
    @State private var open = true
    @State private var showing = false
    var body: some View {
        if let d = EffectCatalog[effect.type] {
            DisclosureGroup(isExpanded: $open) {
                if d.id == "chromaKey" || d.parameters.contains(where: { $0.id == "r" }) && d.parameters.contains(where: { $0.id == "g" }) { color }
                ForEach(d.parameters) { s in PropertyRow(session: session, layer: layer, path: .effect(effect.id, s.id), title: s.title, unit: s.isLength ? "px" : "", range: s.range) }
                if d.needs == .lut { Text(effect.resource.map { String($0.dropFirst(9)) } ?? "No table loaded. Use the menu above to load a .cube file.").font(.caption).foregroundStyle(.secondary) }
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
                        Button("Duplicate", systemImage: "plus.square.on.square") { change { l, i in var e = l.effects[i]; e.id = UUID(); l.effects.insert(e, at: i + 1) } }
                        Button("Reset", systemImage: "arrow.counterclockwise") { change { l, i in l.effects[i].parameters = d.make().parameters } }
                        Button("About this effect", systemImage: "info.circle") { showing = true }
                        Button("Remove", systemImage: "trash", role: .destructive) { change { $0.effects.remove(at: $1) } }
                    } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36) }.accessibilityLabel("\(d.title) options")
                }
            }.padding(10).background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                .sheet(isPresented: $showing) { EffectDetail(effect: d) }
        }
    }
    /// One picker for effects that store a colour as separate channels.
    private var color: some View {
        let f = Double(session.playhead - layer.startFrame)
        func v(_ k: String) -> Double { layer[.effect(effect.id, k)]?.value(at: f) ?? 0 }
        return ColorPicker("Color", selection: Binding(get: { Color(.sRGB, red: v("r"), green: v("g"), blue: v("b")) }, set: { c in
            let n = RGBA(c)
            session.beginGesture()
            for (k, x) in [("r", n.r), ("g", n.g), ("b", n.b)] { session.set(.effect(effect.id, k), on: layer.id, to: x) }
            session.endGesture("Change color")
        }), supportsOpacity: false).font(.subheadline)
    }
    private func change(_ f: (inout Layer, Int) -> Void) { session.editLayer(layer.id, "Edit effect") { l in if let i = l.effects.firstIndex(where: { $0.id == effect.id }) { f(&l, i) } } }
}

// MARK: Browsers

/// Categories across the top, search, and a grid of real previews.
struct BrowserScaffold<Content: View>: View {
    let title: String, groups: [String]
    @Binding var group: String?
    @Binding var search: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        chip("All", nil)
                        ForEach(groups, id: \.self) { chip($0, $0) }
                    }.padding(.horizontal)
                }
                content.padding(.horizontal).padding(.bottom, 30)
            }
            .background(Theme.background).searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always)).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
    private func chip(_ t: String, _ v: String?) -> some View {
        Button(t) { group = v }.buttonStyle(.bordered).controlSize(.small).tint(group == v ? Theme.accent : .gray).accessibilityAddTraits(group == v ? .isSelected : []).accessibilityIdentifier("group-\(t)")
    }
}

private let previewGrid = [GridItem(.adaptive(minimum: 104), spacing: 10)]

struct EffectBrowser: View {
    @Environment(\.dismiss) private var dismiss
    var category: String?
    let pick: (EffectDescriptor) -> Void
    @State private var search = ""
    @State private var suite: String?
    @State private var detail: EffectDescriptor?

    var body: some View {
        let pool = EffectCatalog.all.filter { category == nil || $0.category == category }
        let items = pool.filter { (suite == nil || $0.suite == suite) && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.suite.localizedCaseInsensitiveContains(search) || $0.category.localizedCaseInsensitiveContains(search)) }
        BrowserScaffold(title: "Effects", groups: EffectCatalog.suites.filter { s in pool.contains { $0.suite == s } }, group: $suite, search: $search) {
            LazyVGrid(columns: previewGrid, spacing: 14) {
                ForEach(items) { d in
                    Button { pick(d); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            EffectThumbnail(key: d.id, effects: [EffectPreviewer.typical(d)])
                            Text(d.title).font(.caption).lineLimit(1)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(d.title).accessibilityIdentifier("effect-\(d.id)")
                        .contextMenu { Button("About this effect", systemImage: "info.circle") { detail = d } }
                }
            }
            Text("Touch and hold an effect for its description and a moving preview.").font(.caption).foregroundStyle(.secondary).padding(.top, 8)
        }.sheet(item: $detail) { d in EffectDetail(effect: d) { pick(d); dismiss() } }
    }
}

struct PresetBrowser: View {
    var colorOnly = false
    let pick: (EffectPreset) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var group: String?

    var body: some View {
        let all = model.presets + (colorOnly ? PresetLibrary.color + PresetLibrary.looks : PresetLibrary.effectStacks)
        let groups = all.reduce(into: [String]()) { if !$0.contains($1.category) { $0.append($1.category) } }
        let items = all.filter { (group == nil || $0.category == group) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
        BrowserScaffold(title: "Presets", groups: groups, group: $group, search: $search) {
            LazyVGrid(columns: previewGrid, spacing: 14) {
                ForEach(items, id: \.name) { p in
                    Button { pick(p); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 4) { EffectThumbnail(key: "preset." + p.name, effects: p.effects); Text(p.name).font(.caption).lineLimit(2, reservesSpace: true) }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(p.name)
                        .contextMenu {
                            if let u = (try? Exchange.encode(preset: p)).flatMap({ ProjectSession.share(p.name + ".zmfpreset", $0) }) { ShareLink(item: u) { Label("Share preset", systemImage: "square.and.arrow.up") } }
                            if model.presets.contains(where: { $0.id == p.id }) { Button("Delete", systemImage: "trash", role: .destructive) { model.deletePreset(p) } }
                        }
                }
            }
        }
    }
}

struct TransitionBrowser: View {
    let fps: Double
    let pick: (TransitionPreset, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var group: String?
    @State private var length: Double?

    var body: some View {
        // Without a search, one tile per kind keeps the grid readable; the variations appear under it.
        let pool = search.isEmpty ? TransitionPreset.basics : TransitionPreset.library.filter { $0.name.localizedCaseInsensitiveContains(search) }
        BrowserScaffold(title: "Transitions", groups: TransitionKind.Level.allCases.map(\.rawValue), group: $group, search: $search) {
            MenuRow("Length", selection: $length) {
                Text("As designed").tag(Double?.none)
                ForEach([0.1, 0.2, 0.3, 0.5, 0.8, 1.2, 2], id: \.self) { Text("\($0.formatted()) s").tag(Optional($0)) }
            }
            LazyVGrid(columns: previewGrid, spacing: 14) {
                ForEach(TransitionKind.Level.allCases.filter { group == nil || $0.rawValue == group }, id: \.self) { level in
                    let items = pool.filter { $0.kind.level == level }
                    if !items.isEmpty {
                        Section {
                            ForEach(items) { tile($0) }
                        } header: {
                            Text("\(level.rawValue) · \(items.count)").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6).accessibilityAddTraits(.isHeader)
                        }
                    }
                }
            }
            Text("Search for a direction or speed (“whip left”, “zoom hard”), or touch and hold a tile for its variations: \(TransitionPreset.library.count) presets from \(TransitionKind.allCases.count - 1) transitions.").font(.caption).foregroundStyle(.secondary).padding(.top, 8)
        }
    }

    private func tile(_ t: TransitionPreset) -> some View {
        Button { pick(t, length ?? t.seconds); dismiss() } label: {
            VStack(alignment: .leading, spacing: 4) { TransitionThumbnail(preset: t); Text(search.isEmpty ? t.kind.title : t.name).font(.caption).lineLimit(2) }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(t.name).accessibilityIdentifier("transition-\(t.kind.rawValue)")
            .contextMenu {
                ForEach(TransitionPreset.library.filter { $0.kind == t.kind && $0.name != t.name }.prefix(26)) { v in Button(v.name) { pick(v, length ?? v.seconds); dismiss() } }
            }
    }
}

struct VelocityBrowser: View {
    let pick: (PresetLibrary.VelocityCurve) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var group: String?
    var body: some View {
        let all = PresetLibrary.velocity, groups = all.reduce(into: [String]()) { if !$0.contains($1.family) { $0.append($1.family) } }
        BrowserScaffold(title: "Velocity", groups: groups, group: $group, search: $search) {
            LazyVGrid(columns: previewGrid, spacing: 14) {
                ForEach(all.filter { (group == nil || $0.family == group) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }) { v in
                    Button { pick(v); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Canvas { ctx, s in
                                let top = max(2, (0...40).map { v.speed(Double($0) / 40) }.max() ?? 2)
                                ctx.stroke(Path { p in
                                    for i in 0...40 {
                                        let t = Double(i) / 40, q = CGPoint(x: t * s.width, y: s.height * (0.92 - 0.84 * v.speed(t) / top))
                                        if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                                    }
                                }, with: .color(Theme.accent), lineWidth: 2)
                            }.frame(height: 54).background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
                            Text(v.name).font(.caption).lineLimit(2, reservesSpace: true)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(v.name)
                }
            }
        }
    }
}

extension RGBA {
    /// Clamped sRGB components of a SwiftUI colour.
    init(_ c: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1), a)
    }
}
