import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

enum EditorTab: String, CaseIterable, Identifiable {
    case add, properties, effects, color, graph, audio, tools, scene, assistant
    var id: String { rawValue }
    var title: String {
        switch self { case .properties: "Edit"; case .scene: "3D"; case .assistant: "AI"; default: rawValue.capitalized }
    }
    var icon: String {
        switch self {
        case .add: "plus.square"
        case .properties: "slider.horizontal.3"
        case .effects: "sparkles"
        case .color: "camera.filters"
        case .graph: "point.topleft.down.to.point.bottomright.curvepath"
        case .audio: "waveform"
        case .tools: "wrench.and.screwdriver"
        case .scene: "cube.transparent"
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
    @State private var importingAnimation = false
    @State private var shareStart: Double?
    // The arrangement is remembered between launches.
    @AppStorage("layout.assets") private var showAssets = true
    @AppStorage("layout.inspector") private var showInspector = true
    @AppStorage("layout.inspectorLeft") private var inspectorLeft = false
    @AppStorage("layout.timeline") private var timelineShare = 0.42
    @AppStorage("layout.preview") private var previewShare = 0.36
    @AppStorage("layout.portraitTimeline") private var portraitTimeline = 0.26

    init(session: ProjectSession, initial: EditorTab, quick: Bool) { self.session = session; _tab = State(initialValue: initial); self.quick = quick }

    /// Standard Editing leaves out the specialist panels.
    private var tabs: [EditorTab] { quick ? [.add, .properties, .effects, .audio, .tools, .assistant] : EditorTab.allCases }

    var body: some View {
        GeometryReader { g in
            if g.size.width > g.size.height && g.size.width > 640 { landscape(g.size) } else { portrait(g.size) }
        }
        .background(Theme.background)
        .background { shortcuts }
        .navigationTitle(session.project.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button("AI Auto Editor", systemImage: "wand.and.stars") { model.path.append(.autoEdit) }
                    Button("ZMF EditDNA", systemImage: "waveform.badge.magnifyingglass") { model.path.append(.reference) }
                    Button("Compositions", systemImage: "rectangle.3.group") { model.path.append(.compositions) }
                    Button("Media browser", systemImage: "photo.on.rectangle") { model.path.append(.assets) }
                    Divider()
                    if let u = (try? Exchange.animationJSON(session.comp)).flatMap({ ProjectSession.share("\(session.project.name)-animation.json", $0) }) { ShareLink(item: u) { Label("Share animation as JSON", systemImage: "square.and.arrow.up") } }
                    Button("Import animation JSON", systemImage: "square.and.arrow.down") { importingAnimation = true }
                    Divider()
                    Toggle("Inspector on the left", isOn: $inspectorLeft)
                    Button("Reset layout", systemImage: "rectangle.3.group") { showAssets = true; showInspector = true; inspectorLeft = false; timelineShare = 0.42; previewShare = 0.36; portraitTimeline = 0.26 }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Project menu").accessibilityIdentifier("projectMenu")
                Button("Export") { session.pause(); exporting = true }.accessibilityIdentifier("export")
            }
        }
        .sheet(isPresented: $exporting) { ExportView(session: session) }
        .sheet(item: $session.editingExpression) { ExpressionEditor(session: session, target: $0) }
        .fileImporter(isPresented: $importingAnimation, allowedContentTypes: [.json]) { if case .success(let u) = $0 { session.importAnimation(u) } }
        .sessionChrome(session)
        .onChange(of: model.quality, initial: true) { _, q in if session.quality != q { session.quality = q } }
        .onDisappear { session.pause(); session.saveNow() }
    }

    private func portrait(_ s: CGSize) -> some View {
        VStack(spacing: 0) {
            CanvasView(session: session).frame(height: s.height * previewShare)
            TransportBar(session: session)
            TimelineView(session: session).frame(height: s.height * portraitTimeline)
            grip("Resize panels", $portraitTimeline, s.height, 0.12...(0.72 - previewShare), up: false)
            panel.frame(maxHeight: .infinity)
            tabBar
        }
    }

    private func landscape(_ s: CGSize) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 1) {
                if inspectorLeft { inspector(s) } else { assets(s) }
                VStack(spacing: 0) {
                    CanvasView(session: session)
                    HStack(spacing: 0) {
                        IconButton("Project panel", "sidebar.left", active: showAssets) { withAnimation { showAssets.toggle() } }
                        TransportBar(session: session)
                        IconButton("Inspector", "sidebar.right", active: showInspector) { withAnimation { showInspector.toggle() } }
                    }.background(Theme.panel)
                }
                if inspectorLeft { assets(s) } else { inspector(s) }
            }
            grip("Resize timeline", $timelineShare, s.height, 0.2...0.7, up: true)
            TimelineView(session: session).frame(height: s.height * timelineShare)
        }
    }

    @ViewBuilder private func assets(_ s: CGSize) -> some View { if showAssets { AssetList(session: session).frame(width: min(230, s.width * 0.24)).background(Theme.panel) } }
    @ViewBuilder private func inspector(_ s: CGSize) -> some View { if showInspector { VStack(spacing: 0) { tabBar; panel }.frame(width: min(360, s.width * 0.38)) } }

    /// A handle that changes the share of the height below (or above) it.
    private func grip(_ label: String, _ share: Binding<Double>, _ height: Double, _ range: ClosedRange<Double>, up: Bool) -> some View {
        Capsule().fill(.secondary).frame(width: 44, height: 4).frame(maxWidth: .infinity).frame(height: 14).background(Theme.panel).contentShape(Rectangle())
            .gesture(DragGesture(coordinateSpace: .global).onChanged { g in
                if shareStart == nil { shareStart = share.wrappedValue }
                share.wrappedValue = min(range.upperBound, max(range.lowerBound, (shareStart ?? 0) + (up ? -1 : 1) * g.translation.height / height))
            }.onEnded { _ in shareStart = nil }).accessibilityLabel(label)
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { t in
                Button { tab = t; model.tap() } label: {
                    VStack(spacing: 3) { Image(systemName: t.icon).font(.system(size: 16)).frame(height: 18); Text(t.title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7) }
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
            case .tools: ToolsPanel(session: session)
            case .scene: ScenePanel(session: session)
            case .assistant: AssistantPanel(session: session)
            }
        }
    }

    // MARK: Keyboard

    /// Invisible buttons are how SwiftUI offers shortcuts; iPadOS also lists them while Command is held.
    private var shortcuts: some View {
        Group {
            key("Play or pause", .space, []) { session.togglePlay() }
            key("Previous frame", .leftArrow, []) { session.seek(session.playhead - 1) }
            key("Next frame", .rightArrow, []) { session.seek(session.playhead + 1) }
            key("Back 10 frames", .leftArrow, .shift) { session.seek(session.playhead - 10) }
            key("Forward 10 frames", .rightArrow, .shift) { session.seek(session.playhead + 10) }
            key("Go to start", .home, []) { session.seek(0) }
            key("Go to end", .end, []) { session.seek(session.comp.durationFrames - 1) }
            key("Undo", "z", .command) { session.undo() }
            key("Redo", "z", [.command, .shift]) { session.redo() }
            key("Export", "m", .command) { session.pause(); exporting = true }
        }.background(Group {
            key("Split at playhead", "d", [.command, .shift]) { session.split() }
            key("Duplicate", "d", .command) { session.each("Duplicate") { try $0.duplicate($1) } }
            key("Delete", .delete, []) { session.each("Delete") { try $0.delete($1) }; session.selection = [] }
            key("Select all", "a", .command) { session.selection = Set(session.comp.layers.map(\.id)) }
            key("Set loop start", "b", []) { session.loopFromHere() }
            key("Set loop end", "n", []) { session.loopToHere() }
            key("Marker", "m", []) { session.toggleMarker() }
            key("Position", "p", []) { focus(.positionX) }
            key("Scale", "s", []) { focus(.scale) }
            key("Rotation", "r", []) { focus(.rotation) }
        }).background(Group {
            key("Opacity", "t", []) { focus(.opacity) }
            key("Assistant", "k", .command) { tab = .assistant }
        }).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }
    private func key(_ t: String, _ k: KeyEquivalent, _ m: EventModifiers, _ a: @escaping () -> Void) -> some View { Button(t, action: a).keyboardShortcut(k, modifiers: m) }
    /// Shows a property in the graph editor, like the single-letter keys of desktop tools.
    private func focus(_ p: TransformProperty) { session.focusedPath = .transform(p); tab = .graph }
}

/// Photos and Files buttons that hand back local file URLs.
struct MediaImportButtons: View {
    var multiple = true
    var types: [UTType] = [.movie, .image, .audio]
    var photos = true
    let onError: (String) -> Void
    let onPick: ([URL]) -> Void
    @State private var items: [PhotosPickerItem] = []
    @State private var files = false
    @State private var loading = false

    var body: some View {
        HStack {
            if photos { PhotosPicker(selection: $items, maxSelectionCount: multiple ? nil : 1, matching: types.contains(.image) ? .any(of: [.videos, .images]) : .videos) {
                Label("Photos", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
            } }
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
                    AddTile("Text", "textformat") { text = ""; writing = true }
                    AddTile("Rectangle", "rectangle") { session.addLayer("Rectangle", .shape(ShapeSpec(.rectangle))) }
                    AddTile("Ellipse", "circle") { session.addLayer("Ellipse", .shape(ShapeSpec(.ellipse))) }
                    AddTile("Star", "star") { session.addLayer("Star", .shape(ShapeSpec(.star))) }
                    AddTile("Triangle", "triangle") { session.addLayer("Triangle", .shape(ShapeSpec(.triangle))) }
                    AddTile("Solid", "square.fill") { session.addLayer("Solid", .solid(.purple)) }
                    AddTile("Adjustment", "circle.lefthalf.filled") { session.addLayer("Adjustment", .adjustment) }
                    AddTile("Null", "scope") { session.addLayer("Null", .null) }
                }
                Text("Particles").font(.subheadline.weight(.semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))], spacing: 8) {
                    ForEach(ParticleSpec.presets, id: \.preset) { p in AddTile(p.preset, "aqi.medium") { session.addLayer(p.preset, .particles(p)) } }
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
                        Image(systemName: a.kind.icon).foregroundStyle(Theme.accent).frame(width: 24)
                        VStack(alignment: .leading) { Text(a.name).font(.caption).lineLimit(1); Text(a.kind == .image ? "\(a.width)×\(a.height)" : a.kind == .model ? "3D model" : timecode(a.duration)).font(.caption2).foregroundStyle(.secondary) }
                        Spacer(); Image(systemName: "plus.circle").foregroundStyle(.secondary)
                    }.padding(8).background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).accessibilityLabel("Add \(a.name) to timeline")
            }
        }
    }
}

extension MediaKind {
    var icon: String { switch self { case .video: "film"; case .image: "photo"; case .audio: "music.note"; case .model: "cube" } }
}
