import AVKit
import SwiftUI
import ZMFCore

/// The seven-step path from a reference video to an editable recreation.
struct ReferenceWorkflowView: View {
    @Bindable var session: ProjectSession
    @Environment(AppModel.self) private var model
    @State private var mode = ReconstructionMode.oneToOne
    @State private var options = ReconstructionOptions()
    @State private var audioID: UUID?
    @State private var pickedAudio = false
    @State private var prompt = ""
    @State private var chosenStyles: Set<UUID> = []
    @State private var link = ""
    @State private var naming = false
    @State private var styleName = ""
    @State private var aspect = AutoEditorView.Aspect.project
    @State private var importingDNA = false

    private var reference: MediaAsset? { session.project.asset(session.project.referenceAssetID) }
    private var blueprint: ReferenceBlueprint? { session.project.blueprint }
    private var needsReference: Bool { mode == .oneToOne || mode == .improved }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                step(1, "Import reference", done: reference != nil) { importStep }
                step(2, "Analyze reference", done: blueprint != nil) { analyzeStep }
                if let b = blueprint { step(3, "EditDNA", done: true) { BlueprintSummary(blueprint: b, saveStyle: { styleName = ""; naming = true }) } }
                step(4, "Import your media", done: !session.footage.isEmpty) { mediaStep }
                if let b = blueprint, needsReference, !session.footage.isEmpty { step(5, "Match clips", done: !session.assignments.isEmpty) { matchStep(b) } }
                step(6, "Reconstruct", done: session.comp.layers.contains { $0.referenceShot != nil }) { reconstructStep }
                if blueprint != nil, !session.comp.layers.isEmpty { step(7, "Compare and refine", done: session.matchReport != nil) { compareStep } }
            }.padding()
        }
        .background(Theme.background).navigationTitle("ZMF EditDNA").navigationBarTitleDisplayMode(.inline)
        .toolbar { NavigationLink(value: Workspace.motion) { Text("Timeline") }.accessibilityIdentifier("openTimeline") }
        .sessionChrome(session)
        .fileImporter(isPresented: $importingDNA, allowedContentTypes: [.zmfdna, .json]) { if case .success(let u) = $0 { session.importDNA(u) } }
        .onAppear { pickSoundtrack() }
        .onChange(of: session.project.assets.count) { _, _ in pickSoundtrack() }
        .alert("Save editing style", isPresented: $naming) {
            TextField("Name", text: $styleName)
            Button("Save") { if let b = blueprint { model.save(EditStyle(from: b, name: styleName.isEmpty ? session.project.name : styleName, category: "Fan edits")) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Stores timing, motion, effects and colour settings. No video is copied.") }
    }

    /// The edit's current music, else imported music, else the reference's own sound, until something is chosen by hand.
    private func pickSoundtrack() {
        guard !pickedAudio || audioID.map({ session.project.asset($0) == nil }) == true else { return }
        audioID = session.comp.layers.first { $0.name == "Music" }?.content.assetID ?? session.music.first?.id ?? (reference?.hasAudio == true ? reference?.id : nil)
    }

    private func step<C: View>(_ n: Int, _ title: String, done: Bool, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: done ? "checkmark.circle.fill" : "\(n).circle").foregroundStyle(done ? .green : Theme.accent).font(.title3)
                Text(title).font(.headline)
            }
            c()
        }.card().accessibilityElement(children: .contain).accessibilityIdentifier("step\(n)")
    }

    @ViewBuilder private var importStep: some View {
        if let r = reference {
            ReferencePlayer(url: ProjectArchive.mediaURL(r, in: session.package)).id(r.id).frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 10))
            Text("\(r.name) · \(r.width)×\(r.height) · \(r.frameRate.formatted(.number.precision(.fractionLength(0...2)))) fps · \(timecode(r.duration))").font(.caption).foregroundStyle(.secondary)
        }
        MediaImportButtons(multiple: false, types: [.movie], onError: { session.error = $0 }) { if let u = $0.first { session.setReference(u) } }
        HStack {
            TextField("Or a direct video link (https)", text: $link).textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Get") {
                guard let u = URL(string: link.trimmingCharacters(in: .whitespaces)) else { session.error = "That isn't a valid link."; return }
                Task { do { session.setReference(try await ProjectStore.download(u)); link = "" } catch { session.error = error.localizedDescription } }
            }.disabled(link.isEmpty)
        }
        Text("Only use videos you have the right to download.").font(.caption2).foregroundStyle(.secondary)
    }

    @ViewBuilder private var analyzeStep: some View {
        Text("Reads every frame and the soundtrack on this device. Nothing is uploaded.").font(.footnote).foregroundStyle(.secondary)
        Button(blueprint == nil ? "Analyze" : "Analyze again") { session.analyzeReference() }.buttonStyle(.borderedProminent).disabled(reference == nil).accessibilityIdentifier("analyze")
        Button("Or open an EditDNA file") { importingDNA = true }.font(.footnote)
    }

    @ViewBuilder private var mediaStep: some View {
        MediaImportButtons(onError: { session.error = $0 }) { session.importFiles($0, addToTimeline: false) }
        ForEach(session.project.assets.filter { $0.id != session.project.referenceAssetID }) { a in
            HStack {
                Image(systemName: a.kind.icon).foregroundStyle(Theme.accent)
                Text(a.name).font(.subheadline).lineLimit(1).accessibilityIdentifier("media-\(a.name)"); Spacer()
                Text(a.kind == .image ? "Photo" : a.kind == .model ? "3D model" : timecode(a.duration)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func matchStep(_ b: ReferenceBlueprint) -> some View {
        Text("Compares brightness, colour, movement, subject position and faces.").font(.footnote).foregroundStyle(.secondary)
        Button(session.assignments.isEmpty ? "Match automatically" : "Match again") { session.matchMedia() }.buttonStyle(.borderedProminent).accessibilityIdentifier("match")
        if !session.assignments.isEmpty {
            LazyVStack(spacing: 6) {
                ForEach(b.shots.indices, id: \.self) { i in
                    let a = session.assignments.first { $0.shot == i }
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Clip \(i + 1)").font(.subheadline)
                            Text("\((Double(b.shots[i].length) / b.frameRate).formatted(.number.precision(.fractionLength(2)))) s").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let m = a?.match { Text("\(Int(m * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        Menu(session.project.asset(a?.assetID)?.name ?? "Choose") { ForEach(session.footage) { f in Button(f.name) { session.assign(f, to: i) } } }.lineLimit(1)
                    }
                }
            }
        }
    }

    @ViewBuilder private var reconstructStep: some View {
        MenuRow("Mode", selection: $mode) { ForEach(ReconstructionMode.allCases, id: \.self) { Text($0.title).tag($0) } }.accessibilityIdentifier("mode")
        Text(mode.summary).font(.footnote).foregroundStyle(.secondary)
        if mode == .original { TextField("Describe the edit, e.g. cinematic silver-blue velocity edit with dramatic zooms", text: $prompt, axis: .vertical).textFieldStyle(.roundedBorder) }
        if mode == .hybrid || (mode == .style && blueprint == nil) {
            if model.styles.isEmpty { Text("Save styles from references first.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(model.styles) { s in Toggle(s.name, isOn: Binding(get: { chosenStyles.contains(s.id) }, set: { if $0 { chosenStyles.insert(s.id) } else { chosenStyles.remove(s.id) } })) }
        }
        MenuRow("Soundtrack", selection: Binding(get: { audioID }, set: { audioID = $0; pickedAudio = true })) {
            Text("None").tag(UUID?.none)
            if let r = reference, r.hasAudio { Text("Reference audio").tag(Optional(r.id)) }
            ForEach(session.music) { Text($0.name).tag(Optional($0.id)) }
        }
        DisclosureGroup("Options") {
            MenuRow("Shape", selection: $aspect) { ForEach(AutoEditorView.Aspect.allCases, id: \.self) { Text($0 == .project ? "Same as reference" : $0.rawValue).tag($0) } }
            Toggle("Match colour", isOn: $options.matchColor); Toggle("Match speed ramps", isOn: $options.matchSpeed)
            Toggle("Add detected text", isOn: $options.includeText); Toggle("Add letterbox bars", isOn: $options.includeLetterbox)
            MenuRow("Slow motion", selection: $options.interpolation) { ForEach(FrameInterpolationMode.allCases, id: \.self) { Text($0.title).tag($0) } }
            ValueRow(title: "Minimum confidence", unit: "%", value: options.minimumConfidence * 100, range: 0...90, onBegin: {}, onChange: { options.minimumConfidence = min(max($0 / 100, 0), 1) }, onEnd: {})
        }.font(.subheadline)
        Button("Build edit") {
            var o = options
            o.width = aspect.size?.0; o.height = aspect.size?.1
            session.reconstruct(mode: mode, options: o, audioAsset: audioID, styles: model.styles.filter { chosenStyles.contains($0.id) }, prompt: prompt)
        }.buttonStyle(.borderedProminent).disabled((needsReference && blueprint == nil) || (mode == .original && prompt.isEmpty)).accessibilityIdentifier("build")
        Text("Creates ordinary layers, keyframes and effects. Clips you marked to keep, text and voiceovers you added stay as they are.").font(.caption2).foregroundStyle(.secondary)
    }

    @ViewBuilder private var compareStep: some View {
        NavigationLink { CompareView(session: session) } label: { Label("Compare side by side", systemImage: "rectangle.split.2x1").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
        Button("Measure match") { session.measureMatch() }.buttonStyle(.borderedProminent).accessibilityIdentifier("measure")
        if let r = session.matchReport { MatchReportView(report: r) }
    }
}

struct BlueprintSummary: View {
    let blueprint: ReferenceBlueprint, saveStyle: () -> Void
    @State private var showShots = false
    @State private var phrase: Phrase?
    private var file: URL? { (try? Exchange.encode(dna: blueprint)).flatMap { ProjectSession.share("Edit.zmfdna", $0) } }
    var body: some View {
        let b = blueprint
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            row("Video", "\(b.width)×\(b.height), \(b.frameRate.formatted(.number.precision(.fractionLength(0...2)))) fps, \(timecode(b.duration))")
            row("Clips", "\(b.shots.count)")
            row("Transitions", Dictionary(grouping: b.transitions, by: \.kind).sorted { $0.value.count > $1.value.count }.map { "\($0.value.count) \($0.key.title.lowercased())" }.joined(separator: ", ").nonEmpty ?? "None")
            row("Tempo", b.audio.map { $0.bpm > 0 ? "\(Int($0.bpm.rounded())) BPM (\(Int($0.bpmConfidence * 100))% confidence), \($0.drops.count) drop(s)" : "No steady beat" } ?? "No audio")
            if let p = phrase { row("Beat pattern", "\(p.steps.count) steps that repeat every \(Int(p.beats)) beats. “Save as style” keeps them.") }
            row("Text", b.texts.isEmpty ? "None found" : "\(b.texts.count) item(s)")
        }.font(.subheadline).task(id: b) { phrase = Phrase(learnedFrom: b) }
        HStack(spacing: 4) { ForEach(Array(b.color.palette.enumerated()), id: \.offset) { _, c in RoundedRectangle(cornerRadius: 4).fill(Color(red: c.r, green: c.g, blue: c.b)).frame(height: 22) } }.accessibilityLabel("Color palette")
        DisclosureGroup("Clip details", isExpanded: $showShots) {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(b.shots.indices, id: \.self) { i in
                    let s = b.shots[i]
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Clip \(i + 1) · f\(s.startFrame)–\(s.endFrame)").font(.subheadline.weight(.medium))
                        Text(describe(s)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        DisclosureGroup("What can't be known") { ForEach(b.limitations, id: \.self) { Text("• " + $0).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) } }
        HStack {
            Button("Save as style", action: saveStyle).buttonStyle(.bordered)
            if let file { ShareLink("Share EditDNA", item: file).buttonStyle(.bordered) }
        }
    }
    private func row(_ a: String, _ b: String) -> some View { GridRow { Text(a).foregroundStyle(.secondary); Text(b) } }
    private func describe(_ s: ReferenceBlueprint.Shot) -> String {
        var o: [String] = []
        if s.motion.isStatic { o.append("no frame movement") } else {
            let z = s.motion.rawScale.last ?? 1
            if abs(z - 1) > 0.03 { o.append("zoom \(z > 1 ? "in" : "out") \(Int(abs(z - 1) * 100))%") }
            o.append("motion \(Int(s.motion.confidence * 100))% confidence")
        }
        if let v = s.speed { o.append("speed ramp \(Int(v.confidence * 100))%") }
        if !s.freezes.isEmpty { o.append("\(s.freezes.count) freeze(s)") }
        o += s.effects.map { "\(EffectCatalog[$0.type]?.title ?? "Motion blur") \(Int($0.confidence * 100))%" }
        return o.joined(separator: " · ")
    }
}
private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

struct MatchReportView: View {
    let report: MatchReport
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let o = report.overall { HStack(alignment: .firstTextBaseline) { Text("\(Int((o * 100).rounded()))%").font(.largeTitle.bold()); Text("measured match").foregroundStyle(.secondary) } }
            ForEach(report.items) { i in
                VStack(alignment: .leading, spacing: 3) {
                    HStack { Text(i.title).font(.subheadline); Spacer(); Text(i.score.map { "\(Int(($0 * 100).rounded()))%" } ?? "Not measurable").font(.subheadline.monospacedDigit()).foregroundStyle(i.score == nil ? .secondary : .primary) }
                    if let s = i.score { ProgressView(value: s) }
                    Text(i.detail + (i.score != nil ? " · detection confidence \(Int(i.confidence * 100))%" : "")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Different people and places don't lower the score. Colour and timing do.").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct CompareView: View {
    @Bindable var session: ProjectSession
    enum Mode: String, CaseIterable { case sideBySide = "Side by side", difference = "Difference" }
    @State private var mode = Mode.sideBySide
    @State private var reference: RenderedFrame?
    @State private var refPlayerTask: Task<Void, Never>?
    @State private var shown: RenderedFrame?

    /// The reference as a one-layer project, so both sides share one renderer and clock.
    private var refProject: Project? {
        guard let a = session.project.asset(session.project.referenceAssetID) else { return nil }
        var c = Composition(name: "Reference", width: a.width / 2 * 2, height: a.height / 2 * 2, frameRate: session.comp.frameRate, durationFrames: session.comp.durationFrames)
        c.layers = [Layer(name: "Reference", content: .video(assetID: a.id), durationFrames: c.durationFrames)]
        var p = Project(name: "Reference", composition: c); p.assets = [a]
        return p
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).padding(10)
            if mode == .sideBySide {
                HStack(spacing: 2) { side("Reference", reference); side("Yours", session.image) }
            } else {
                MetalPreview(frame: shown, gpu: session.renderer.gpu)
                Text("Blue is close, red is far. Different footage always shows some difference.").font(.caption).foregroundStyle(.secondary).padding(6)
            }
            TransportBar(session: session)
            Slider(value: Binding(get: { Double(session.playhead) }, set: { session.seek(Int($0)) }), in: 0...Double(max(1, session.comp.durationFrames - 1))).padding().accessibilityLabel("Position")
        }
        .background(Theme.background).navigationTitle("Compare").navigationBarTitleDisplayMode(.inline)
        .onChange(of: session.image?.frame, initial: true) { _, _ in update() }.onChange(of: mode) { _, _ in update() }
        .onDisappear { session.pause() }
    }
    private func side(_ t: String, _ f: RenderedFrame?) -> some View {
        VStack(spacing: 4) { Text(t).font(.caption).foregroundStyle(.secondary); MetalPreview(frame: f, gpu: session.renderer.gpu) }
    }
    private func update() {
        guard refPlayerTask == nil, let p = refProject else { return }
        refPlayerTask = Task {
            let f = session.playhead, mine = session.image
            if let r = try? await session.renderer.render(p, p.main, frame: Double(f), settings: RenderSettings(scale: min(1, 720 / Double(max(p.main.width, p.main.height))), flow: .off)) {
                reference = r
                if mode == .difference, let mine { shown = try? await session.renderer.difference(r, mine) }
            }
            refPlayerTask = nil
            if session.playhead != f { update() }
        }
    }
}

/// Keeps one player alive across redraws.
private struct ReferencePlayer: View {
    let url: URL
    @State private var player: AVPlayer?
    var body: some View {
        VideoPlayer(player: player).onAppear { if player == nil { player = AVPlayer(url: url) } }.onDisappear { player?.pause() }
    }
}
