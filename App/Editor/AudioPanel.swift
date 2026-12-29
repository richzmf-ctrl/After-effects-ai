import SwiftUI
import ZMFCore

struct AudioPanel: View {
    let session: ProjectSession
    @State private var recorder = VoiceRecorder()
    @State private var take: URL?
    @State private var enhance = true

    private var audioLayers: [Layer] { session.comp.layers.filter { l in if case .audio = l.content { return true }; return session.project.asset(l.content.assetID)?.hasAudio == true } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                voiceover
                MediaImportButtons(types: [.audio], onError: { session.error = $0 }) { session.importFiles($0, addToTimeline: true) }
                if let n = session.notice { Text(n).font(.footnote).foregroundStyle(.secondary) }
                ForEach(audioLayers) { track($0) }
                if audioLayers.isEmpty { Text("Music, voiceover and clips with sound appear here.").font(.footnote).foregroundStyle(.secondary) }
            }.padding(12)
        }.onDisappear { if recorder.isRecording { take = recorder.stop() } }
    }

    private var voiceover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Voiceover").font(.headline)
            if let take, !recorder.isRecording {
                Text("Recorded \(timecode(recorder.elapsed)). It will start at the playhead (\(timecode(session.time))).").font(.footnote)
                Toggle("Clean up voice (rumble filter, noise gate, EQ, compression)", isOn: $enhance).font(.footnote)
                HStack {
                    Button("Add to timeline") { session.addVoiceover(take, enhance: enhance); self.take = nil }.buttonStyle(.borderedProminent)
                    Button("Discard", role: .destructive) { try? FileManager.default.removeItem(at: take); self.take = nil }.buttonStyle(.bordered)
                }
            } else {
                HStack {
                    Button {
                        if recorder.isRecording { take = recorder.stop() } else {
                            session.pause()
                            Task {
                                guard await VoiceRecorder.requestPermission() else { session.error = "Microphone access is off. Turn it on in Settings > Privacy & Security > Microphone."; return }
                                do { try recorder.start() } catch { session.error = error.localizedDescription }
                            }
                        }
                    } label: { Label(recorder.isRecording ? "Stop" : "Record", systemImage: recorder.isRecording ? "stop.fill" : "mic.fill") }
                        .buttonStyle(.borderedProminent).tint(recorder.isRecording ? .red : Theme.accent).accessibilityIdentifier("record")
                    if recorder.isRecording { Text(timecode(recorder.elapsed)).monospacedDigit(); ProgressView(value: recorder.level).tint(recorder.level > 0.95 ? .red : .green) }
                }
            }
        }.card()
    }

    private func track(_ l: Layer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(l.name, systemImage: Theme.icon(l)).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                IconButton(l.isMuted ? "Unmute" : "Mute", l.isMuted ? "speaker.slash.fill" : "speaker.wave.2") { session.editLayer(l.id, "Mute") { $0.isMuted.toggle() } }
            }
            PropertyRow(session: session, layer: l, path: .volume, title: "Volume", unit: "%", range: 0...200)
            fade("Fade in", l, \.fadeInFrames); fade("Fade out", l, \.fadeOutFrames)
            if case .audio = l.content {
                Toggle("Voiceover track", isOn: layerBinding(session, l, "Voiceover", \.isVoiceover))
                if !l.isVoiceover {
                    Toggle("Lower during voiceover", isOn: layerBinding(session, l, "Ducking", \.ducksUnderVoice))
                    Button { session.detectBeats(l) } label: { Label("Detect beats and drops", systemImage: "metronome") }.buttonStyle(.bordered)
                }
            }
        }.card()
    }

    private func fade(_ t: String, _ l: Layer, _ k: WritableKeyPath<Layer, Int>) -> some View {
        let c = session.comp
        return ValueRow(title: t, unit: " s", value: c.seconds(Double(l[keyPath: k])), range: 0...max(0.1, min(10, c.seconds(Double(l.durationFrames)))), onBegin: { session.beginGesture() },
                        onChange: { v in session.editLayer(l.id, t) { $0[keyPath: k] = max(0, c.frame(v)) } }, onEnd: { session.endGesture(t) })
    }
}

struct AssistantPanel: View {
    let session: ProjectSession
    @State private var text = ""
    @State private var log: [(ask: String, answer: String)] = []
    @State private var busy = false
    private let ideas = ["Add velocity", "Make the velocity smoother", "Add motion blur", "Add a shake on every drop", "Make the coloring look like the reference", "Add zoom transitions", "Create a cinematic ending", "Lower the music when I talk"]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if log.isEmpty { Text("Describe a change. Everything runs on this device and can be undone.").font(.footnote).foregroundStyle(.secondary) }
                    ForEach(log.indices, id: \.self) { i in
                        Text(log[i].ask).font(.subheadline).padding(10).background(Theme.accent.opacity(0.25), in: RoundedRectangle(cornerRadius: 12)).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(log[i].answer).font(.subheadline).padding(10).background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
                    }
                }.padding(12)
            }.defaultScrollAnchor(.bottom)
            ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(ideas, id: \.self) { i in Button(i) { send(i) }.buttonStyle(.bordered).controlSize(.small) } }.padding(.horizontal, 10) }.frame(height: 40)
            HStack {
                TextField("Ask for an edit", text: $text).textFieldStyle(.roundedBorder).onSubmit { send(text) }.accessibilityIdentifier("assistantField")
                IconButton("Send", "arrow.up.circle.fill") { send(text) }.disabled(text.isEmpty || busy)
            }.padding(8)
        }
    }

    private func send(_ s: String) {
        let q = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        text = ""; busy = true
        Task { await session.ask(q); log.append((q, session.notice ?? "")); busy = false }
    }
}
