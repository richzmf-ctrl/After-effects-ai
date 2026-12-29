import SwiftUI
import ZMFCore

/// Measured clip tools, preview settings, history and backups.
struct ToolsPanel: View {
    @Bindable var session: ProjectSession
    @Environment(AppModel.self) private var model
    @State private var restoring: URL?
    @State private var showHistory = false
    @State private var showBackups = false

    private struct Tool { let task: AssistantTask, title: String, icon: String, note: String }
    private let tools = [
        Tool(task: .trackFace, title: "Follow face", icon: "face.dashed", note: "Keeps a face in frame with keyframes"),
        Tool(task: .trackSubject, title: "Follow subject", icon: "viewfinder", note: "Keeps the main subject in frame"),
        Tool(task: .stabilise, title: "Stabilise", icon: "hand.raised", note: "Measures and removes camera shake"),
        Tool(task: .removeBackground, title: "Cut out person", icon: "person.crop.rectangle", note: "Makes a matte with on-device segmentation"),
        Tool(task: .captions, title: "Captions", icon: "captions.bubble", note: "Speech to text layers, on this device"),
        Tool(task: .removeSilence, title: "Remove silence", icon: "waveform.slash", note: "Cuts pauses out of speech"),
        Tool(task: .detectBeats, title: "Mark beats", icon: "metronome", note: "Beat and drop markers from the music"),
        Tool(task: .enhanceVoice, title: "Clean up voice", icon: "mic.badge.plus", note: "Rumble filter, gate, EQ, compression"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(session.selection.isEmpty ? "Works on all clips. Select one to limit it." : "Works on the selected clip.").font(.footnote).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                    ForEach(tools, id: \.title) { t in
                        Button { session.use(t.task) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(t.title, systemImage: t.icon).font(.subheadline.weight(.semibold))
                                Text(t.note).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.leading).lineLimit(2, reservesSpace: true)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Theme.raised, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("tool-\(t.task.rawValue)")
                    }
                }
                attach
                if let n = session.notice { Text(n).font(.footnote).foregroundStyle(Theme.key) }
                preview; history; backups
            }.padding(12)
        }
        .confirmationDialog("Go back to this backup?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), titleVisibility: .visible, presenting: restoring) { u in
            Button("Restore") { session.restoreBackup(u) }
        } message: { _ in Text("You can undo this.") }
    }

    private var attach: some View {
        let clips = session.comp.layers.reversed().filter { if case .video = $0.content { true } else { false } }
        return Menu {
            if clips.isEmpty { Text("Add a video clip first") }
            ForEach(clips) { l in
                Menu(l.name) {
                    Button("Face") { session.attachSelection(to: l, face: true) }
                    Button("Subject") { session.attachSelection(to: l, face: false) }
                }
            }
        } label: { Label("Attach layer to a moving face or subject", systemImage: "scope").frame(maxWidth: .infinity) }.buttonStyle(.bordered).accessibilityIdentifier("attachTrack")
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Preview").font(.headline)
            Picker("Resolution", selection: $session.previewFraction) {
                Text("Auto").tag(Double?.none); Text("1/8").tag(Optional(0.125)); Text("1/4").tag(Optional(0.25)); Text("1/2").tag(Optional(0.5)); Text("Full").tag(Optional(1.0))
            }.pickerStyle(.segmented)
            Toggle("Play proxies", isOn: $session.usesProxies).font(.subheadline)
            Button { session.makeProxies() } label: { Label("Make proxies of large clips", systemImage: "square.and.arrow.down.on.square").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
            Text("Proxies are small copies for smooth playback. Exports always use the original files.").font(.caption).foregroundStyle(.secondary)
        }.card()
    }

    private var history: some View {
        DisclosureGroup("History", isExpanded: $showHistory) {
            let past = session.pastLabels, future = session.futureLabels
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(future.enumerated().reversed()), id: \.offset) { i, t in step(t, .secondary) { session.jump(i + 1) } }
                HStack { Image(systemName: "arrow.right"); Text(past.last ?? "Project opened") }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).padding(.vertical, 7)
                // Each row goes back to the state right after that edit.
                ForEach(Array(past.dropLast().enumerated().reversed()), id: \.offset) { i, t in step(t, .primary) { session.jump(-(past.count - 1 - i)) } }
                if !past.isEmpty { step("Project opened", .primary) { session.jump(-past.count) } }
            }
        }.card()
    }
    private func step(_ t: String, _ c: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(t).font(.subheadline).foregroundStyle(c).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 7).contentShape(Rectangle()) }.buttonStyle(.plain)
    }

    private var backups: some View {
        DisclosureGroup("Backups", isExpanded: $showBackups) {
            let list = ProjectStore.backups(session.package)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(list, id: \.url) { b in step(b.date.formatted(date: .abbreviated, time: .shortened), .primary) { restoring = b.url } }
                Text(list.isEmpty ? "The first backup is made with the next save." : "A copy is kept every five minutes while you edit, up to twelve.").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.card()
    }
}

/// Cameras, lights and 3D objects in one place.
struct ScenePanel: View {
    let session: ProjectSession
    @State private var writing = false
    @State private var text = ""

    private var camera: Layer? { session.comp.layers.last { if case .camera = $0.content { true } else { false } } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))], spacing: 8) {
                    AddTile("Camera", "video") { session.addLayer("Camera", .camera(CameraSpec())) }
                    AddTile("Light", "lightbulb") { session.addLayer("Light", .light(LightSpec(.point))) }
                    AddTile("Ambient light", "sun.max") { var s = LightSpec(.ambient); s.intensity = 0.4; session.addLayer("Ambient light", .light(s)) }
                    AddTile("3D text", "textformat.size.larger") { text = ""; writing = true }
                }
                MediaImportButtons(types: [.threeDContent, .usdz], photos: false, onError: { session.error = $0 }) { session.importFiles($0, addToTimeline: true) }
                Text("Models: USDZ, USD, OBJ, STL, PLY and Alembic.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Make layers 3D") { make3D() }.accessibilityIdentifier("make3D")
                    Button("Spread in depth") { spread() }
                }.buttonStyle(.bordered)
                Text("Both work on the selected layers, or on every picture layer when none is selected.").font(.caption).foregroundStyle(.secondary)
                if let camera {
                    Text("Camera moves").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))], spacing: 8) { ForEach(CameraMove.allCases, id: \.self) { m in Button(m.title) { session.editLayer(camera.id, "Camera: \(m.title)") { m.apply(to: &$0, compHeight: Double(session.comp.height)) } }.buttonStyle(.bordered).frame(maxWidth: .infinity) } }
                    Text("Each move writes keyframes over the camera's whole length. Fine-tune them under Properties or in the graph editor.").font(.caption).foregroundStyle(.secondary)
                } else { Text("Add a camera to fly through 3D layers. Without one, the view is fixed and centred.").font(.footnote).foregroundStyle(.secondary) }
            }.padding(12)
        }
        .alert("3D text", isPresented: $writing) {
            TextField("Text", text: $text)
            Button("Add") { if !text.isEmpty { var t = TextSpec(text); t.extrusion = 40; t.size = 160; session.addLayer(text, .text(t)); make3D(only: session.selection) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var pictures: Set<UUID> {
        if !session.selection.isEmpty { return session.selection }
        return Set(session.comp.layers.filter { switch $0.content { case .audio, .adjustment, .camera, .light, .null: false; default: true } }.map(\.id))
    }
    private func make3D(only: Set<UUID>? = nil) {
        let ids = only ?? pictures
        session.editComp("3D layers") { c in for i in c.layers.indices where ids.contains(c.layers[i].id) { c.layers[i].is3D = true } }
    }
    private func spread() {
        let ids = pictures
        session.editComp("Spread in depth") { c in
            let picked = c.layers.indices.filter { ids.contains(c.layers[$0].id) && !c.layers[$0].isLocked }
            // The bottom layer goes furthest away, like a paper theatre.
            for (n, i) in picked.enumerated() { c.layers[i].is3D = true; c.layers[i].transform.positionZ = AnimatedValue(Double(picked.count - 1 - n) * 250) }
        }
    }
}

struct AddTile: View {
    let title: String, icon: String, action: () -> Void
    init(_ title: String, _ icon: String, _ action: @escaping () -> Void) { self.title = title; self.icon = icon; self.action = action }
    var body: some View {
        Button(action: action) { VStack(spacing: 6) { Image(systemName: icon).font(.title3); Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.8) }.frame(maxWidth: .infinity, minHeight: 58).background(Theme.raised, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityIdentifier("add-\(title)")
    }
}
