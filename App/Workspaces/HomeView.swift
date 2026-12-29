import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var creating: Workspace?
    @State private var importing = false

    private let recreate = ["Import a reference edit", "Measure its cuts, motion, colour and beats", "Rebuild it with your own footage"]

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Button { creating = .reference } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Recreate an edit", systemImage: "wand.and.stars").font(.title2.bold())
                            ForEach(Array(recreate.enumerated()), id: \.offset) { i, t in Text("\(i + 1). \(t)").font(.subheadline).opacity(0.85) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(18)
                        .background(LinearGradient(colors: [Color(red: 0.36, green: 0.2, blue: 0.72), Color(red: 0.2, green: 0.13, blue: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18))
                        .foregroundStyle(.white)
                    }.buttonStyle(.plain).accessibilityIdentifier("recreate")

                    HStack {
                        Button { creating = .motion } label: { Label("New project", systemImage: "plus").frame(maxWidth: .infinity) }.accessibilityIdentifier("newProject")
                        Button { importing = true } label: { Label("Open", systemImage: "folder").frame(maxWidth: .infinity) }
                    }.buttonStyle(.bordered).controlSize(.large)

                    if !model.projects.isEmpty {
                        Text("Recent").font(.headline)
                        ForEach(model.projects.prefix(4)) { ProjectRow(project: $0) }
                    }
                    Text("Workspaces").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
                        ForEach(Workspace.allCases) { w in
                            Button { open(w) } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: w.icon).font(.title2).foregroundStyle(w.plannedVersion == nil ? Theme.accent : .secondary)
                                    Text(w.title).font(.caption).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                                    if let v = w.plannedVersion { Text("Planned \(v)").font(.caption2).foregroundStyle(.secondary) }
                                }.frame(maxWidth: .infinity, minHeight: 92).padding(8).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                            }.buttonStyle(.plain).accessibilityIdentifier("workspace-\(w.rawValue)")
                        }
                    }
                }.padding()
            }
            .background(Theme.background)
            .navigationTitle("ZMF AfterFX Studio")
            .navigationDestination(for: Workspace.self) { destination($0) }
            .onAppear { model.reload() }
        }
        .sheet(item: $creating) { NewProjectView(target: $0) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zmfproject, .zmfstyle]) { if case .success(let u) = $0 { model.openExternal(u) } }
        .alert("Something went wrong", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) { Button("OK") {} } message: { Text(model.alert ?? "") }
    }

    private func open(_ w: Workspace) {
        if w == .reference, model.session == nil { creating = .reference }
        else if w.needsProject, model.session == nil {
            // Continue the latest project, or start one.
            if let p = model.projects.first { model.attempt { try model.open(p.url, w) } } else { creating = w }
        } else { model.path = [w] }
    }

    @ViewBuilder private func destination(_ w: Workspace) -> some View {
        switch w {
        case .projects: ProjectsView()
        case .effects: EffectsLibraryView(bySuite: false)
        case .plugins: EffectsLibraryView(bySuite: true)
        case .space3D: PlannedView(workspace: w, detail: "3D objects, cameras, lights and materials are planned. The 2D compositor already supports parenting, null objects and nested compositions.")
        case .models: ModelManagerView()
        case .presets: PresetLibraryView()
        case .styles: StyleLibraryView()
        case .queue: RenderQueueView()
        case .settings: SettingsView()
        default:
            if let s = model.session {
                switch w {
                case .reference: ReferenceWorkflowView(session: s)
                case .compositions: CompositionsView(session: s)
                case .assets: AssetManagerView(session: s)
                case .quick: EditorView(session: s, initial: .add, quick: true)
                case .graph: EditorView(session: s, initial: .graph, quick: false)
                case .color: EditorView(session: s, initial: .color, quick: false)
                case .audio: EditorView(session: s, initial: .audio, quick: false)
                default: EditorView(session: s, initial: .properties, quick: false)
                }
            } else { ContentUnavailableView("No project open", systemImage: "folder", description: Text("Create or open a project first.")) }
        }
    }
}

struct PlannedView: View {
    let workspace: Workspace, detail: String
    var body: some View {
        ContentUnavailableView { Label("\(workspace.title) isn't available yet", systemImage: workspace.icon) } description: { Text("Planned for version \(workspace.plannedVersion ?? "a later release"). \(detail)") }
            .background(Theme.background).navigationTitle(workspace.title)
    }
}

struct ProjectRow: View {
    @Environment(AppModel.self) private var model
    let project: ProjectSummary
    @State private var deleting = false
    var body: some View {
        Button { model.attempt { try model.open(project.url, nil) } } label: {
            HStack(spacing: 12) {
                Image(systemName: project.isReference ? "wand.and.stars" : "film").frame(width: 40, height: 40).background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(.body.weight(.medium)).lineLimit(1)
                    Text(project.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(project.modified, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
            }.padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Duplicate", systemImage: "plus.square.on.square") { model.attempt { try ProjectStore.duplicate(project) }; model.reload() }
            ShareLink(item: project.url) { Label("Share project", systemImage: "square.and.arrow.up") }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
        }
        .confirmationDialog("Delete “\(project.name)” and its imported media?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete", role: .destructive) { model.delete(project) } }
    }
}

struct ProjectsView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(model.projects.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { ProjectRow(project: $0) }
            }.padding()
        }
        .overlay { if model.projects.isEmpty { ContentUnavailableView("No projects yet", systemImage: "folder", description: Text("Projects you create appear here.")) } }
        .searchable(text: $search).background(Theme.background).navigationTitle("Projects")
    }
}

struct NewProjectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: Workspace
    @State private var name = ""
    @State private var format = 0
    @State private var fps = 30.0
    @State private var seconds = 15.0
    @State private var customW = 1080
    @State private var customH = 1350
    private let formats: [(String, Int, Int)] = [("Vertical 9:16", 1080, 1920), ("Landscape 16:9", 1920, 1080), ("Square 1:1", 1080, 1080), ("Portrait 4:5", 1080, 1350), ("Cinematic 21:9", 2520, 1080), ("4K 16:9", 3840, 2160)]

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name).accessibilityIdentifier("projectName")
                if target != .reference {
                    Section("Format") {
                        Picker("Size", selection: $format) {
                            ForEach(formats.indices, id: \.self) { Text(formats[$0].0).tag($0) }
                            Text("Custom").tag(-1)
                        }
                        if format < 0 {
                            LabeledContent("Width") { TextField("Width", value: $customW, format: .number.grouping(.never)).multilineTextAlignment(.trailing).keyboardType(.numberPad) }
                            LabeledContent("Height") { TextField("Height", value: $customH, format: .number.grouping(.never)).multilineTextAlignment(.trailing).keyboardType(.numberPad) }
                        }
                        Picker("Frame rate", selection: $fps) { ForEach([24.0, 25, 30, 50, 60, 120], id: \.self) { Text("\(Int($0)) fps").tag($0) } }
                        Stepper("Length: \(Int(seconds)) s", value: $seconds, in: 1...600)
                    }
                } else { Text("Size, frame rate and length are taken from the reference video.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle(target == .reference ? "Recreate an edit" : "New project").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let s = format < 0 ? (min(max(customW, 16), 7680) / 2 * 2, min(max(customH, 16), 7680) / 2 * 2) : (formats[format].1, formats[format].2)
                        dismiss()
                        model.newProject(name: name.trimmingCharacters(in: .whitespaces), width: s.0, height: s.1, fps: fps, seconds: seconds, open: target)
                    }.accessibilityIdentifier("create")
                }
            }
        }.presentationDetents([.medium, .large])
    }
}
