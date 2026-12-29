import Combine
import Metal
import SwiftUI
import UIKit
import ZMFCore

/// One open project: edits, undo, playback and long-running work.
@MainActor @Observable final class ProjectSession {
    private(set) var project: Project
    let package: URL
    let renderer: CompositionRenderer
    private var history = UndoHistory<Project>()
    var selection: Set<UUID> = []
    /// The property shown in the graph editor.
    var focusedPath: PropertyPath?
    /// Layer that receives the outline being drawn on the preview.
    var drawingMask: UUID?
    /// Property whose expression is being edited.
    var editingExpression: ExpressionTarget?
    var keyClipboard: [Keyframe] = []
    private(set) var playhead = 0
    private(set) var isPlaying = false
    var loopRange: ClosedRange<Int>?
    var isLooping = false
    private(set) var image: RenderedFrame?
    private(set) var previewScaleNote: String?
    var error: String?
    /// Result of the last assistant command or automatic step.
    var notice: String?
    var activity: AnalysisService.Progress?
    private(set) var waveforms: [UUID: [Float]] = [:]
    var quality: RenderQuality { didSet { invalidate() } }
    /// Fixed preview size, or nil to let the quality mode and the device's temperature decide.
    var previewFraction: Double? { didSet { invalidate() } }
    /// Play low-resolution copies where they exist.
    var usesProxies = UserDefaults.standard.bool(forKey: "proxies") { didSet { UserDefaults.standard.set(usesProxies, forKey: "proxies"); invalidate() } }
    var hidesShyLayers = false
    /// An assistant request waiting for a yes, because it replaces or removes work.
    var pending: PendingCommand?
    /// What the last automatic edit decided and why.
    var autoNotes: [String] = []

    private var gestureStart: Project?
    private var saveTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var playTask: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var dirty = false
    private var adaptive = 1.0
    private let audio = AudioPreview()
    private var observers: Set<AnyCancellable> = []

    init(package: URL, quality: RenderQuality) throws {
        project = try ProjectArchive.load(from: package)
        self.package = package
        self.quality = quality
        renderer = try CompositionRenderer(package: package)
        let missing = ProjectArchive.missingMedia(project, in: package)
        if !missing.isEmpty { error = "\(missing.count) media file(s) are missing. Relink them in the Asset Manager." }
        NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification).sink { [weak self] _ in
            guard let self else { return }
            Task { await self.renderer.purge() }
        }.store(in: &observers)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.pause(); self?.saveNow() }
        }.store(in: &observers)
        loadWaveforms()
        invalidate()
    }

    func close() {
        pause(); work?.cancel(); renderTask?.cancel(); saveNow()
        Task { [renderer] in await renderer.purge() }
    }

    var comp: Composition { project.main }
    var selected: Layer? { selection.count == 1 ? comp.layer(selection.first) : nil }
    var time: Double { comp.seconds(Double(playhead)) }

    // MARK: Editing

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    /// Runs one undoable edit. Failures leave the project untouched.
    func edit(_ label: String, _ change: (inout Project) throws -> Void) {
        var p = project
        do { try change(&p) } catch { self.error = error.localizedDescription; return }
        guard p != project else { return }
        if gestureStart == nil { history.record(label, before: project) }
        project = p
        changed()
    }

    func editComp(_ label: String, _ change: (inout Composition) throws -> Void) { edit(label) { try change(&$0.main) } }

    func editLayer(_ id: UUID, _ label: String, _ change: (inout Layer) -> Void) {
        editComp(label) { c in
            guard let i = c.index(of: id) else { throw TimelineError.layerNotFound }
            guard !c.layers[i].isLocked else { throw TimelineError.layerLocked }
            change(&c.layers[i])
        }
    }

    /// Everything between begin and end becomes a single undo step.
    func beginGesture() { if gestureStart == nil { gestureStart = project } }
    func endGesture(_ label: String) {
        if let s = gestureStart, s != project { history.record(label, before: s) }
        gestureStart = nil
    }

    /// Labels of the steps that can be undone (oldest first) and redone (nearest first).
    var pastLabels: [String] { history.past.map(\.label) }
    var futureLabels: [String] { history.future.reversed().map(\.label) }
    /// Negative goes back, positive goes forward again.
    func jump(_ steps: Int) {
        var p = project
        for _ in 0..<abs(steps) { guard let n = steps < 0 ? history.undo(current: p) : history.redo(current: p) else { break }; p = n }
        if p != project { restore(p) }
    }

    func undo() { if let p = history.undo(current: project) { restore(p) } }
    func redo() { if let p = history.redo(current: project) { restore(p) } }
    private func restore(_ p: Project) {
        project = p
        selection = selection.filter { id in p.main.layers.contains { $0.id == id } }
        changed()
    }

    private func changed() {
        project.modified = Date()
        playhead = min(playhead, max(0, comp.durationFrames - 1))
        invalidate()
        saveTask?.cancel()
        saveTask = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { saveNow() } }
    }

    func saveNow() {
        saveTask?.cancel()
        do { try ProjectArchive.save(project, to: package) } catch { self.error = "The project could not be saved: \(error.localizedDescription)" }
        ProjectStore.backUp(package)
        guard thumbnailOf != project.modified, thumbnailTask == nil else { return }
        thumbnailOf = project.modified
        thumbnailTask = Task { [renderer, project, package] in
            let c = project.main, s = RenderSettings(scale: min(1, 360 / Double(max(c.width, c.height))), motionBlurSamples: 1, flow: .off, useProxies: true)
            if !c.layers.isEmpty, let f = try? await renderer.render(project, c, frame: Double(c.durationFrames / 3), settings: s) { try? f.jpeg()?.write(to: ProjectStore.thumbnail(package), options: .atomic) }
            thumbnailTask = nil
        }
    }
    private var thumbnailOf: Date?
    private var thumbnailTask: Task<Void, Never>?

    // MARK: Property helpers

    var localFrame: Double { Double(playhead - (selected?.startFrame ?? 0)) }

    func set(_ path: PropertyPath, on id: UUID, to v: Double) {
        guard let l = comp.layer(id) else { return }
        editLayer(id, "Change \(l.title(path))") { l in
            var a = l[path] ?? AnimatedValue(v)
            a.set(v, at: Double(playhead - l.startFrame))
            l[path] = a
        }
    }

    func toggleKeyframe(_ path: PropertyPath, on id: UUID) {
        editLayer(id, "Keyframe") { l in
            let f = Double(playhead - l.startFrame)
            guard var a = l[path] else { return }
            if let k = a.keyframes.first(where: { abs($0.frame - f) < 0.5 }) { a.removeKeyframe(k.id) } else { a.setKeyframe(a.value(at: f), at: f) }
            l[path] = a
        }
    }

    // MARK: Preview

    private var previewScale: Double {
        if let previewFraction { return previewFraction }
        var side = Double(quality.previewSide)
        if ProcessInfo.processInfo.isLowPowerModeEnabled { side = min(side, 640) }
        switch ProcessInfo.processInfo.thermalState {
        case .serious: side *= 0.7
        case .critical: side *= 0.5
        default: break
        }
        return min(1, side * (isPlaying ? adaptive : 1) / Double(max(comp.width, comp.height)))
    }

    private var previewSettings: RenderSettings {
        RenderSettings(scale: previewScale, motionBlurSamples: isPlaying ? max(4, quality.motionBlurSamples / 2) : quality.motionBlurSamples, flow: isPlaying ? quality.liveFlow : .best, useProxies: usesProxies)
    }

    /// Redraws the paused frame; bursts of edits collapse into the latest one.
    func invalidate() {
        guard !isPlaying else { return }
        dirty = true
        guard renderTask == nil else { return }
        renderTask = Task {
            while dirty, !Task.isCancelled, !isPlaying {
                dirty = false
                do { image = try await renderer.render(project, comp, frame: Double(playhead), settings: previewSettings) }
                catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            }
            renderTask = nil
        }
    }

    func seek(_ frame: Int) {
        let f = min(max(0, frame), max(0, comp.durationFrames - 1))
        guard f != playhead else { return }
        if isPlaying { pause() }
        playhead = f
        invalidate()
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        guard !isPlaying, comp.durationFrames > 1 else { return }
        let first = loopRange?.lowerBound ?? 0, last = min(loopRange?.upperBound ?? comp.durationFrames - 1, comp.durationFrames - 1)
        if playhead >= last || playhead < first { playhead = first }
        isPlaying = true; adaptive = 1
        playTask = Task {
            let snapshot = project, c = comp
            let sources = (try? await AudioDecoder.sources(for: snapshot, package: package)) ?? [:]
            let mixer = sources.isEmpty ? nil : await Task.detached { AudioMixer(project: snapshot, sources: sources) }.value
            guard !Task.isCancelled else { return }
            audio.start(mixer: mixer, comp: c, from: c.seconds(Double(playhead)))
            var slow = 0
            while !Task.isCancelled {
                let f = Int(audio.time * c.frameRate)
                if f > last {
                    if isLooping { playhead = first; audio.start(mixer: mixer, comp: c, from: c.seconds(Double(first))); continue }
                    break
                }
                if f == playhead, image?.frame == f { try? await Task.sleep(for: .milliseconds(3)); continue }
                playhead = max(first, f)
                let t = CACurrentMediaTime()
                if let r = try? await renderer.render(snapshot, c, frame: Double(playhead), settings: previewSettings) { image = r }
                // Drop resolution only after repeated overruns.
                slow = CACurrentMediaTime() - t > 1 / c.frameRate ? slow + 1 : max(0, slow - 1)
                if slow > 6, adaptive > 0.4 { adaptive *= 0.75; slow = 0 }
                await Task.yield()
            }
            if !Task.isCancelled { finishPlayback() }
        }
    }

    func pause() {
        guard isPlaying else { return }
        playTask?.cancel()
        finishPlayback()
    }

    private func finishPlayback() { audio.stop(); playTask = nil; isPlaying = false; invalidate() }

    // MARK: Media

    private func loadWaveforms() {
        for a in project.assets where a.hasAudio && waveforms[a.id] == nil { loadWaveform(a) }
    }
    private func loadWaveform(_ a: MediaAsset) {
        let url = ProjectArchive.mediaURL(a, in: package)
        Task {
            let w = await Task.detached(priority: .utility) { () -> [Float]? in
                guard let p = try? await AudioDecoder.pcm(for: url, id: a.id) else { return nil }
                return Waveform.peaks(p, buckets: min(4000, max(50, Int(a.duration * 40))))
            }.value
            if let w { waveforms[a.id] = w }
        }
    }

    /// Shows progress for `job` and makes it cancellable.
    func run(_ stage: String, _ job: @escaping @MainActor () async throws -> Void) {
        guard activity == nil else { error = "Please wait for the current task to finish, or cancel it."; return }
        pause()
        activity = .init(stage: stage, fraction: 0)
        work = Task {
            // The screen locking would suspend the app halfway.
            KeepAwake.begin(); defer { KeepAwake.end() }
            do { try await job() } catch is CancellationError {} catch { self.error = error.localizedDescription }
            activity = nil; work = nil
        }
    }
    func cancelWork() { work?.cancel() }

    func report() -> AnalysisService.Report { { p in Task { @MainActor [weak self] in if self?.activity != nil { self?.activity = p } } } }

    @discardableResult func importFile(_ url: URL, name: String? = nil) async throws -> MediaAsset {
        var a = try await ProjectStore.importMedia(url, name: name, into: package)
        let file = ProjectArchive.mediaURL(a, in: package), copy = a, r = report()
        if a.kind != .audio && a.kind != .model {
            // Missing descriptors only weaken matching, so they never block an import.
            a.descriptors = (try? await Task.detached { try await AnalysisService.descriptors(copy, url: file) { f in r(.init(stage: "Studying \(copy.name)", fraction: f)) } }.value) ?? []
            try Task.checkCancellation()
        }
        edit("Import \(a.name)") { $0.assets.append(a) }
        if a.hasAudio { loadWaveform(a) }
        return a
    }

    func importFiles(_ urls: [URL], addToTimeline: Bool) {
        run("Importing") { [self] in
            var failed: [String] = []
            for (i, u) in urls.enumerated() {
                activity = .init(stage: "Importing \(i + 1) of \(urls.count)", fraction: 0)
                let a: MediaAsset
                // One bad file must not cost the others.
                do { a = try await importFile(u) } catch is CancellationError { throw CancellationError() } catch { failed.append(error.localizedDescription); continue }
                if addToTimeline { if a.kind == .model { addLayer(a.name, .model(assetID: a.id), seconds: 5) } else { add(a) } }
            }
            if !failed.isEmpty { throw MediaError.unsupported(failed.joined(separator: "\n")) }
        }
    }

    /// Video and stills go to the end of the edit, audio starts at the playhead.
    func add(_ a: MediaAsset) {
        if a.kind == .model { addLayer(a.name, .model(assetID: a.id), seconds: 5); return }
        editComp("Add \(a.name)") { c in
            let end = c.layers.filter { [.video, .image].contains(project.asset($0.content.assetID)?.kind) }.map(\.endFrame).max() ?? 0
            let n = a.kind == .image ? c.frame(3) : max(1, c.frame(a.duration))
            var l = Layer(name: a.name, content: a.kind == .video ? .video(assetID: a.id) : a.kind == .image ? .image(assetID: a.id) : .audio(assetID: a.id),
                          startFrame: a.kind == .audio ? playhead : end, durationFrames: n)
            if a.kind == .audio { l.ducksUnderVoice = true }
            let wasEmpty = c.layers.isEmpty
            c.layers.append(l)
            c.durationFrames = wasEmpty ? l.endFrame : max(c.durationFrames, l.endFrame)
            selection = [l.id]
        }
    }

    func addLayer(_ name: String, _ content: LayerContent, seconds: Double = 3) {
        editComp("Add \(name)") { c in
            var whole = content == .adjustment || content == .null
            switch content { case .camera, .light, .particles: whole = true; default: break }
            let start = whole ? 0 : playhead
            var l = Layer(name: name, content: content, startFrame: start, durationFrames: whole ? c.durationFrames : max(1, min(c.frame(seconds), c.durationFrames - start)))
            switch content { case .camera, .light, .model: l.is3D = true; default: break }
            c.layers.append(l); selection = [l.id]
        }
    }

    func relink(_ a: MediaAsset, to url: URL) {
        run("Relinking \(a.name)") { [self] in
            var n = try await ProjectStore.importMedia(url, into: package)
            guard n.kind == a.kind else { throw MediaError.unsupported("Choose a \(a.kind.rawValue) file to replace this one.") }
            n.id = a.id; n.descriptors = a.descriptors
            let linked = n
            edit("Relink \(a.name)") { p in if let i = p.assets.firstIndex(where: { $0.id == a.id }) { p.assets[i] = linked } }
            await renderer.forgetAsset(a.id)
            try? FileManager.default.removeItem(at: AudioDecoder.cacheFolder.appendingPathComponent("\(a.id.uuidString).f32"))
            waveforms[a.id] = nil
            if n.hasAudio { loadWaveform(n) }
            invalidate()
        }
    }

    // MARK: Reference workflow

    var assignments: [ClipAssignment] = []

    func setReference(_ url: URL, name: String? = nil) {
        run("Importing reference") { [self] in
            let a = try await ProjectStore.importMedia(url, name: name, into: package)
            guard a.kind == .video else { throw MediaError.unsupported("A reference edit has to be a video.") }
            edit("Set reference") { $0.assets.append(a); $0.referenceAssetID = a.id; $0.blueprint = nil }
            loadWaveform(a)
        }
    }

    func analyzeReference() {
        guard let a = project.asset(project.referenceAssetID) else { error = "Import a reference edit first."; return }
        run("Opening reference") { [self] in
            let url = ProjectArchive.mediaURL(a, in: package), r = report()
            let bp = try await Self.cancellable { try await AnalysisService.reference(url: url, assetID: a.id, report: r) }
            edit("Analyze reference") { $0.blueprint = bp }
            assignments = []
        }
    }

    /// Heavy work off the main actor that still honours the caller's cancellation.
    static func cancellable<T: Sendable>(_ op: @escaping @Sendable () async throws -> T) async throws -> T {
        let t = Task.detached(priority: .userInitiated, operation: op)
        return try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() }
    }

    /// Videos and photos an edit can be made from; generated cut-out mattes don't count.
    var footage: [MediaAsset] { project.assets.filter { ($0.kind == .video || $0.kind == .image) && $0.id != project.referenceAssetID && !$0.name.hasSuffix(" matte") } }
    var music: [MediaAsset] { project.assets.filter { a in a.kind == .audio && !comp.layers.contains { $0.isVoiceover && $0.content.assetID == a.id } } }

    func matchMedia(keepingManual: Bool = true) {
        guard let bp = project.blueprint else { return }
        assignments = MediaMatcher.assign(bp, assets: footage, fixed: keepingManual ? assignments.filter { $0.match == nil && $0.descriptor == nil } : [])
    }

    func assign(_ a: MediaAsset, to shot: Int) {
        assignments.removeAll { $0.shot == shot }
        assignments.append(ClipAssignment(shot: shot, assetID: a.id, sourceStart: 0))
        assignments.sort { $0.shot < $1.shot }
    }

    func reconstruct(mode: ReconstructionMode, options: ReconstructionOptions, audioAsset: UUID?, styles: [EditStyle], prompt: String) {
        run("Building the edit") { [self] in
            var o = options
            o.improved = mode == .improved
            var plan: ReferenceBlueprint
            var music: AudioBlueprint?
            if let id = audioAsset, let a = project.asset(id) {
                if id == project.referenceAssetID, let known = project.blueprint?.audio { music = known } else { music = try await beats(of: a) }
            }
            switch mode {
            case .oneToOne, .improved:
                guard let b = project.blueprint else { throw MediaError.unsupported("Analyze a reference first.") }
                plan = b
            case .style, .original, .hybrid:
                var style: EditStyle
                if mode == .original { style = EditStyle.fromPrompt(prompt) } else {
                    var all = styles
                    if mode == .style || all.isEmpty, let b = project.blueprint { all = [EditStyle(from: b, name: "Reference", category: "Fan edits")] + (mode == .hybrid ? all : []) }
                    else if mode == .hybrid, let b = project.blueprint { all.insert(EditStyle(from: b, name: "Reference", category: "Fan edits"), at: 0) }
                    guard let s = all.count > 1 ? EditStyle.hybrid(all, name: "Hybrid") : all.first else { throw MediaError.unsupported("Choose at least one style, or analyze a reference first.") }
                    if mode == .hybrid, all.count < 2 { throw MediaError.unsupported("Hybrid mode needs two styles. Save styles from other references in the Style Library.") }
                    style = s
                }
                let clips = footage.filter { $0.kind == .video }.map(\.duration).reduce(0, +) + Double(footage.filter { $0.kind == .image }.count) * 2
                let length = min(music?.duration ?? project.blueprint?.duration ?? 20, max(4, clips * 1.5), 60)
                plan = style.plan(duration: length, audio: music)
            }
            // New timing makes earlier clip choices meaningless in style modes.
            let own = mode == .oneToOne || mode == .improved
            let used = MediaMatcher.assign(plan, assets: footage, fixed: own ? assignments : [])
            if own { assignments = used }
            let c = Reconstructor.build(plan, assignments: used, assets: project.assets, audioAssetID: audioAsset, options: o, existing: own ? comp : nil)
            edit("Reconstruct edit") { p in var n = c; n.id = p.main.id; n.name = p.main.name; p.main = n }
            matchReport = nil
            selection = []; playhead = 0; invalidate()
        }
    }

    /// Latest measured comparison.
    private(set) var matchReport: MatchReport?
    private(set) var measured: ReferenceBlueprint?

    func measureMatch() {
        guard let ref = project.blueprint else { error = "Analyze a reference first."; return }
        run("Measuring your edit") { [self] in
            let p = project, r = report(), renderer = renderer, package = package
            let result = try await Self.cancellable { try await AnalysisService.reconstruction(p, package: package, renderer: renderer, report: r) }
            measured = result
            matchReport = MatchScorer.compare(reference: ref, result: result)
        }
    }

    // MARK: Audio

    func analyzeAudio(_ a: MediaAsset) async throws -> AudioBlueprint? {
        activity = .init(stage: "Listening for beats", fraction: 0.5)
        let url = ProjectArchive.mediaURL(a, in: package)
        return try await Self.cancellable {
            guard let p = try await AudioDecoder.pcm(for: url, id: a.id) else { return nil }
            let (x, rate) = AudioDecoder.analysisSamples(p)
            return AudioAnalyzer.analyze(x, sampleRate: rate)
        }
    }

    /// The analysis kept with the project, measuring it the first time.
    func beats(of a: MediaAsset) async throws -> AudioBlueprint? {
        if let known = project.audioAnalysis[a.id.uuidString] { return known }
        guard let r = try await analyzeAudio(a) else { return nil }
        project.audioAnalysis[a.id.uuidString] = r
        return r
    }

    /// Adds beat and drop markers in composition time for one audio layer.
    func detectBeats(_ l: Layer) {
        guard let a = project.asset(l.content.assetID) else { return }
        run("Listening for beats") { [self] in
            guard let r = try await beats(of: a) else { throw MediaError.unsupported("This file has no sound.") }
            guard !r.beats.isEmpty else { throw MediaError.unsupported("No steady beat was found in \(a.name).") }
            markBeats(r, on: l)
            notice = "\(Int(r.bpm.rounded())) BPM, \(r.beats.count) beats, \(r.drops.count) drop(s)."
        }
    }

    func addVoiceover(_ url: URL, enhance: Bool) {
        let start = playhead
        run("Adding voiceover") { [self] in
            var source = url
            if enhance {
                source = try await Self.cancellable {
                    guard let p = try await AudioDecoder.pcm(for: url, id: UUID()) else { throw MediaError.unsupported("This file has no sound.") }
                    let out = FileManager.default.temporaryDirectory.appendingPathComponent("Enhanced-\(UUID().uuidString.prefix(6)).wav")
                    try AudioDecoder.writeWAV(VoiceEnhancer().process(p.mono(), sampleRate: AudioMixer.sampleRate), to: out)
                    return out
                }
            }
            let a = try await importFile(source, name: "Voiceover \(project.assets.filter { $0.name.hasPrefix("Voiceover") }.count + 1)")
            editComp("Add voiceover") { c in
                var l = Layer(name: a.name, content: .audio(assetID: a.id), startFrame: start, durationFrames: max(1, c.frame(a.duration)))
                l.isVoiceover = true
                c.layers.append(l)
                c.durationFrames = max(c.durationFrames, l.endFrame)
                for i in c.layers.indices { if case .audio = c.layers[i].content, !c.layers[i].isVoiceover { c.layers[i].ducksUnderVoice = true } }
                selection = [l.id]
            }
        }
    }

    // MARK: Assistant

    func ask(_ text: String) async {
        let ctx = EditingAssistant.Context(selection: selection.first, playhead: playhead)
        do {
            var ops: [EditOperation]
            do { ops = try EditingAssistant.parse(text, project: project, context: ctx) } catch AssistantError.notUnderstood {
                // A local model may rephrase; the same strict parser still decides.
                guard let rephrased = await LocalLanguageModel.rephrase(text) else { throw AssistantError.notUnderstood }
                ops = try EditingAssistant.parse(rephrased, project: project, context: ctx)
            }
            let warnings = ops.filter(\.isDestructive).map(\.warning)
            if warnings.isEmpty { await perform(ops, label: text) } else {
                pending = PendingCommand(text: text, operations: ops, warning: warnings.joined(separator: "\n"))
                notice = "Waiting for your confirmation."
            }
        } catch { notice = error.localizedDescription }
    }

    /// Runs validated operations; anything slow shows progress and can be cancelled.
    func perform(_ ops: [EditOperation], label: String) async {
        guard activity == nil, work == nil else { notice = "Please wait for the current task to finish."; return }
        let t = Task { await execute(ops, label: label) }
        work = t
        await t.value
        work = nil
    }

    private func execute(_ ops: [EditOperation], label: String) async {
        do {
            if ops.contains(where: { if case .autoEdit = $0 { true } else { false } }) {
                // The planner reads beats from the project, so measure the music first.
                for a in music { _ = try await beats(of: a) }
                activity = nil
            }
            var said: [String] = []
            for op in ops { if case .task(let t, let target) = op { said.append(try await measure(t, target)) } }
            let rest = ops.filter { if case .task = $0 { false } else { true } }
            if !rest.isEmpty {
                var p = project
                said.append(try EditingAssistant.apply(rest, to: &p))
                edit("Assistant: \(label)") { $0 = p }
            }
            notice = said.joined(separator: " ")
        } catch { activity = nil; notice = error is CancellationError ? "Cancelled." : error.localizedDescription }
    }
}

struct ExpressionTarget: Identifiable, Equatable {
    let layer: UUID, path: PropertyPath
    var id: String { layer.uuidString + path.key }
}

struct PendingCommand: Identifiable, Equatable {
    let id = UUID()
    let text: String, operations: [EditOperation], warning: String
}
