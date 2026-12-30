import SwiftUI
import ZMFCore

/// Clips, music, a style, one button. The result is an ordinary, fully editable timeline.
struct AutoEditorView: View {
    @Bindable var session: ProjectSession
    @Environment(AppModel.self) private var model
    @State private var styleID = EditStyle.coreStyles[0].id
    @State private var family = Family.core
    @State private var skipped: Set<UUID> = []
    @State private var musicID: UUID?
    @State private var pickedMusic = false
    @State private var o = AutoEditOptions()
    @State private var aspect = Aspect.vertical
    @State private var ownLength = false
    @State private var length = 15.0
    @State private var replacing = false
    @State private var typography = false

    private enum Family: String, CaseIterable { case core = "Core", exclusive = "ZMF Exclusive", mine = "Mine" }
    enum Aspect: String, CaseIterable {
        case vertical = "9:16", landscape = "16:9", square = "1:1", portrait = "4:5", photo = "3:2", wide = "21:9", card = "5:3", project = "Same as project"
        var size: (Int, Int)? {
            switch self {
            case .vertical: (1080, 1920); case .landscape: (1920, 1080); case .square: (1080, 1080); case .portrait: (1080, 1350)
            case .photo: (1620, 1080); case .wide: (2520, 1080); case .card: (1800, 1080); case .project: nil
            }
        }
    }

    private var pool: [EditStyle] { switch family { case .core: EditStyle.coreStyles; case .exclusive: EditStyle.exclusiveStyles; case .mine: model.styles } }
    private var style: EditStyle? { (EditStyle.builtIn + model.styles).first { $0.id == styleID } }
    private var clips: [MediaAsset] { session.footage.filter { !skipped.contains($0.id) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                media; styles; settings
                if !session.autoNotes.isEmpty { notes }
            }.padding()
        }
        .safeAreaInset(edge: .bottom) {
            Button { session.comp.layers.isEmpty ? make() : (replacing = true) } label: { Text("MAKE THE EDIT").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }
                .buttonStyle(.borderedProminent).disabled(clips.isEmpty || style == nil).padding().background(.ultraThinMaterial).accessibilityIdentifier("makeEdit")
        }
        .background(Theme.background).navigationTitle("AI Auto Editor").navigationBarTitleDisplayMode(.inline)
        .toolbar { NavigationLink(value: Workspace.motion) { Text("Timeline") }.accessibilityIdentifier("openTimeline") }
        .sessionChrome(session)
        .confirmationDialog("Replace the current timeline?", isPresented: $replacing, titleVisibility: .visible) { Button("Make a new edit") { make() } } message: { Text("The layers on the timeline are replaced. Undo brings them back.") }
        .onAppear { if !pickedMusic { musicID = session.music.first?.id } }
        .onChange(of: session.music.map(\.id)) { _, m in if !pickedMusic || musicID.map({ !m.contains($0) }) == true { musicID = m.first } }
        .sheet(isPresented: $typography) { TypographyBrowser { o.titleStyle = $0.name } }
    }

    private func make() {
        guard let style else { return }
        o.duration = ownLength ? length : nil
        let s = aspect.size ?? (session.comp.width, session.comp.height)
        o.width = s.0; o.height = s.1
        session.autoEdit(style, footage: clips, music: session.project.asset(musicID), options: o) { model.path.append(.motion) }
    }

    private var media: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Clips and music").font(.headline)
            MediaImportButtons(onError: { session.error = $0 }) { session.importFiles($0, addToTimeline: false) }
            ForEach(session.footage) { a in
                Button { if skipped.remove(a.id) == nil { skipped.insert(a.id) } } label: {
                    HStack {
                        Image(systemName: skipped.contains(a.id) ? "circle" : "checkmark.circle.fill").foregroundStyle(skipped.contains(a.id) ? .secondary : Theme.accent)
                        Text(a.name).font(.subheadline).lineLimit(1); Spacer()
                        Text(a.kind == .image ? "Photo" : timecode(a.duration)).font(.caption).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("media-\(a.name)")
            }
            MenuRow("Music", selection: Binding(get: { musicID }, set: { musicID = $0; pickedMusic = true })) { Text("None").tag(UUID?.none); ForEach(session.music) { Text($0.name).tag(Optional($0.id)) } }
            if clips.isEmpty { Text("Add at least one video or photo. With music, cuts land on its beats.").font(.footnote).foregroundStyle(.secondary) }
        }.card()
    }

    private var styles: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Style").font(.headline)
            Picker("Style family", selection: $family) { ForEach(Family.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            if pool.isEmpty { Text("Save styles in the Style Workshop to use them here.").font(.footnote).foregroundStyle(.secondary) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(pool) { s in
                    Button { styleID = s.id; model.tap() } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(s.notes).font(.caption2).foregroundStyle(.secondary).lineLimit(3, reservesSpace: true).multilineTextAlignment(.leading)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10))
                            .overlay { if s.id == styleID { RoundedRectangle(cornerRadius: 10).stroke(Theme.accent, lineWidth: 2) } }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("style-\(s.name)").accessibilityAddTraits(s.id == styleID ? .isSelected : [])
                }
            }
        }.card()
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Settings").font(.headline)
            MenuRow("Shape", selection: $aspect) { ForEach(Aspect.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            Toggle("Choose the length", isOn: $ownLength).font(.subheadline)
            if ownLength { slider("Length", $length, 3...120, unit: " s") }
            percent("Style intensity", \.intensity)
            percent("Shake", \.shake); percent("Glow", \.glow); percent("Velocity", \.velocity)
            DisclosureGroup("More settings") { more.font(.subheadline).padding(.top, 8) }.font(.subheadline)
        }.card()
    }

    private var more: some View {
        VStack(spacing: 10) {
            percent("Transition frequency", \.transitionFrequency)
            percent("Beat sensitivity", \.beatSensitivity, 0...100)
            percent("Motion blur", \.motionBlur)
            percent("Colour treatment", \.color)
            percent("Clip length", \.clipLength, 30...300)
            Toggle("Follow faces and subjects", isOn: $o.tracksSubject)
            Toggle("Even out clip brightness", isOn: $o.matchesBrightness)
            quality
            song
            variation
        }
    }

    @ViewBuilder private var quality: some View {
        MenuRow("Slow-motion quality", selection: $o.quality) { ForEach(AutoEditOptions.Quality.allCases, id: \.self) { Text($0.title).tag($0) } }
        Text(o.quality.note).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        MenuRow("Frame rate", selection: $o.frameRate) {
            Text("From the style").tag(Double?.none)
            ForEach([24.0, 25.0, 30.0, 48.0, 50.0, 60.0], id: \.self) { Text("\(Int($0)) fps").tag(Optional($0)) }
        }
    }

    @ViewBuilder private var song: some View {
        if let m = session.project.asset(musicID), m.duration > 5 {
            Toggle("Pick the best part of the song", isOn: Binding(get: { o.musicStart == nil }, set: { o.musicStart = $0 ? nil : 0 }))
            if let s = o.musicStart { slider("Song starts at", Binding(get: { s }, set: { o.musicStart = $0 }), 0...max(1, m.duration - 3), unit: " s") }
        }
        TextField("Opening title (optional)", text: $o.title).textFieldStyle(.roundedBorder)
        if !o.title.isEmpty { Button("Title look: \(o.titleStyle)") { typography = true }.frame(maxWidth: .infinity, alignment: .leading) }
    }

    @ViewBuilder private var variation: some View {
        HStack {
            Text("Variation \(o.seed)"); Spacer()
            Button { o.seed = o.seed % 9999 + 1 } label: { Label("New variation", systemImage: "dice") }.buttonStyle(.bordered)
        }
        Text("The same clips, settings and variation always give the same edit.").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("About the last edit").font(.headline)
            ForEach(session.autoNotes, id: \.self) { Text("• " + $0).font(.footnote).foregroundStyle(.secondary) }
        }.card()
    }

    private func percent(_ t: String, _ k: WritableKeyPath<AutoEditOptions, Double>, _ r: ClosedRange<Double> = 0...200) -> some View {
        ValueRow(title: t, unit: "%", value: o[keyPath: k] * 100, range: r, onBegin: {}, onChange: { o[keyPath: k] = min(max($0, r.lowerBound), r.upperBound) / 100 }, onEnd: {})
    }
    private func slider(_ t: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, unit: String) -> some View {
        ValueRow(title: t, unit: unit, value: v.wrappedValue, range: r, onBegin: {}, onChange: { v.wrappedValue = min(max($0, r.lowerBound), r.upperBound) }, onEnd: {})
    }
}
