import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

struct ExportView: View {
    let session: ProjectSession
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var s = ExportSettings()
    @State private var custom = false
    @State private var mbps = 20.0
    @State private var unsupported: Set<ExportSettings.Format> = []

    var body: some View {
        let (w, h) = ExportEngine.size(session.comp, s)
        NavigationStack {
            Form {
                Section("Presets") {
                    ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(ExportSettings.presets) { p in Button(p.id) { s = p.settings; custom = false }.buttonStyle(.bordered) } } }
                }
                Section {
                    Picker("Format", selection: $s.format) { ForEach(ExportSettings.Format.allCases, id: \.self) { f in Text(f.title + (unsupported.contains(f) ? " (not supported here)" : "")).tag(f) } }
                    if s.format.allowsMP4 { Picker("File", selection: $s.mp4) { Text("MP4").tag(true); Text("MOV").tag(false) } }
                    if !s.format.isAudioOnly {
                        Picker("Resolution", selection: $s.shortSide) { ForEach([720, 1080, 1440, 2160], id: \.self) { Text($0 == 2160 ? "4K" : String($0) + "p").tag($0) } }
                        Picker("Frame rate", selection: $s.frameRate) { ForEach(Array(Set([24, 25, 30, 50, 60, 120, session.comp.frameRate])).sorted(), id: \.self) { Text("\($0.formatted(.number.precision(.fractionLength(0...2)))) fps").tag($0) } }
                        LabeledContent("Output", value: "\(w) × \(h)")
                    }
                    if s.format.hasAlpha { Toggle("Transparent background", isOn: $s.transparent) }
                    if s.format.allowsMP4 {
                        Toggle("Custom bitrate", isOn: $custom)
                        if custom { ValueRow(title: "Bitrate", unit: " Mbps", value: mbps, range: 2...150, onBegin: {}, onChange: { mbps = min(max($0, 0.5), 400) }, onEnd: {}) } else { LabeledContent("Bitrate", value: "\(s.bitrate(w, h) / 1_000_000) Mbps") }
                    }
                } footer: { Text("No watermark and no length limit. Keep the app open while exporting: iOS allows only a short time in the background.") }
            }
            .navigationTitle("Export").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Export") {
                        var o = s; o.megabitsPerSecond = custom ? mbps : nil
                        do { try model.queue.add(session.project, package: session.package, settings: o); dismiss(); model.path = [.queue] } catch { session.error = error.localizedDescription }
                    }.disabled(unsupported.contains(s.format)).accessibilityIdentifier("startExport")
                }
            }
            .onAppear { s.frameRate = session.comp.frameRate }
            .task(id: "\(w)x\(h)") {
                unsupported = await Task.detached { Set(ExportSettings.Format.allCases.filter { !ExportEngine.isSupported($0, width: w, height: h) }) }.value
            }
        }
    }
}

struct RenderQueueView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollView { LazyVStack(spacing: 10) { ForEach(model.queue.jobs.reversed()) { JobRow(job: $0) } }.padding() }
            .overlay { if model.queue.jobs.isEmpty { ContentUnavailableView("Nothing to render", systemImage: "film.stack", description: Text("Exports appear here. Finished files are also in the Files app under Motion Studio > Exports.")) } }
            .background(Theme.background).navigationTitle("Render Queue")
    }
}

private struct JobRow: View {
    @Environment(AppModel.self) private var model
    let job: RenderQueue.Job
    @State private var saved: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(job.output.lastPathComponent).font(.headline).lineLimit(1)
            Text("\(job.settings.format.title)\(job.settings.format.isAudioOnly ? "" : " · \(job.settings.shortSide)p · \(job.settings.frameRate.formatted(.number.precision(.fractionLength(0...2)))) fps")").font(.caption).foregroundStyle(.secondary)
            switch job.state {
            case .waiting: HStack { Text("Waiting"); Spacer(); Button("Cancel") { model.queue.cancel(job) } }
            case .rendering:
                ProgressView(value: job.progress)
                HStack { Text("\(Int(job.progress * 100))%").monospacedDigit(); if let r = job.remaining { Text("about \(timecode(r).dropLast(3)) left").foregroundStyle(.secondary) }; Spacer(); Button("Cancel") { model.queue.cancel(job) } }.font(.subheadline)
            case .finished:
                HStack {
                    Label("Finished", systemImage: "checkmark.circle.fill").foregroundStyle(.green).accessibilityIdentifier("exportFinished")
                    Spacer()
                    if ["mp4", "mov"].contains(job.output.pathExtension) {
                        Button("Save to Photos") { Task { saved = await PhotoSaver.save(job.output) } }.buttonStyle(.bordered)
                    }
                    ShareLink(item: job.output) { Image(systemName: "square.and.arrow.up") }
                }
                if let saved { Text(saved).font(.caption).foregroundStyle(.secondary) }
            case .cancelled: HStack { Text("Cancelled").foregroundStyle(.secondary); Spacer(); Button("Retry") { model.queue.retry(job) }; Button("Remove") { model.queue.remove(job) } }
            case .failed(let m):
                Text(m).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("exportFailed")
                HStack { Button("Retry") { model.queue.retry(job) }; Spacer(); Button("Remove") { model.queue.remove(job) } }
            }
        }.card()
    }
}
struct EffectsLibraryView: View {
    let bySuite: Bool
    @Environment(AppModel.self) private var model
    @State private var search = ""
    /// Named suites from the roadmap that have no working code yet.
    private let planned = [("Dimension 3D", "0.4.0"), ("Particle Universe", "0.4.0"), ("Particle Forms", "0.4.0"), ("PlanarTrack AI", "0.3.0"), ("Morph Studio", "0.2.0"), ("Energy Saber", "0.2.0"), ("VoiceSync AI", "0.5.0")]

    var body: some View {
        let items = EffectCatalog.all.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
        List {
            ForEach(Array(Set(items.map { bySuite ? $0.suite : $0.category })).sorted(), id: \.self) { g in
                Section(g) {
                    ForEach(items.filter { (bySuite ? $0.suite : $0.category) == g }) { d in
                        HStack {
                            VStack(alignment: .leading) { Text(d.title); Text(d.parameters.map(\.title).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                            Spacer()
                            if let s = model.session, let l = s.selected { Button("Apply") { s.editLayer(l.id, "Add \(d.title)") { $0.effects.append(d.make()) }; model.path = [.motion] }.buttonStyle(.bordered) }
                        }
                    }
                }
            }
            if bySuite {
                Section("MotionFlow Pro") { Text("Optical-flow slow motion with frame blending as a fallback. Turn it on per clip under Properties > Timing > Slow motion.").font(.footnote) }
                Section("Not available yet") { ForEach(planned, id: \.0) { LabeledContent($0.0, value: "Planned \($0.1)").foregroundStyle(.secondary) } }
            }
        }.searchable(text: $search).scrollContentBackground(.hidden).background(Theme.background).navigationTitle(bySuite ? "Plugin Library" : "Effects Library")
    }
}

struct PresetLibraryView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        List {
            Section("Built in") { ForEach(EffectPreset.builtIn) { row($0) } }
            Section("Mine") {
                ForEach(model.presets) { row($0) }.onDelete { i in i.map { model.presets[$0] }.forEach(model.deletePreset) }
                if model.presets.isEmpty { Text("In the Effects panel, choose Presets > Save these effects as a preset.").font(.footnote).foregroundStyle(.secondary) }
            }
            Section("Curves") { ForEach(SegmentCurve.presets, id: \.name) { p in HStack { Text(p.name); Spacer(); CurveIcon(curve: p.curve).frame(width: 60, height: 34) } } }
        }.scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Preset Library")
    }
    private func row(_ p: EffectPreset) -> some View {
        HStack {
            VStack(alignment: .leading) { Text(p.name); Text(p.effects.compactMap { EffectCatalog[$0.type]?.title }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            if let s = model.session { Button("Add") { s.edit("Add \(p.name)") { pr in
                var l = Layer(name: p.name, content: .adjustment, durationFrames: pr.main.durationFrames)
                l.effects = p.effects.map { var e = $0; e.id = UUID(); return e }
                pr.main.layers.append(l)
            }; model.path = [.motion] }.buttonStyle(.bordered) }
        }
    }
}

struct CurveIcon: View {
    let curve: SegmentCurve
    var body: some View {
        Canvas { ctx, s in
            ctx.stroke(Path { p in for i in 0...40 { let t = Double(i) / 40, q = CGPoint(x: t * s.width, y: s.height * (0.85 - 0.7 * curve.progress(t))); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } } }, with: .color(Theme.accent), lineWidth: 2)
        }.accessibilityHidden(true)
    }
}

struct StyleLibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var prompting = false
    @State private var importing = false
    @State private var prompt = ""
    @State private var editing: EditStyle?
    var body: some View {
        List {
            ForEach(model.styles) { s in
                Button { editing = s } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.name).font(.headline)
                        Text("\(s.category) · clips average \((s.clipLengths.reduce(0, +) / Double(max(1, s.clipLengths.count))).formatted(.number.precision(.fractionLength(1)))) s · \(Int(s.beatSync * 100))% on beat").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .swipeActions { Button("Delete", role: .destructive) { model.delete(s) }; ShareLink(item: AppModel.styleURL(s)) { Text("Share") } }
            }
        }
        .overlay { if model.styles.isEmpty { ContentUnavailableView("No styles yet", systemImage: "paintpalette", description: Text("Save one from an analyzed reference, describe one in words, or import a .zmstyle file.")) } }
        .scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Style Library")
        .toolbar { Menu { Button("From a description") { prompt = ""; prompting = true }; Button("Import file") { importing = true } } label: { Image(systemName: "plus") }.accessibilityLabel("Add style") }
        .alert("Describe a style", isPresented: $prompting) {
            TextField("e.g. fast silver-blue velocity edit", text: $prompt)
            Button("Create") { if !prompt.isEmpty { model.save(EditStyle.fromPrompt(prompt, name: String(prompt.prefix(40)))) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Recognized words set clip length, transitions, motion, effects and colour.") }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zmstyle]) { if case .success(let u) = $0 { model.importStyle(u) } }
        .sheet(item: $editing) { StyleEditor(style: $0) }
    }
}

private struct StyleEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var style: EditStyle
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $style.name)
                Picker("Category", selection: $style.category) { ForEach(Array(Set(EditStyle.categories + [style.category])).sorted(), id: \.self) { Text($0) } }
                TextField("Description", text: $style.notes, axis: .vertical)
                ValueRow(title: "Cuts on beat", unit: "%", value: style.beatSync * 100, range: 0...100, onBegin: {}, onChange: { style.beatSync = min(max($0 / 100, 0), 1) }, onEnd: {})
                Section("Transitions") { ForEach(style.transitions.sorted { $0.value > $1.value }, id: \.key) { LabeledContent(TransitionKind(rawValue: $0.key)?.title ?? $0.key, value: "\(Int($0.value * 100))%") } }
                Section("Effects") { ForEach(style.effects, id: \.type) { LabeledContent(EffectCatalog[$0.type]?.title ?? "Motion blur", value: "\(Int($0.frequency * 100))% of clips") } }
            }.navigationTitle("Style").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { model.save(style); dismiss() } } }
        }
    }
}

struct AssetManagerView: View {
    let session: ProjectSession
    @State private var relinking: MediaAsset?
    var body: some View {
        let missing = Set(ProjectArchive.missingMedia(session.project, in: session.package).map(\.id)), used = Set(session.project.compositions.flatMap(\.layers).compactMap(\.content.assetID))
        List {
            Section { MediaImportButtons(onError: { session.error = $0 }) { session.importFiles($0, addToTimeline: false) } }
            ForEach(session.project.assets) { a in
                HStack {
                    Image(systemName: missing.contains(a.id) ? "exclamationmark.triangle.fill" : a.kind == .video ? "film" : a.kind == .image ? "photo" : "music.note").foregroundStyle(missing.contains(a.id) ? .orange : Theme.accent)
                    VStack(alignment: .leading) {
                        Text(a.name).lineLimit(1)
                        Text(missing.contains(a.id) ? "File missing" : [a.kind == .audio ? nil : "\(a.width)×\(a.height)", a.kind == .image ? nil : timecode(a.duration), used.contains(a.id) ? "in use" : a.id == session.project.referenceAssetID ? "reference" : "unused"].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu { Button("Add to timeline") { session.add(a) }.disabled(missing.contains(a.id)); Button("Relink file") { relinking = a } } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36) }.accessibilityLabel("\(a.name) options")
                }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Asset Manager").sessionChrome(session)
        .fileImporter(isPresented: Binding(get: { relinking != nil }, set: { if !$0 { relinking = nil } }), allowedContentTypes: [.movie, .image, .audio]) { [relinking] in
            if case .success(let u) = $0, let a = relinking { session.relink(a, to: u) }
        }
    }
}

struct CompositionsView: View {
    let session: ProjectSession
    var body: some View {
        List(session.project.compositions) { c in
            HStack {
                VStack(alignment: .leading) {
                    Text(c.name + (c.id == session.project.mainCompositionID ? " (open)" : ""))
                    Text("\(c.width)×\(c.height) · \(timecode(c.duration)) · \(c.layers.count) layers").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if c.id != session.project.mainCompositionID {
                    // The open composition is also the one that exports.
                    Button("Open") { session.selection = []; session.edit("Open \(c.name)") { $0.mainCompositionID = c.id } }.buttonStyle(.bordered)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { Text("The open composition is the one you edit and export. Use the nest button in the timeline to create more.").font(.footnote).foregroundStyle(.secondary).padding() }
        .toolbar { Button("New", systemImage: "plus") { session.edit("New composition") { p in let m = p.main; p.compositions.append(Composition(name: "Composition \(p.compositions.count + 1)", width: m.width, height: m.height, frameRate: m.frameRate, durationFrames: m.durationFrames)) } } }
        .scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Compositions")
    }
}

struct ModelManagerView: View {
    @State private var flow = "Checking…"
    var body: some View {
        List {
            Section { Text("This version uses models that ship with iOS, so there is nothing to download and nothing leaves the device.").font(.footnote) }
            Section("In use") {
                LabeledContent("Optical flow (MotionFlow)", value: flow)
                LabeledContent("Text recognition", value: "Ready"); LabeledContent("Face and saliency detection", value: "Ready")
                LabeledContent("Command rewording", value: LocalLanguageModel.status)
            }
            Section("Not available yet") { ForEach([("Downloadable Core ML models", "0.2.0"), ("Subject masking", "0.3.0"), ("Depth estimation", "0.3.0"), ("Speech transcription", "0.5.0"), ("AI upscaling", "0.3.0")], id: \.0) { LabeledContent($0.0, value: "Planned \($0.1)").foregroundStyle(.secondary) } }
        }.scrollContentBackground(.hidden).background(Theme.background).navigationTitle("AI Model Manager")
            .task { flow = await Task.detached { OpticalFlowEngine.calibratedSign() != 0 }.value ? "Ready" : "Unavailable, using frame blending" }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var cache: Int64 = 0
    @State private var projects: Int64 = 0
    var body: some View {
        @Bindable var model = model
        Form {
            Section { Picker("Performance", selection: $model.quality) { ForEach(RenderQuality.allCases, id: \.self) { Text($0.title).tag($0) } } } footer: { Text("Changes the preview only. Exports always render at full quality. Preview also drops automatically in Low Power Mode or when the device is hot.") }
            Toggle("Haptic feedback", isOn: $model.haptics)
            Section("Storage") {
                LabeledContent("Projects", value: projects.formatted(.byteCount(style: .file))); LabeledContent("Cache", value: cache.formatted(.byteCount(style: .file))); LabeledContent("Free space", value: ProjectStore.freeSpace.formatted(.byteCount(style: .file)))
                Button("Clear cache") { try? FileManager.default.removeItem(at: AudioDecoder.cacheFolder); measure() }
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                Text("Processing happens on this device. The app contacts the internet only when you paste a video link.").font(.footnote).foregroundStyle(.secondary)
            }
        }.scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Settings").onAppear(perform: measure)
    }
    private func measure() {
        Task { let r = await Task.detached { (ProjectStore.size(of: AudioDecoder.cacheFolder), ProjectStore.size(of: ProjectStore.folder)) }.value; cache = r.0; projects = r.1 }
    }
}
