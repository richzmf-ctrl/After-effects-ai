import SwiftUI
import UIKit
import ZMFCore

enum Workspace: String, CaseIterable, Identifiable, Hashable {
    case projects, reference, motion, quick, compositions, effects, plugins, graph, color, audio, space3D, models, presets, styles, assets, queue, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .projects: "Projects"
        case .reference: "AI Reference Editor"
        case .motion: "Motion Editor"
        case .quick: "Quick Editor"
        case .compositions: "Compositions"
        case .effects: "Effects Library"
        case .plugins: "Plugin Library"
        case .graph: "Graph Editor"
        case .color: "Color Grading"
        case .audio: "Audio Studio"
        case .space3D: "3D Workspace"
        case .models: "AI Model Manager"
        case .presets: "Preset Library"
        case .styles: "Style Library"
        case .assets: "Asset Manager"
        case .queue: "Render Queue"
        case .settings: "Settings"
        }
    }
    var icon: String {
        switch self {
        case .projects: "folder"
        case .reference: "wand.and.stars"
        case .motion: "square.stack.3d.up"
        case .quick: "bolt"
        case .compositions: "rectangle.3.group"
        case .effects: "sparkles"
        case .plugins: "puzzlepiece.extension"
        case .graph: "point.topleft.down.to.point.bottomright.curvepath"
        case .color: "camera.filters"
        case .audio: "waveform"
        case .space3D: "cube.transparent"
        case .models: "cpu"
        case .presets: "slider.horizontal.below.square.filled.and.square"
        case .styles: "paintpalette"
        case .assets: "photo.on.rectangle"
        case .queue: "film.stack"
        case .settings: "gearshape"
        }
    }
    /// These act on an open project.
    var needsProject: Bool { [.motion, .quick, .compositions, .graph, .color, .audio, .assets].contains(self) }
    var plannedVersion: String? { self == .space3D ? "0.4.0" : nil }
}

@MainActor @Observable final class AppModel {
    var projects: [ProjectSummary] = []
    var styles: [EditStyle] = []
    var presets: [EffectPreset] = []
    var session: ProjectSession?
    var path: [Workspace] = []
    var alert: String?
    let queue = RenderQueue()

    var quality: RenderQuality { didSet { UserDefaults.standard.set(quality.rawValue, forKey: "quality") } }
    var haptics: Bool { didSet { UserDefaults.standard.set(haptics, forKey: "haptics") } }

    init() {
        quality = RenderQuality(rawValue: UserDefaults.standard.object(forKey: "quality") as? Int ?? 1) ?? .balanced
        haptics = UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true
        try? FileManager.default.createDirectory(at: Self.styleFolder, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: ProjectStore.folder, withIntermediateDirectories: true)
        reload()
    }

    static var styleFolder: URL { URL.documentsDirectory.appendingPathComponent("Styles") }
    private static var presetFile: URL { URL.documentsDirectory.appendingPathComponent("presets.json") }

    func reload() {
        projects = ProjectStore.list()
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.styleFolder, includingPropertiesForKeys: nil)) ?? []
        styles = files.filter { EditStyle.readableExtensions.contains($0.pathExtension) }.compactMap { try? EditStyle.decode(Data(contentsOf: $0)) }.sorted { $0.name < $1.name }
        presets = (try? JSONDecoder().decode([EffectPreset].self, from: Data(contentsOf: Self.presetFile))) ?? []
    }

    /// Shows a failure instead of swallowing it.
    func attempt(_ work: () throws -> Void) { do { try work() } catch { alert = error.localizedDescription } }

    func newProject(name: String, width: Int, height: Int, fps: Double, seconds: Double, open workspace: Workspace) {
        attempt {
            let c = Composition(name: "Main", width: width, height: height, frameRate: fps, durationFrames: max(1, Int(seconds * fps)))
            try open(ProjectStore.create(Project(name: name.isEmpty ? "Untitled" : name, composition: c)), workspace)
        }
    }

    func open(_ url: URL, _ workspace: Workspace?) throws {
        session?.close()
        let s = try ProjectSession(package: url, quality: quality)
        session = s
        let target = workspace ?? (s.project.referenceAssetID != nil && s.project.main.layers.isEmpty ? .reference : .motion)
        path = [target]
        reload()
    }

    func delete(_ p: ProjectSummary) {
        attempt {
            if session?.package == p.url { session?.close(); session = nil }
            try FileManager.default.removeItem(at: p.url)
        }
        reload()
    }

    static func styleURL(_ s: EditStyle) -> URL { styleFolder.appendingPathComponent("\(s.id.uuidString).\(EditStyle.fileExtension)") }
    func save(_ s: EditStyle) { attempt { try s.encoded().write(to: Self.styleURL(s), options: .atomic) }; reload() }
    func delete(_ s: EditStyle) { attempt { try FileManager.default.removeItem(at: Self.styleURL(s)) }; reload() }

    func importStyle(_ url: URL) {
        attempt {
            let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
            var s = try EditStyle.decode(Data(contentsOf: url))
            if styles.contains(where: { $0.id == s.id }) { s.id = UUID() }
            save(s)
        }
    }

    func savePreset(_ p: EffectPreset) { presets.append(p); writePresets() }
    func deletePreset(_ p: EffectPreset) { presets.removeAll { $0.id == p.id }; writePresets() }
    private func writePresets() { attempt { try JSONEncoder().encode(presets).write(to: Self.presetFile, options: .atomic) } }

    /// Files opened from other apps.
    func openExternal(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case let e where ProjectArchive.readableExtensions.contains(e): attempt { try open(ProjectStore.importPackage(url), nil) }
        case let e where EditStyle.readableExtensions.contains(e): importStyle(url); path = [.styles]
        default: break
        }
    }

    func tap() { if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
}
