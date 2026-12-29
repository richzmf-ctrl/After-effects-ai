import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

/// Built-in and own editing styles. All of them are plain data that can be opened, changed and shared.
struct StyleWorkshopView: View {
    @Environment(AppModel.self) private var model
    @State private var prompting = false
    @State private var importing = false
    @State private var prompt = ""
    @State private var editing: EditStyle?
    @State private var search = ""

    var body: some View {
        List {
            Section("Mine") {
                ForEach(shown(model.styles)) { s in
                    row(s).swipeActions {
                        Button("Delete", role: .destructive) { model.delete(s) }
                        ShareLink(item: AppModel.styleURL(s)) { Text("Share") }
                    }
                }
                if model.styles.isEmpty { Text("Analyse a finished edit in ZMF EditDNA and save it as a style, describe one in words, import a .zmfstyle file, or change a copy of a style below.").font(.footnote).foregroundStyle(.secondary) }
            }
            Section("Core styles") { ForEach(shown(EditStyle.coreStyles)) { row($0) } }
            Section("ZMF Exclusive") { ForEach(shown(EditStyle.exclusiveStyles)) { row($0) } }
        }
        .searchable(text: $search).scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Style Workshop")
        .toolbar {
            Menu {
                Button("Learn from a finished edit", systemImage: "waveform.badge.magnifyingglass") { model.path = [.reference] }.disabled(model.session == nil)
                Button("From a description", systemImage: "text.bubble") { prompt = ""; prompting = true }
                Button("Import file", systemImage: "folder") { importing = true }
            } label: { Image(systemName: "plus") }.accessibilityLabel("Add style")
        }
        .alert("Describe a style", isPresented: $prompting) {
            TextField("e.g. fast silver-blue velocity edit", text: $prompt)
            Button("Create") { if !prompt.isEmpty { editing = EditStyle.fromPrompt(prompt, name: String(prompt.prefix(40))) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Recognised words set clip length, transitions, motion, effects and colour.") }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zmfstyle]) { if case .success(let u) = $0 { model.importStyle(u) } }
        .sheet(item: $editing) { s in StyleEditor(style: s, isNew: !model.styles.contains { $0.id == s.id }) }
    }

    private func shown(_ s: [EditStyle]) -> [EditStyle] { s.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.notes.localizedCaseInsensitiveContains(search) } }

    private func row(_ s: EditStyle) -> some View {
        Button {
            var c = s
            // Built-in styles stay as they are; you edit a copy.
            if !model.styles.contains(where: { $0.id == s.id }) { c.id = UUID(); c.name += " copy"; c.category = "Mine" }
            editing = c
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(s.name).font(.headline)
                if !s.notes.isEmpty { Text(s.notes).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                Text("Clips average \((s.clipLengths.reduce(0, +) / Double(max(1, s.clipLengths.count))).formatted(.number.precision(.fractionLength(1)))) s · \(Int(s.beatSync * 100))% on beat").font(.caption2).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Every part of a style that the auto editor uses.
struct StyleEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var style: EditStyle
    let isNew: Bool

    var body: some View {
        NavigationStack {
            Form { about; rhythm; transitions; beats; effectLists; atmosphere; framing }
            .navigationTitle(isNew ? "New style" : "Style").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { model.save(style); dismiss() }.disabled(style.name.isEmpty || style.clipLengths.isEmpty) }
            }
        }
    }

    @ViewBuilder private var about: some View {
        Section {
            TextField("Name", text: $style.name)
            TextField("Description", text: $style.notes, axis: .vertical)
        }
    }

    @ViewBuilder private var rhythm: some View {
        Section("Rhythm") {
            row("Average clip", " s", 0.15...8, average) { v in let k = v / max(0.01, average); style.clipLengths = style.clipLengths.map { min(max($0 * k, 0.1), 20) } }
            row("Cuts on beat", "%", 0...100, style.beatSync * 100) { style.beatSync = $0 / 100 }
            row("Playback speed", "×", 0.2...3, style.averageSpeed) { style.averageSpeed = $0 }
            row("Clips played backwards", "%", 0...100, style.reverseShare * 100) { style.reverseShare = $0 / 100 }
            Toggle("Alternate forward and backward", isOn: $style.alternatesDirection)
            Toggle("Turn around inside clips", isOn: $style.boomerang)
            Toggle("New speed ramp on every beat", isOn: $style.rampsEachBeat)
            Menu("Speed curves: \(style.speedProfiles.count)") {
                ForEach(PresetLibrary.velocity.filter { $0.name.hasSuffix("middle, strong") }) { v in Button(v.name) { style.speedProfiles.append(v.profile) } }
                Button("Remove all", role: .destructive) { style.speedProfiles = [] }
            }
        }
    }

    @ViewBuilder private var transitions: some View {
        Section {
            ForEach(style.transitions.keys.sorted(), id: \.self) { k in
                row(TransitionKind(rawValue: k)?.title ?? k, "%", 0...100, (style.transitions[k] ?? 0) * 100) { style.transitions[k] = $0 / 100 }
            }.onDelete { i in let keys = style.transitions.keys.sorted(); i.forEach { style.transitions[keys[$0]] = nil } }
            Menu("Add transition") { ForEach(TransitionKind.allCases.filter { style.transitions[$0.rawValue] == nil }, id: \.self) { k in Button(k.title) { style.transitions[k.rawValue] = 0.25 } } }
            row("Length", " s", 0.05...2, style.transitionLength) { style.transitionLength = $0 }
            row("Strength", "%", 10...250, style.transitionStrength * 100) { style.transitionStrength = $0 / 100 }
        } header: { Text("Transitions") } footer: { Text("Shares are compared with each other; they don't have to add up to 100.") }
    }

    @ViewBuilder private var beats: some View {
        Section("On the beat") {
            ForEach(style.beatHits.indices, id: \.self) { i in
                beat(i)
            }.onDelete { style.beatHits.remove(atOffsets: $0) }
            Button("Add beat movement") { style.beatHits.append(EditStyle.BeatHit(.zoom)) }
        }
    }

    @ViewBuilder private var effectLists: some View {
        effects("Effects on clips", $style.effects, frequency: true)
        effects("Look over everything", $style.look, frequency: false)
    }

    @ViewBuilder private var atmosphere: some View {
        Section("Atmosphere") {
            ForEach(style.overlays.indices, id: \.self) { i in row(style.overlays[i].particles, "%", 0...100, style.overlays[i].opacity * 100) { style.overlays[i].opacity = $0 / 100 } }.onDelete { style.overlays.remove(atOffsets: $0) }
            Menu("Add particles") { ForEach(ParticleSpec.presets, id: \.preset) { p in Button(p.preset) { style.overlays.append(.init(p.preset, 0.5)) } } }
            row("Cinema bars", "%", 0...20, style.letterbox * 100) { style.letterbox = $0 / 100 }
            row("Fade in", " s", 0...3, style.fadeIn) { style.fadeIn = $0 }
            row("Fade out", " s", 0...4, style.fadeOut) { style.fadeOut = $0 }
        }
    }

    @ViewBuilder private var framing: some View {
        Section("Movement and framing") {
            row("Slant", "°", -30...30, style.skew) { style.skew = $0 }
            row("Motion blur shutter", "°", 0...720, style.shutterAngle) { style.shutterAngle = $0 }
            Toggle("Keep the subject in frame", isOn: $style.framing.centersSubject); Toggle("Zoom towards the subject", isOn: $style.framing.zoomsToSubject)
            Picker("Slow motion", selection: $style.interpolation) { ForEach(FrameInterpolationMode.allCases, id: \.self) { Text($0.title).tag($0) } }
            if !style.motions.isEmpty { LabeledContent("Clip movements", value: "\(style.motions.count)"); Button("Remove clip movements", role: .destructive) { style.motions = [] } }
        }
    }

    @ViewBuilder private func beat(_ i: Int) -> some View {
        // Deleting a row can redraw it once more with its old index.
        if style.beatHits.indices.contains(i) {
            let h = style.beatHits[i]
            DisclosureGroup("\(Self.name(h.move)), \(h.every == 1 ? "every beat" : "every \(h.every) beats")") {
                Picker("Move", selection: $style.beatHits[i].move) { ForEach(EditStyle.BeatHit.Move.allCases, id: \.self) { Text(Self.name($0)).tag($0) } }
                row("Amount", "%", 0...300, h.amount * 100) { style.beatHits[i].amount = $0 / 100 }
                Stepper("Every \(h.every) beat\(h.every == 1 ? "" : "s")", value: $style.beatHits[i].every, in: 1...16)
                row("Settles in", " s", 0.05...2, h.decay) { style.beatHits[i].decay = $0 }
                Toggle("Alternate direction", isOn: $style.beatHits[i].alternate)
            }
        }
    }

    private var average: Double { style.clipLengths.reduce(0, +) / Double(max(1, style.clipLengths.count)) }
    private static func name(_ m: EditStyle.BeatHit.Move) -> String {
        switch m { case .slideX: "Slide sideways"; case .slideY: "Slide up and down"; case .rgb: "RGB split"; case .zoomBlur: "Zoom blur"; default: m.rawValue.capitalized }
    }

    private func row(_ t: String, _ unit: String, _ r: ClosedRange<Double>, _ v: Double, _ set: @escaping (Double) -> Void) -> some View {
        ValueRow(title: t, unit: unit, value: v, range: r, onBegin: {}, onChange: { set(min(max($0, r.lowerBound), r.upperBound)) }, onEnd: {})
    }

    private func effects(_ title: String, _ list: Binding<[EditStyle.EffectHabit]>, frequency: Bool) -> some View {
        Section(title) {
            ForEach(list.wrappedValue.indices, id: \.self) { i in
                let e = list.wrappedValue[i], d = EffectCatalog[e.type]
                DisclosureGroup(d?.title ?? "Motion blur") {
                    if frequency { row("Share of clips", "%", 0...100, e.frequency * 100) { list.wrappedValue[i].frequency = $0 / 100 } }
                    ForEach(d?.parameters ?? []) { p in row(p.title, p.isLength ? " px" : "", p.range, e.parameters[p.id] ?? p.defaultValue) { list.wrappedValue[i].parameters[p.id] = $0 } }
                }
            }.onDelete { list.wrappedValue.remove(atOffsets: $0) }
            Menu("Add effect") {
                ForEach(EffectCatalog.categories, id: \.self) { c in
                    Menu(c) { ForEach(EffectCatalog.all.filter { $0.category == c && $0.needs != .lut && !$0.isTransition }) { d in Button(d.title) { list.wrappedValue.append(.init(type: d.id, parameters: [:])) } } }
                }
            }
        }
    }
}
