import SwiftUI
import ZMFCore

/// Automatic editing and the clip tools that need a measurement first.
extension ProjectSession {
    // MARK: Auto editor

    func autoEdit(_ style: EditStyle, footage: [MediaAsset], music: MediaAsset?, options: AutoEditOptions, done: @escaping @MainActor () -> Void) {
        run("Listening to the music") { [self] in
            var audio: AudioBlueprint?
            if let music { audio = try await beats(of: music) }
            activity = .init(stage: "Planning cuts, moves and effects", fraction: 0.6)
            let song = audio
            let made = try await Self.cancellable { try AutoEditor.make(style, assets: footage, music: music, audio: song, options: options) }
            activity = .init(stage: "Building the timeline", fraction: 0.9)
            edit("Auto edit: \(style.name)") { p in
                var c = made.composition
                c.id = p.main.id; c.name = p.main.name
                p.main = c
            }
            try await refreshAudioLevels()
            autoNotes = made.notes
            selection = []; seek(0); invalidate()
            done()
        }
    }

    // MARK: Measured tools

    /// Clips a request is about; the selection, or everything.
    private func clips(_ t: ClipTarget) throws -> [Layer] {
        let all = EditingAssistant.clips(comp)
        switch t {
        case .all:
            let chosen = comp.layers.filter { selection.contains($0.id) }
            return chosen.isEmpty ? all : chosen
        case .clip(let n): guard all.indices.contains(n - 1) else { throw AssistantError.noSuchClip(n, count: all.count) }; return [all[n - 1]]
        case .layer(let id): return comp.layers.filter { $0.id == id }
        }
    }

    private func source(_ l: Layer) -> (asset: MediaAsset, url: URL, from: Double, to: Double)? {
        guard let a = project.asset(l.content.assetID) else { return nil }
        let t = (0...8).map { l.sourceTime(atCompFrame: Double(l.startFrame) + Double(l.durationFrames) * Double($0) / 8, frameRate: comp.frameRate) }
        return (a, ProjectArchive.mediaURL(a, in: package), max(0, t.min()!), min(a.duration, t.max()!))
    }

    private func videos(_ t: ClipTarget) throws -> [Layer] {
        let v = try clips(t).filter { if case .video = $0.content { true } else { false } }
        guard !v.isEmpty else { throw AssistantError.needs("Select a video clip first.") }
        return v
    }

    /// Runs one tool from a button, with progress and an undo step.
    func use(_ t: AssistantTask) {
        run("Starting") { [self] in
            let target: ClipTarget = selection.first.map { .layer($0) } ?? .all
            notice = try await measure(t, target)
        }
    }

    /// Makes the selected layers move with a face or subject in `clip`, keeping their distance from it.
    /// Without a selection, a null object carries the movement and other layers can be parented to it.
    func attachSelection(to clip: Layer, face: Bool) {
        run("Starting") { [self] in
            guard let s = source(clip) else { return }
            let r = report(), name = "Following the \(face ? "face" : "subject") in \(clip.name)", now = playhead
            activity = .init(stage: name, fraction: 0)
            let seen = try await Self.cancellable { try await ClipAnalysis.subject(s.url, from: s.from, to: s.to, face: face) { r(.init(stage: name, fraction: $0)) } }
            let riders = comp.layers.filter { l in
                if case .audio = l.content { return false }
                return selection.contains(l.id) && l.id != clip.id && !l.isLocked && l.parentID == nil
            }
            var made: UUID?
            editComp("Attach to \(face ? "face" : "subject")") { c in
                if riders.isEmpty {
                    var l = Layer(name: "Track: \(clip.name)", content: .null, startFrame: clip.startFrame, durationFrames: clip.durationFrames)
                    if ClipTools.attach(seen, to: &l, clip: clip, asset: s.asset, project: project, comp: c) { c.layers.append(l); made = l.id }
                }
                for l in riders {
                    guard let i = c.index(of: l.id) else { continue }
                    let f = Double(min(max(now, l.startFrame, clip.startFrame), l.endFrame - 1, clip.endFrame - 1) - l.startFrame), x = l.transform.positionX.value(at: f), y = l.transform.positionY.value(at: f)
                    var probe = l
                    guard ClipTools.attach(seen, to: &probe, clip: clip, asset: s.asset, project: project, comp: c) else { continue }
                    _ = ClipTools.attach(seen, to: &c.layers[i], clip: clip, asset: s.asset, project: project, comp: c, offsetX: x - probe.transform.positionX.value(at: f), offsetY: y - probe.transform.positionY.value(at: f))
                }
            }
            if let made { selection = [made] }
            notice = riders.isEmpty ? "“Track: \(clip.name)” follows the \(face ? "face" : "subject"). Parent other layers to it." : "\(riders.count == 1 ? riders[0].name : "\(riders.count) layers") now follow\(riders.count == 1 ? "s" : "") the \(face ? "face" : "subject")."
        }
    }

    func measure(_ task: AssistantTask, _ target: ClipTarget) async throws -> String {
        let owns = activity == nil
        defer { if owns { activity = nil } }
        let r = report()
        func stage(_ s: String, _ f: Double = 0) { activity = .init(stage: s, fraction: f) }
        switch task {
        case .trackFace, .trackSubject:
            var done = 0, problem: Error?
            for l in try videos(target) {
                guard let s = source(l) else { continue }
                let name = "Following the \(task == .trackFace ? "face" : "subject") in \(l.name)"
                stage(name)
                do {
                    let seen = try await Self.cancellable { try await ClipAnalysis.subject(s.url, from: s.from, to: s.to, face: task == .trackFace) { r(.init(stage: name, fraction: $0)) } }
                    editLayer(l.id, "Follow \(task == .trackFace ? "face" : "subject")") { l in
                        // Room to move: footage that exactly fits the frame has none.
                        let k = max(Double(comp.width) / Double(s.asset.width), Double(comp.height) / Double(s.asset.height)), spare = max(Double(s.asset.width) * k / Double(comp.width), Double(s.asset.height) * k / Double(comp.height))
                        if ClipTools.follow(seen, layer: &l, asset: s.asset, comp: comp, zoom: spare < 1.15 ? 1.25 : 1) { done += 1 }
                    }
                } catch is CancellationError { throw CancellationError() } catch { problem = error }
            }
            if done == 0 { throw problem ?? AssistantError.needs("There was nothing to follow.") }
            return "The frame now follows the \(task == .trackFace ? "face" : "subject") in \(done) clip\(done == 1 ? "" : "s"). The movement is ordinary keyframes."

        case .stabilise:
            var zooms: [Double] = []
            for l in try videos(target) {
                guard let s = source(l) else { continue }
                let name = "Measuring camera shake in \(l.name)"
                stage(name)
                let m = try await Self.cancellable { try await ClipAnalysis.camera(s.url, from: s.from, to: s.to) { r(.init(stage: name, fraction: $0)) } }
                editLayer(l.id, "Stabilise") { l in if let z = ClipTools.stabilise(m.steps, startTime: m.start, stepRate: m.rate, layer: &l, comp: comp) { zooms.append(z) } }
            }
            return zooms.isEmpty ? "The footage is already steady, so nothing was changed." : "Stabilised \(zooms.count) clip\(zooms.count == 1 ? "" : "s"), zoomed in by up to \(Int(((zooms.max()! - 1) * 100).rounded()))% to hide the edges."

        case .captions:
            let speaking = comp.layers.filter(\.isVoiceover), pool = speaking.isEmpty ? try clips(target).filter { project.asset($0.content.assetID)?.hasAudio == true } : speaking
            guard !pool.isEmpty else { throw AssistantError.needs("Add a voiceover, or a clip with speech, first.") }
            var cards: [ClipTools.Word] = []
            for l in pool {
                guard let s = source(l), l.timeRemap == nil else { continue }
                stage("Listening to \(l.name)", 0.4)
                let words = try await Self.cancellable { try await ClipAnalysis.words(s.url, id: s.asset.id) }
                // Source seconds to composition seconds.
                let start = comp.seconds(Double(l.startFrame)), end = comp.seconds(Double(l.endFrame))
                let placed = words.map { ClipTools.Word($0.text, start + ($0.start - l.sourceStart) / l.speed, start + ($0.end - l.sourceStart) / l.speed) }.filter { $0.end > start && $0.start < end }
                cards += ClipTools.captions(placed)
            }
            guard !cards.isEmpty else { throw AssistantError.needs("No words were recognised.") }
            editComp("Captions") { c in
                c.layers.removeAll { $0.name.hasPrefix("Caption: ") && !$0.isLocked }
                for w in cards {
                    var t = TextSpec(w.text); t.size = Double(min(c.width, c.height)) * 0.066; t.strokeWidth = t.size * 0.07
                    let a = c.frame(w.start)
                    guard a < c.durationFrames else { continue }
                    var l = Layer(name: "Caption: \(w.text)", content: .text(t), startFrame: max(0, a), durationFrames: max(1, min(c.frame(w.end), c.durationFrames) - max(0, a)))
                    l.transform.positionY = AnimatedValue(Double(c.height) * 0.3)
                    c.layers.append(l)
                }
            }
            return "Added \(cards.count) captions as text layers."

        case .removeSilence:
            let speaking = comp.layers.filter(\.isVoiceover)
            guard let l = try (speaking.isEmpty ? clips(target).filter { project.asset($0.content.assetID)?.hasAudio == true } : speaking).first, let s = source(l) else { throw AssistantError.needs("Select a clip or voiceover with speech first.") }
            stage("Looking for silence", 0.5)
            let quiet = try await Self.cancellable { () -> [TimeSpan] in
                guard let p = try await AudioDecoder.pcm(for: s.url, id: s.asset.id) else { return [] }
                return ClipTools.silences(p.mono(), sampleRate: AudioMixer.sampleRate)
            }
            var gone = 0.0
            editComp("Remove silence") { gone = try $0.removeSpans(quiet, from: l.id) }
            return gone > 0 ? "Removed \(gone.formatted(.number.precision(.fractionLength(1)))) seconds of silence." : "No silence longer than a third of a second was found."

        case .removeBackground:
            var made = 0
            for l in try videos(target).prefix(selection.isEmpty ? 1 : 8) {
                guard let s = source(l) else { continue }
                let name = "Cutting out the person in \(l.name)", id = UUID()
                stage(name)
                let file = "\(id.uuidString).mov", out = package.appendingPathComponent(ProjectArchive.mediaFolder).appendingPathComponent(file)
                try await Self.cancellable { try await ClipAnalysis.personMatte(s.url, to: out) { r(.init(stage: name, fraction: $0)) } }
                var m = MediaAsset(name: "\(s.asset.name) matte", kind: .video, fileName: file, duration: s.asset.duration, width: s.asset.width, height: s.asset.height, frameRate: s.asset.frameRate)
                m.id = id
                edit("Remove background") { p in
                    p.assets.append(m)
                    guard let i = p.main.index(of: l.id) else { return }
                    let clip = p.main.layers[i]
                    var k = Layer(name: "\(clip.name) matte", content: .video(assetID: id), startFrame: clip.startFrame, durationFrames: clip.durationFrames)
                    k.sourceStart = clip.sourceStart; k.speed = clip.speed; k.timeRemap = clip.timeRemap; k.fit = clip.fit; k.focusX = clip.focusX; k.focusY = clip.focusY
                    // Parented, so moving the clip moves its cut-out.
                    k.parentID = clip.id; k.isShy = true; k.isMuted = true
                    p.main.layers[i].trackMatte = TrackMatte(layerID: k.id, mode: .luma)
                    p.main.layers.insert(k, at: i)
                }
                made += 1
            }
            return "Cut out the person in \(made) clip\(made == 1 ? "" : "s"). The matte is a normal layer that you can feather or invert."

        case .detectBeats:
            guard let l = comp.layers.first(where: { if case .audio = $0.content { !$0.isVoiceover } else { false } }), let a = project.asset(l.content.assetID) else { throw AssistantError.needs("Add music first.") }
            guard let b = try await beats(of: a), !b.beats.isEmpty else { throw AssistantError.needs("No steady beat was found in the music.") }
            markBeats(b, on: l)
            return "\(Int(b.bpm.rounded())) BPM, \(b.beats.count) beats and \(b.drops.count) drop(s) marked."

        case .enhanceVoice:
            guard let l = comp.layers.first(where: \.isVoiceover) ?? selected, let s = source(l), s.asset.hasAudio else { throw AssistantError.needs("Select a clip or voiceover with speech first.") }
            stage("Cleaning up the voice", 0.4)
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("Enhanced-\(UUID().uuidString.prefix(6)).wav")
            try await Self.cancellable {
                guard let p = try await AudioDecoder.pcm(for: s.url, id: s.asset.id) else { throw MediaError.unsupported("This file has no sound.") }
                try AudioDecoder.writeWAV(VoiceEnhancer().process(p.mono(), sampleRate: AudioMixer.sampleRate), to: out)
            }
            let a = try await importFile(out, name: "\(s.asset.name) (clean)")
            editComp("Clean up voice") { c in
                guard let i = c.index(of: l.id) else { return }
                if case .audio = l.content { c.layers[i].content = .audio(assetID: a.id) } else {
                    // The clip keeps its picture; its sound moves to a layer of its own.
                    c.layers[i].isMuted = true
                    var v = Layer(name: a.name, content: .audio(assetID: a.id), startFrame: l.startFrame, durationFrames: l.durationFrames)
                    v.sourceStart = l.sourceStart; v.speed = l.speed; v.timeRemap = l.timeRemap; v.isVoiceover = true
                    c.layers.append(v)
                }
            }
            return "Cleaned up the voice: rumble filter, noise gate, presence and compression. The original recording is unchanged."
        }
    }

    func markBeats(_ r: AudioBlueprint, on l: Layer) {
        editComp("Detect beats") { c in
            c.markers.removeAll { $0.kind == .beat || $0.kind == .drop }
            func frame(_ t: Double) -> Int? {
                let f = Double(l.startFrame) + (t - l.sourceStart) / l.speed * c.frameRate
                return l.timeRemap == nil && l.contains(f) ? Int(f.rounded()) : nil
            }
            c.markers += r.beats.compactMap(frame).map { Marker(frame: $0, kind: .beat) } + r.drops.compactMap { frame($0.time) }.map { Marker(frame: $0, label: "Drop", kind: .drop) }
            c.markers.sort { $0.frame < $1.frame }
        }
    }

    /// Loudness per frame, for expressions (`audio`, `bass`) and particles that react to sound.
    func refreshAudioLevels() async throws {
        let p = project, c = comp, package = package
        let l = try await Self.cancellable { () -> (audio: [Float], bass: [Float])? in
            let s = try await AudioDecoder.sources(for: p, package: package)
            return s.isEmpty ? nil : AudioMixer(project: p, sources: s).levels(c)
        }
        edit("Measure loudness") { $0.main.audioLevels = l?.audio; $0.main.bassLevels = l?.bass }
    }
    func measureLoudness() { run("Measuring loudness") { [self] in try await refreshAudioLevels() } }

    // MARK: Files

    /// Copies a .cube table into the project and puts it on the selected layer.
    func importLUT(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            _ = try CubeLUT(text)
            let file = "\(UUID().uuidString.prefix(8))-\(url.lastPathComponent)", out = MediaPool.lutURL(file, in: package)
            try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: out, atomically: true, encoding: .utf8)
            guard let l = selected, var e = EffectCatalog["lut"]?.make() else { error = "Select a layer first."; return }
            e.resource = file
            editLayer(l.id, "LUT") { $0.effects.append(e) }
        } catch { self.error = "That LUT could not be read: \(error.localizedDescription)" }
    }

    func importDNA(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let dna = try Exchange.decodeDNA(Data(contentsOf: url))
            // The file has no pictures, so it isn't tied to any video in this project.
            edit("Import EditDNA") { $0.blueprint = dna; $0.referenceAssetID = nil }
            assignments = []
        } catch { self.error = "That EditDNA file could not be read: \(error.localizedDescription)" }
    }

    /// Adds the layers of a ZMF animation JSON file; says what it could not use.
    func importAnimation(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let d = try Data(contentsOf: url)
            var skipped: [String] = []
            edit("Import animation") { skipped = try Exchange.importAnimation(d, into: &$0.main) }
            notice = skipped.isEmpty ? "Animation imported." : "Imported, except: \(skipped.joined(separator: ", "))"
        } catch { self.error = error.localizedDescription }
    }

    /// Builds missing low-resolution copies of the project's videos.
    func makeProxies() {
        let todo = project.assets.filter { $0.kind == .video && max($0.width, $0.height) > 1280 && !FileManager.default.fileExists(atPath: MediaPool.proxyURL($0, in: package).path) }
        guard !todo.isEmpty else { usesProxies = true; notice = "Every clip already plays smoothly."; return }
        run("Making proxies") { [self] in
            for (i, a) in todo.enumerated() {
                activity = .init(stage: "Proxy \(i + 1) of \(todo.count): \(a.name)", fraction: Double(i) / Double(todo.count))
                let from = ProjectArchive.mediaURL(a, in: package), to = MediaPool.proxyURL(a, in: package)
                try await Self.cancellable { try await ClipAnalysis.proxy(from, to: to) }
                await renderer.forgetAsset(a.id)
            }
            usesProxies = true
        }
    }

    /// Goes back to an automatic backup; this can itself be undone.
    func restoreBackup(_ url: URL) {
        do {
            let p = try ProjectArchive.decode(Data(contentsOf: url))
            edit("Restore backup") { $0 = p }
        } catch { self.error = "That backup could not be read: \(error.localizedDescription)" }
    }

    /// A temporary file with the given contents, for the share sheet.
    static func share(_ name: String, _ data: Data) -> URL? {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(safe)
        return (try? data.write(to: u, options: .atomic)) == nil ? nil : u
    }

    // MARK: Timeline

    func each(_ label: String, _ f: @escaping (inout Composition, UUID) throws -> Void) {
        let ids = selection
        editComp(label) { c in for id in ids { try f(&c, id) } }
    }

    /// The selected layers, or everything under the playhead.
    func split() {
        editComp("Split") { c in
            var new: Set<UUID> = []
            let hit = selection.isEmpty ? Set(c.layers.filter { $0.contains(Double(playhead)) && $0.startFrame < playhead && !$0.isLocked }.map(\.id)) : selection
            guard !hit.isEmpty else { throw TimelineError.outsideLayer }
            for id in hit { new.insert(try c.split(id, at: playhead)) }
            selection = new
        }
    }

    func toggleMarker() {
        editComp("Marker") { c in
            if let i = c.markers.firstIndex(where: { $0.frame == playhead && $0.kind == .user }) { c.markers.remove(at: i) } else { c.markers.append(Marker(frame: playhead)) }
        }
    }

    func loopFromHere() {
        let end = comp.durationFrames - 1
        guard playhead < end else { return }
        loopRange = playhead...max(playhead + 1, min(loopRange?.upperBound ?? end, end)); isLooping = true
    }
    func loopToHere() {
        let start = loopRange?.lowerBound ?? 0
        guard playhead > start else { return }
        loopRange = start...playhead; isLooping = true
    }

    // MARK: Layout

    enum Alignment: CaseIterable {
        case left, centerX, right, top, centerY, bottom
        var title: String { switch self { case .left: "Left"; case .centerX: "Centre"; case .right: "Right"; case .top: "Top"; case .centerY: "Middle"; case .bottom: "Bottom" } }
        var icon: String {
            switch self { case .left: "align.horizontal.left"; case .centerX: "align.horizontal.center"; case .right: "align.horizontal.right"; case .top: "align.vertical.top"; case .centerY: "align.vertical.center"; case .bottom: "align.vertical.bottom" }
        }
    }

    /// Axis-aligned bounds of a layer on screen right now, in composition pixels.
    func bounds(_ id: UUID) -> CGRect? {
        guard let l = FrameEvaluator(project: project).evaluate(comp, frame: Double(playhead)).layers.first(where: { $0.layer.id == id }), let m = l.matrices.first else { return nil }
        let p = [(0.0, 0.0), (l.contentWidth, 0), (0, l.contentHeight), (l.contentWidth, l.contentHeight)].map { m.apply($0.0, $0.1) }
        let x = p.map(\.x), y = p.map(\.y)
        return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
    }

    /// Lines the selected layers up with the frame.
    func align(_ a: Alignment) {
        let boxes = selection.compactMap { id in bounds(id).map { (id, $0) } }, w = Double(comp.width), h = Double(comp.height)
        beginGesture()
        for (id, b) in boxes {
            guard let l = comp.layer(id) else { continue }
            let f = Double(playhead - l.startFrame)
            switch a {
            case .left, .centerX, .right:
                let d = a == .left ? -b.minX : a == .right ? w - b.maxX : w / 2 - b.midX
                set(.transform(.positionX), on: id, to: l.transform.positionX.value(at: f) + d)
            default:
                let d = a == .top ? -b.minY : a == .bottom ? h - b.maxY : h / 2 - b.midY
                set(.transform(.positionY), on: id, to: l.transform.positionY.value(at: f) + d)
            }
        }
        endGesture("Align")
    }

    /// Even spacing between the centres of three or more layers.
    func distribute(horizontally: Bool) {
        let boxes = selection.compactMap { id in bounds(id).map { (id: id, mid: horizontally ? $0.midX : $0.midY) } }.sorted { $0.mid < $1.mid }
        guard boxes.count > 2 else { return }
        let step = (boxes.last!.mid - boxes[0].mid) / Double(boxes.count - 1), p: TransformProperty = horizontally ? .positionX : .positionY
        beginGesture()
        for (i, b) in boxes.enumerated() {
            guard let l = comp.layer(b.id) else { continue }
            set(.transform(p), on: b.id, to: l.transform[p].value(at: Double(playhead - l.startFrame)) + boxes[0].mid + step * Double(i) - b.mid)
        }
        endGesture("Distribute")
    }
}
