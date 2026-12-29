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
                        Picker("Resolution", selection: $s.shortSide) { ForEach([480, 720, 1080, 1440, 2160], id: \.self) { Text($0 == 2160 ? "4K" : String($0) + "p").tag($0) } }
                        Picker("Frame rate", selection: $s.frameRate) { ForEach(Array(Set([24, 25, 30, 48, 50, 60, 120, session.comp.frameRate])).sorted(), id: \.self) { Text("\($0.formatted(.number.precision(.fractionLength(0...2)))) fps").tag($0) } }
                        LabeledContent("Output", value: "\(w) × \(h)")
                    }
                    if let e = estimate(w, h) { LabeledContent("Estimated size", value: e.formatted(.byteCount(style: .file))) }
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

    /// Exact for WAV, a target for compressed video, a rule of thumb for ProRes and PNG.
    private func estimate(_ w: Int, _ h: Int) -> Int64? {
        let t = session.comp.duration, audio = 192_000.0 / 8 * t, pixels = Double(w * h) * s.frameRate * t
        var o = s; o.megabitsPerSecond = custom ? mbps : nil
        return switch s.format {
        case .wav: Int64(t * 48_000 * 4)
        case .m4a: Int64(audio)
        case .h264, .hevc: Int64(Double(o.bitrate(w, h)) / 8 * t + audio)
        // Apple's published targets: 147 and 330 Mbit/s for 1080p at 29.97 fps.
        case .prores422: Int64(pixels * 147e6 / 8 / (1920 * 1080 * 29.97))
        case .prores4444: Int64(pixels * 330e6 / 8 / (1920 * 1080 * 29.97))
        case .hevcAlpha, .png: nil
        }
    }
}

struct RenderQueueView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollView { LazyVStack(spacing: 10) { ForEach(model.queue.jobs.reversed()) { JobRow(job: $0) } }.padding() }
            .overlay { if model.queue.jobs.isEmpty { ContentUnavailableView("Nothing to render", systemImage: "film.stack", description: Text("Exports appear here. Finished files are also in the Files app under ZMF AfterFX > Exports.")) } }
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
            case .interrupted:
                Text("Paused at \(Int(job.progress * 100))% because the app was closed or in the background. Finished parts are kept.").font(.footnote).foregroundStyle(.secondary)
                HStack { Button("Continue") { model.queue.retry(job) }; Spacer(); Button("Remove") { model.queue.remove(job) } }
            case .cancelled: HStack { Text("Cancelled").foregroundStyle(.secondary); Spacer(); Button("Retry") { model.queue.retry(job) }; Button("Remove") { model.queue.remove(job) } }
            case .failed(let m):
                Text(m).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("exportFailed")
                HStack { Button("Retry") { model.queue.retry(job) }; Spacer(); Button("Remove") { model.queue.remove(job) } }
            }
        }.card()
    }
}
struct EffectsLibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var detail: EffectDescriptor?

    var body: some View {
        let items = EffectCatalog.all.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.suite.localizedCaseInsensitiveContains(search) }
        List {
            Section { Text("\(EffectCatalog.all.count) effects in \(EffectCatalog.suites.count) suites. Every setting can be keyframed.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(EffectCatalog.suites.filter { s in items.contains { $0.suite == s } }, id: \.self) { g in
                Section(g) {
                    ForEach(items.filter { $0.suite == g }) { d in
                        Button { detail = d } label: {
                            HStack(spacing: 12) {
                                EffectThumbnail(key: d.id, effects: [EffectPreviewer.typical(d)]).frame(width: 78)
                                VStack(alignment: .leading) { Text(d.title); Text(d.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .searchable(text: $search).scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Effects Library")
        .sheet(item: $detail) { d in
            // Adding needs an open project with one selected layer.
            if let s = model.session, let l = s.selected { EffectDetail(effect: d) { s.editLayer(l.id, "Add \(d.title)") { $0.effects.append(d.make()) }; model.path = [.visualEffects] } } else { EffectDetail(effect: d) }
        }
    }
}

struct PresetLibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var group = Group.effects
    private enum Group: String, CaseIterable { case effects = "Effects", color = "Colour", shake = "Shake", velocity = "Velocity", curves = "Curves" }

    var body: some View {
        List {
            Section {
                Picker("Kind", selection: $group) { ForEach(Group.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            switch group {
            case .effects:
                Section("Mine") {
                    ForEach(model.presets) { row($0) }.onDelete { i in i.map { model.presets[$0] }.forEach(model.deletePreset) }
                    if model.presets.isEmpty { Text("In the Effects panel, open the menu and choose Save these effects as a preset.").font(.footnote).foregroundStyle(.secondary) }
                }
                Section("Built in") { ForEach(EffectPreset.builtIn, id: \.name) { row($0) } }
                Section("Looks") { ForEach(PresetLibrary.looks, id: \.name) { row($0) } }
            case .color: ForEach(PresetLibrary.color, id: \.name) { row($0) }
            case .shake: ForEach(PresetLibrary.shake, id: \.name) { row($0) }
            case .velocity: ForEach(PresetLibrary.velocity) { Text($0.name) }
            case .curves:
                Section("Mine") {
                    ForEach(model.curves) { curve($0.name, $0.curve) }.onDelete { i in i.map { model.curves[$0] }.forEach(model.deleteCurve) }
                    if model.curves.isEmpty { Text("Save a curve from the keyframe tools in the graph editor.").font(.footnote).foregroundStyle(.secondary) }
                }
                Section("Built in") { ForEach(SegmentCurve.presets, id: \.name) { curve($0.name, $0.curve) } }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Preset Library")
        .toolbar { Button("Import", systemImage: "square.and.arrow.down") { importing = true } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zmfpreset]) { if case .success(let u) = $0 { model.importPreset(u) } }
    }

    /// The honest size of each list: hand-made recipes times their variations.
    private var note: String {
        switch group {
        case .effects: "Adds an adjustment layer with these effects to the open project."
        case .color: "\(PresetLibrary.color.count) grades: \(PresetLibrary.colorRecipes.count) recipes, each in 3 strengths."
        case .shake: "\(PresetLibrary.shake.count) shakes: \(PresetLibrary.shake.count / 9) recipes, each in 3 strengths and 3 speeds."
        case .velocity: "\(PresetLibrary.velocity.count) speed curves: \(PresetLibrary.velocityRecipes.count) shapes, each in 3 positions and 3 depths. Apply them to a video under Edit > Timing."
        case .curves: "Easing for the space between two keyframes."
        }
    }
    private func curve(_ n: String, _ c: SegmentCurve) -> some View { HStack { Text(n); Spacer(); CurveIcon(curve: c).frame(width: 60, height: 34) } }
    private func row(_ p: EffectPreset) -> some View {
        HStack(spacing: 12) {
            EffectThumbnail(key: "preset." + p.name, effects: p.effects).frame(width: 78)
            VStack(alignment: .leading) { Text(p.name); Text(p.effects.compactMap { EffectCatalog[$0.type]?.title }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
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

struct AssetManagerView: View {
    let session: ProjectSession
    @State private var relinking: MediaAsset?
    var body: some View {
        let missing = Set(ProjectArchive.missingMedia(session.project, in: session.package).map(\.id)), used = Set(session.project.compositions.flatMap(\.layers).compactMap(\.content.assetID))
        List {
            Section { MediaImportButtons(onError: { session.error = $0 }) { session.importFiles($0, addToTimeline: false) } }
            ForEach(session.project.assets) { a in
                HStack {
                    Image(systemName: missing.contains(a.id) ? "exclamationmark.triangle.fill" : a.kind.icon).foregroundStyle(missing.contains(a.id) ? .orange : Theme.accent)
                    VStack(alignment: .leading) {
                        Text(a.name).lineLimit(1)
                        Text(missing.contains(a.id) ? "File missing" : [a.kind == .audio ? nil : "\(a.width)×\(a.height)", a.kind == .image ? nil : timecode(a.duration), used.contains(a.id) ? "in use" : a.id == session.project.referenceAssetID ? "reference" : "unused"].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu { Button("Add to timeline") { session.add(a) }.disabled(missing.contains(a.id)); Button("Relink file") { relinking = a } } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36) }.accessibilityLabel("\(a.name) options")
                }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Media Browser").sessionChrome(session)
        .fileImporter(isPresented: Binding(get: { relinking != nil }, set: { if !$0 { relinking = nil } }), allowedContentTypes: [.movie, .image, .audio, .threeDContent, .usdz]) { [relinking] in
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
    @State private var speech = "Checking…"
    var body: some View {
        List {
            Section { Text("The app ships no models of its own and downloads none. It uses the ones built into iOS, and everything runs on this device.").font(.footnote) }
            Section("Apple's models (AI)") {
                LabeledContent("Optical flow for slow motion", value: flow)
                LabeledContent("Person cut-out", value: "Ready"); LabeledContent("Face and subject tracking", value: "Ready"); LabeledContent("Text in reference videos", value: "Ready")
                LabeledContent("Captions from speech", value: speech)
                LabeledContent("Rewording of commands", value: LocalLanguageModel.status)
            }
            Section("Measured, not AI") {
                ForEach(["Beats, tempo and drops", "Cuts, transitions and speed in references", "Stabiliser", "Silence removal and voice clean-up", "Noise reduction, sharpening and upscaling", "Auto editor and assistant commands"], id: \.self) { Text($0) }
            }
            Section("Not available") { ForEach(["AI upscaling", "Face restoration", "Vocal separation", "Depth from a single picture"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
        }.scrollContentBackground(.hidden).background(Theme.background).navigationTitle("AI Model Manager")
            .task {
                flow = await Task.detached { OpticalFlowEngine.calibratedSign() != 0 }.value ? "Ready" : "Unavailable, using the app's own"
                speech = ClipAnalysis.speechStatus
            }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var cache: Int64 = 0
    @State private var projects: Int64 = 0
    @State private var sizes: [(ProjectSummary, Int64)] = []
    @State private var exports: Int64 = 0
    var body: some View {
        @Bindable var model = model
        Form {
            Section { Picker("Performance", selection: $model.quality) { ForEach(RenderQuality.allCases, id: \.self) { Text($0.title).tag($0) } } } footer: { Text("Changes the preview only. Exports always render at full quality. Preview also drops automatically in Low Power Mode or when the device is hot.") }
            Toggle("Haptic feedback", isOn: $model.haptics)
            Section("Storage") {
                LabeledContent("Projects", value: projects.formatted(.byteCount(style: .file))); LabeledContent("Cache", value: cache.formatted(.byteCount(style: .file))); LabeledContent("Free space", value: ProjectStore.freeSpace.formatted(.byteCount(style: .file)))
                LabeledContent("Exports", value: exports.formatted(.byteCount(style: .file)))
                ForEach(sizes, id: \.0.id) { p, n in LabeledContent(p.name, value: n.formatted(.byteCount(style: .file))).font(.footnote).foregroundStyle(.secondary) }
                Button("Delete proxies") { for p in model.projects { try? FileManager.default.removeItem(at: p.url.appendingPathComponent("proxies")) }; measure() }
                Button("Clear cache") { try? FileManager.default.removeItem(at: AudioDecoder.cacheFolder); measure() }
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                LabeledContent("Release", value: "The Ultimate Editing Update"); LabeledContent("Made by", value: "ZMF Studios")
                Text("Processing happens on this device. The app contacts the internet only when you paste a video link.").font(.footnote).foregroundStyle(.secondary)
            }
        }.scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Settings").onAppear(perform: measure)
    }
    private func measure() {
        let list = model.projects
        Task {
            let r = await Task.detached { (cache: ProjectStore.size(of: AudioDecoder.cacheFolder), exports: ProjectStore.size(of: RenderQueue.folder), each: list.map { ProjectStore.size(of: $0.url) }) }.value
            cache = r.cache; exports = r.exports; projects = r.each.reduce(0, +)
            sizes = Array(zip(list, r.each).sorted { $0.1 > $1.1 }.prefix(8))
        }
    }
}
