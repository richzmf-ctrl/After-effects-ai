import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

enum EditorTab: String, CaseIterable, Identifiable {
    case add, properties, effects, color, graph, audio, assistant
    var id: String { rawValue }
    var title: String { self == .assistant ? "AI" : rawValue.capitalized }
    var icon: String {
        switch self {
        case .add: "plus.square"
        case .properties: "slider.horizontal.3"
        case .effects: "sparkles"
        case .color: "camera.filters"
        case .graph: "point.topleft.down.to.point.bottomright.curvepath"
        case .audio: "waveform"
        case .assistant: "bubble.left.and.text.bubble.right"
        }
    }
}

struct EditorView: View {
    @Bindable var session: ProjectSession
    @State var tab: EditorTab
    let quick: Bool
    @Environment(AppModel.self) private var model
    @State private var exporting = false
    @State private var showAssets = true
    @State private var showInspector = true
    @State private var timelineShare = 0.42
    @State private var shareStart: Double?

    init(session: ProjectSession, initial: EditorTab, quick: Bool) { self.session = session; _tab = State(initialValue: initial); self.quick = quick }

    /// The quick editor leaves out the specialist panels.
    private var tabs: [EditorTab] { quick ? [.add, .properties, .effects, .audio, .assistant] : EditorTab.allCases }

    var body: some View {
        GeometryReader { g in
            if g.size.width > g.size.height && g.size.width > 640 { landscape(g.size) } else { portrait(g.size) }
        }
        .background(Theme.background)
        .navigationTitle(session.project.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if session.project.referenceAssetID != nil { NavigationLink(value: Workspace.reference) { Image(systemName: "wand.and.stars") }.accessibilityLabel("Reference workflow") }
                Button("Export") { session.pause(); exporting = true }.accessibilityIdentifier("export")
            }
        }
        .sheet(isPresented: $exporting) { ExportView(session: session) }
        .sessionChrome(session)
        .onChange(of: model.quality, initial: true) { _, q in if session.quality != q { session.quality = q } }
        .onDisappear { session.pause(); session.saveNow() }
    }

    private var preview: some View {
        MetalPreview(frame: session.image, gpu: session.renderer.gpu)
            .accessibilityElement().accessibilityLabel("Preview").accessibilityIdentifier("preview")
            .onTapGesture { session.togglePlay() }
    }

    private func portrait(_ s: CGSize) -> some View {
        VStack(spacing: 0) {
            preview.frame(height: s.height * 0.36)
            TransportBar(session: session)
            TimelineView(session: session).frame(height: s.height * 0.26)
            panel.frame(maxHeight: .infinity)
            tabBar
        }
    }

    private func landscape(_ s: CGSize) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 1) {
                if showAssets { AssetList(session: session).frame(width: min(230, s.width * 0.24)).background(Theme.panel) }
                VStack(spacing: 0) {
                    preview
                    HStack(spacing: 0) {
                        IconButton("Project panel", "sidebar.left", active: showAssets) { withAnimation { showAssets.toggle() } }
                        TransportBar(session: session)
                        IconButton("Inspector", "sidebar.right", active: showInspector) { withAnimation { showInspector.toggle() } }
                    }.background(Theme.panel)
                }
                if showInspector { VStack(spacing: 0) { tabBar; panel }.frame(width: min(340, s.width * 0.36)) }
            }
            Capsule().fill(.secondary).frame(width: 44, height: 4).frame(maxWidth: .infinity).frame(height: 14).background(Theme.panel).contentShape(Rectangle())
                .gesture(DragGesture(coordinateSpace: .global).onChanged { g in
                    if shareStart == nil { shareStart = timelineShare }
                    timelineShare = min(0.7, max(0.2, shareStart! - g.translation.height / s.height))
                }.onEnded { _ in shareStart = nil }).accessibilityLabel("Resize timeline")
            TimelineView(session: session).frame(height: s.height * timelineShare)
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { t in
                Button { tab = t; model.tap() } label: {
                    VStack(spacing: 3) { Image(systemName: t.icon).font(.system(size: 16)); Text(t.title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7) }
                        .frame(maxWidth: .infinity, minHeight: 46).foregroundStyle(tab == t ? Theme.accent : .secondary).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("tab-\(t.rawValue)").accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }.background(Theme.panel)
    }

    @ViewBuilder private var panel: some View {
        Panel {
            switch tab {
            case .add: AddPanel(session: session)
            case .properties: PropertiesPanel(session: session)
            case .effects: EffectsPanel(session: session, colorOnly: false)
            case .color: EffectsPanel(session: session, colorOnly: true)
            case .graph: GraphEditorView(session: session)
            case .audio: AudioPanel(session: session)
            case .assistant: AssistantPanel(session: session)
            }
        }
    }
}

/// Photos and Files buttons that hand back local file URLs.
struct MediaImportButtons: View {
    var multiple = true
    var types: [UTType] = [.movie, .image, .audio]
    let onError: (String) -> Void
    let onPick: ([URL]) -> Void
    @State private var items: [PhotosPickerItem] = []
    @State private var files = false
    @State private var loading = false

    var body: some View {
        HStack {
            PhotosPicker(selection: $items, maxSelectionCount: multiple ? nil : 1, matching: types.contains(.image) ? .any(of: [.videos, .images]) : .videos) {
                Label("Photos", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
            }
            Button { files = true } label: { Label("Files", systemImage: "folder").frame(maxWidth: .infinity) }.accessibilityIdentifier("importFiles")
        }
        .buttonStyle(.bordered).disabled(loading).overlay { if loading { ProgressView() } }
        .fileImporter(isPresented: $files, allowedContentTypes: types, allowsMultipleSelection: multiple) {
            switch $0 { case .success(let u): if !u.isEmpty { onPick(u) }; case .failure(let e): onError(e.localizedDescription) }
        }
        .onChange(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            loading = true
            Task {
                var urls: [URL] = [], failed = 0
                for i in picked {
                    if i.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }), let m = try? await i.loadTransferable(type: PickedMovie.self) { urls.append(m.url) }
                    else if let m = try? await i.loadTransferable(type: PickedImage.self) { urls.append(m.url) } else { failed += 1 }
                }
                loading = false; items = []
                if failed > 0 { onError("\(failed) item(s) could not be loaded from Photos.") }
                if !urls.isEmpty { onPick(urls) }
            }
        }
    }
}

struct AddPanel: View {
    let session: ProjectSession
    @State private var text = ""
    @State private var writing = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MediaImportButtons(onError: { session.error = $0 }) { session.importFiles($0, addToTimeline: true) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))], spacing: 8) {
                    item("Text", "textformat") { text = ""; writing = true }
                    item("Rectangle", "rectangle") { session.addLayer("Rectangle", .shape(ShapeSpec(.rectangle))) }
                    item("Ellipse", "circle") { session.addLayer("Ellipse", .shape(ShapeSpec(.ellipse))) }
                    item("Star", "star") { session.addLayer("Star", .shape(ShapeSpec(.star))) }
                    item("Triangle", "triangle") { session.addLayer("Triangle", .shape(ShapeSpec(.triangle))) }
                    item("Solid", "square.fill") { session.addLayer("Solid", .solid(.purple)) }
                    item("Adjustment", "circle.lefthalf.filled") { session.addLayer("Adjustment", .adjustment) }
                    item("Null", "scope") { session.addLayer("Null", .null) }
                }
                if !session.project.assets.isEmpty { Text("Project media").font(.subheadline.weight(.semibold)); AssetList(session: session, embedded: true) }
            }.padding(12)
        }
        .alert("New text", isPresented: $writing) {
            TextField("Text", text: $text)
            Button("Add") { if !text.isEmpty { session.addLayer(text, .text(TextSpec(text))) } }
            Button("Cancel", role: .cancel) {}
        }
    }
    private func item(_ t: String, _ i: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { VStack(spacing: 6) { Image(systemName: i).font(.title3); Text(t).font(.caption) }.frame(maxWidth: .infinity, minHeight: 58).background(Theme.raised, in: RoundedRectangle(cornerRadius: 10)) }
            .buttonStyle(.plain).accessibilityIdentifier("add-\(t)")
    }
}

struct AssetList: View {
    let session: ProjectSession
    var embedded = false
    var body: some View {
        if embedded { rows } else {
            ScrollView { VStack(alignment: .leading, spacing: 8) { Text("Project").font(.headline); rows }.padding(10) }
                .overlay { if session.project.assets.isEmpty { Text("Imported media appears here.").font(.caption).foregroundStyle(.secondary) } }
        }
    }
    private var rows: some View {
        LazyVStack(spacing: 6) {
            ForEach(session.project.assets) { a in
                Button { session.add(a) } label: {
                    HStack {
                        Image(systemName: a.kind == .video ? "film" : a.kind == .image ? "photo" : "music.note").foregroundStyle(Theme.accent).frame(width: 24)
                        VStack(alignment: .leading) { Text(a.name).font(.caption).lineLimit(1); Text(a.kind == .image ? "\(a.width)×\(a.height)" : timecode(a.duration)).font(.caption2).foregroundStyle(.secondary) }
                        Spacer(); Image(systemName: "plus.circle").foregroundStyle(.secondary)
                    }.padding(8).background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).accessibilityLabel("Add \(a.name) to timeline")
            }
        }
    }
}
