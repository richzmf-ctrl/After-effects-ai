import SwiftUI
import UIKit
import ZMFCore

enum Workspace: String, CaseIterable, Identifiable, Hashable {
    case autoEdit, reference, quick, motion, graph, visualEffects, color, audio, space3D, queue, projects, compositions, assets, effects, presets, styles, models, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .autoEdit: "AI Auto Editor"
        case .reference: "ZMF EditDNA"
        case .quick: "Standard Editing"
        case .motion: "Motion Graphics"
        case .graph: "Animation"
        case .visualEffects: "Visual Effects"
        case .color: "Color Grading"
        case .audio: "Audio Editing"
        case .space3D: "3D Compositing"
        case .queue: "Render Queue"
        case .projects: "Projects"
        case .compositions: "Compositions"
        case .assets: "Media Browser"
        case .effects: "Effects Library"
        case .presets: "Preset Library"
        case .styles: "Style Workshop"
        case .models: "AI Model Manager"
        case .settings: "Settings"
        }
    }
    var icon: String {
        switch self {
        case .autoEdit: "wand.and.stars"
        case .reference: "waveform.badge.magnifyingglass"
        case .quick: "bolt"
        case .motion: "square.stack.3d.up"
        case .graph: "point.topleft.down.to.point.bottomright.curvepath"
        case .visualEffects: "sparkles"
        case .color: "camera.filters"
        case .audio: "waveform"
        case .space3D: "cube.transparent"
        case .queue: "film.stack"
        case .projects: "folder"
        case .compositions: "rectangle.3.group"
        case .assets: "photo.on.rectangle"
        case .effects: "books.vertical"
        case .presets: "slider.horizontal.below.square.filled.and.square"
        case .styles: "paintpalette"
        case .models: "cpu"
        case .settings: "gearshape"
        }
    }
    /// These act on an open project.
    var needsProject: Bool { ![.projects, .effects, .presets, .styles, .models, .queue, .settings].contains(self) }
}

@MainActor @Observable final class AppModel {
    var projects: [ProjectSummary] = []
    var styles: [EditStyle] = []
    var presets: [EffectPreset] = []
    /// Graph curves saved by the user.
    var curves: [SavedCurve] = []
    var effectClipboard: [Effect] = []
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
        queue.restore()
    }

    static var styleFolder: URL { URL.documentsDirectory.appendingPathComponent("Styles") }
    private static var presetFile: URL { URL.documentsDirectory.appendingPathComponent("presets.json") }
    private static var curveFile: URL { URL.documentsDirectory.appendingPathComponent("curves.json") }

    func reload() {
        projects = ProjectStore.list()
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.styleFolder, includingPropertiesForKeys: nil)) ?? []
        styles = files.filter { EditStyle.readableExtensions.contains($0.pathExtension) }.compactMap { try? EditStyle.decode(Data(contentsOf: $0)) }.sorted { $0.name < $1.name }
        presets = (try? JSONDecoder().decode([EffectPreset].self, from: Data(contentsOf: Self.presetFile))) ?? []
        curves = (try? JSONDecoder().decode([SavedCurve].self, from: Data(contentsOf: Self.curveFile))) ?? []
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
        let empty = s.project.main.layers.isEmpty
        let target = workspace ?? (empty && s.project.referenceAssetID != nil ? .reference : .motion)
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

    func rename(_ p: ProjectSummary, to name: String) {
        // An open project would overwrite a change made behind its back.
        if let session, session.package == p.url { session.edit("Rename project") { $0.name = name }; session.saveNow() } else { attempt { try ProjectStore.rename(p, to: name) } }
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

    /// Reads a .zmfpreset file and keeps it in the library.
    @discardableResult func importPreset(_ url: URL) -> EffectPreset? {
        var out: EffectPreset?
        attempt {
            let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
            var p = try Exchange.decodePreset(Data(contentsOf: url))
            p.id = UUID()
            savePreset(p); out = p
        }
        return out
    }
    func saveCurve(_ c: SavedCurve) { curves.append(c); writeCurves() }
    func deleteCurve(_ c: SavedCurve) { curves.removeAll { $0.id == c.id }; writeCurves() }
    private func writeCurves() { attempt { try JSONEncoder().encode(curves).write(to: Self.curveFile, options: .atomic) } }

    /// Files opened from other apps.
    func openExternal(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case let e where ProjectArchive.readableExtensions.contains(e): attempt { try open(ProjectStore.importPackage(url), nil) }
        case let e where EditStyle.readableExtensions.contains(e): importStyle(url); path = [.styles]
        case "zmfpreset": importPreset(url); path = [.presets]
        case "zmfdna":
            guard let session else { alert = "Open a project first, then import the EditDNA file there."; return }
            session.importDNA(url); path = [.reference]
        default: break
        }
    }

    func tap() { if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
}
