import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var creating: Workspace?
    @State private var importing = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("The Ultimate Editing Update").font(.subheadline).foregroundStyle(.secondary)
                    hero("Make an edit", "Pick clips, a song and a style. You get a finished timeline that you can change.", "wand.and.stars", [Color(red: 0.62, green: 0.2, blue: 0.62), Color(red: 0.3, green: 0.13, blue: 0.45)]) { creating = .autoEdit }.accessibilityIdentifier("autoEdit")
                    hero("Recreate an edit", "Measure the cuts, motion, colour and beats of a finished video and rebuild them with your footage.", "waveform.badge.magnifyingglass", [Color(red: 0.36, green: 0.2, blue: 0.72), Color(red: 0.2, green: 0.13, blue: 0.4)]) { creating = .reference }.accessibilityIdentifier("recreate")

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
                                    Image(systemName: w.icon).font(.title2).foregroundStyle(Theme.accent)
                                    Text(w.title).font(.caption).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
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
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zmfproject, .zmfstyle, .zmfpreset]) { if case .success(let u) = $0 { model.openExternal(u) } }
        .alert("Something went wrong", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) { Button("OK") {} } message: { Text(model.alert ?? "") }
    }

    private func hero(_ title: String, _ text: String, _ icon: String, _ colors: [Color], _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Label(title, systemImage: icon).font(.title2.bold())
                Text(text).font(.subheadline).opacity(0.85).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(18)
            .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18)).foregroundStyle(.white)
        }.buttonStyle(.plain)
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
        case .effects: EffectsLibraryView()
        case .models: ModelManagerView()
        case .presets: PresetLibraryView()
        case .styles: StyleWorkshopView()
        case .queue: RenderQueueView()
        case .settings: SettingsView()
        default:
            if let s = model.session {
                switch w {
                case .reference: ReferenceWorkflowView(session: s)
                case .autoEdit: AutoEditorView(session: s)
                case .visualEffects: EditorView(session: s, initial: .effects, quick: false)
                case .space3D: EditorView(session: s, initial: .scene, quick: false)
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

struct ProjectRow: View {
    @Environment(AppModel.self) private var model
    let project: ProjectSummary
    @State private var deleting = false
    @State private var renaming = false
    @State private var filing = false
    @State private var text = ""
    var body: some View {
        Button { model.attempt { try model.open(project.url, nil) } } label: {
            HStack(spacing: 12) {
                Group {
                    if let i = UIImage(contentsOfFile: project.thumbnail.path) { Image(uiImage: i).resizable().scaledToFill() }
                    else { Image(systemName: project.isReference ? "waveform.badge.magnifyingglass" : "film").foregroundStyle(Theme.accent) }
                }.frame(width: 48, height: 48).background(Theme.raised).clipShape(RoundedRectangle(cornerRadius: 8))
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
            Button("Rename", systemImage: "pencil") { text = project.name; renaming = true }
            Menu("Folder", systemImage: "folder") {
                ForEach(Array(Set(ProjectStore.folders.values)).sorted(), id: \.self) { f in Button(f) { file(f) } }
                Button("New folder", systemImage: "folder.badge.plus") { text = ""; filing = true }
                if project.folder != nil { Button("Remove from folder") { file(nil) } }
            }
            Button("Duplicate", systemImage: "plus.square.on.square") { model.attempt { try ProjectStore.duplicate(project) }; model.reload() }
            ShareLink(item: project.url) { Label("Share project", systemImage: "square.and.arrow.up") }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
        }
        .alert("Rename project", isPresented: $renaming) {
            TextField("Name", text: $text)
            Button("Rename") { let n = text.trimmingCharacters(in: .whitespaces); if !n.isEmpty { model.rename(project, to: n) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("New folder", isPresented: $filing) {
            TextField("Name", text: $text)
            Button("Move here") { let n = text.trimmingCharacters(in: .whitespaces); if !n.isEmpty { file(n) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(project.name)” and its imported media?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete", role: .destructive) { model.delete(project) } }
    }
    private func file(_ f: String?) { ProjectStore.folders[project.url.lastPathComponent] = f; model.reload() }
}

struct ProjectsView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var folder: String?
    var body: some View {
        let folders = Array(Set(model.projects.compactMap(\.folder))).sorted()
        ScrollView {
            LazyVStack(spacing: 8) {
                if !folders.isEmpty { Picker("Folder", selection: $folder) { Text("All projects").tag(String?.none); ForEach(folders, id: \.self) { Text($0).tag(Optional($0)) } }.frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(model.projects.filter { (folder == nil || $0.folder == folder) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }) { ProjectRow(project: $0) }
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
    private let formats: [(String, Int, Int)] = [("Vertical 9:16", 1080, 1920), ("Landscape 16:9", 1920, 1080), ("Square 1:1", 1080, 1080), ("Portrait 4:5", 1080, 1350), ("Photo 3:2", 1620, 1080), ("Cinematic 21:9", 2520, 1080), ("4K 16:9", 3840, 2160)]

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name).accessibilityIdentifier("projectName")
                if target == .autoEdit { Text("You choose the shape, length and style on the next screen.").font(.footnote).foregroundStyle(.secondary) }
                else if target != .reference {
                    Section("Format") {
                        Picker("Size", selection: $format) {
                            ForEach(formats.indices, id: \.self) { Text(formats[$0].0).tag($0) }
                            Text("Custom").tag(-1)
                        }
                        if format < 0 {
                            LabeledContent("Width") { TextField("Width", value: $customW, format: .number.grouping(.never)).multilineTextAlignment(.trailing).keyboardType(.numberPad) }
                            LabeledContent("Height") { TextField("Height", value: $customH, format: .number.grouping(.never)).multilineTextAlignment(.trailing).keyboardType(.numberPad) }
                        }
                        Picker("Frame rate", selection: $fps) { ForEach([24.0, 25, 30, 48, 50, 60, 120], id: \.self) { Text("\(Int($0)) fps").tag($0) } }
                        Stepper("Length: \(Int(seconds)) s", value: $seconds, in: 1...600)
                    }
                } else { Text("Size, frame rate and length are taken from the reference video.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle(target == .reference ? "Recreate an edit" : target == .autoEdit ? "Make an edit" : "New project").navigationBarTitleDisplayMode(.inline)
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
