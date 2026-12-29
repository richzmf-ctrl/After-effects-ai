import SwiftUI
import ZMFCore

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
