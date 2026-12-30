import SwiftUI
import ZMFCore

/// Draws effects, looks and transitions on a small sample scene with the real renderer,
/// so every thumbnail shows exactly what the shader does.
@MainActor @Observable final class EffectPreviewer {
    static let shared = EffectPreviewer()
    private(set) var images: [String: UIImage] = [:]
    /// Short running previews of the transitions on screen.
    private(set) var loops: [String: [UIImage]] = [:]
    @ObservationIgnored private var renderer: CompositionRenderer?
    private struct Job { var key: String, project: Project, frames: [Double], loops = false }
    @ObservationIgnored private var queue: [Job] = []
    @ObservationIgnored private var busy = false

    /// A night sky, hills, a bright disc and lettering: something for blurs, glows, edges and colour to work on.
    private static let scene: (project: Project, layer: UUID) = {
        let w = 240, h = 160
        func shape(_ k: ShapeSpec.Kind, _ sw: Double, _ sh: Double, _ x: Double, _ y: Double, _ c: RGBA, _ rotation: Double = 0) -> Layer {
            var s = ShapeSpec(k); s.width = sw; s.height = sh; s.fill = c
            var l = Layer(name: "Shape", content: .shape(s), durationFrames: 60)
            l.transform.positionX = AnimatedValue(x); l.transform.positionY = AnimatedValue(y); l.transform.rotation = AnimatedValue(rotation)
            return l
        }
        var t = TextSpec("ZMF"); t.size = 46
        var text = Layer(name: "Text", content: .text(t), durationFrames: 60)
        text.transform.positionX = AnimatedValue(keyframes: [Keyframe(0, -14, .linear), Keyframe(59, 14, .linear)])
        var sun = shape(.ellipse, 46, 46, 62, -34, RGBA(1, 0.86, 0.55))
        sun.transform.positionX = AnimatedValue(keyframes: [Keyframe(0, 50, .linear), Keyframe(59, 78, .linear)])
        var c = Composition(name: "Sample", width: w, height: h, frameRate: 30, durationFrames: 60)
        c.layers = [Layer(name: "Sky", content: .solid(RGBA(0.16, 0.2, 0.42)), durationFrames: 60), shape(.rectangle, 260, 70, 0, 52, RGBA(0.75, 0.36, 0.42)), sun,
                    shape(.triangle, 170, 120, -70, 50, RGBA(0.12, 0.3, 0.34)), shape(.triangle, 150, 90, 66, 62, RGBA(0.08, 0.2, 0.26)), text]
        var p = Project(name: "Sample", composition: c)
        let id = p.precompose(Set(c.layers.map(\.id)), name: "Scene")!
        return (p, id)
    }()

    /// Values that show the effect clearly when its defaults are neutral.
    nonisolated static func typicalValues(_ d: EffectDescriptor) -> Effect {
        var e = d.make()
        for s in d.parameters where s.defaultValue == s.range.lowerBound || (s.defaultValue == 0 && s.range.lowerBound < 0) {
            guard ["amount", "intensity", "progress", "length", "radius", "amplitude", "angle", "strength", "exposure", "saturation", "temperature"].contains(s.id) else { continue }
            e.parameters[s.id] = AnimatedValue(s.range.lowerBound + (s.range.upperBound - s.range.lowerBound) * (d.isTransition ? 0.45 : 0.6))
        }
        return e
    }
    /// The same with distances for the tiny sample; the defaults are chosen for full-size footage.
    static func typical(_ d: EffectDescriptor) -> Effect {
        var e = typicalValues(d)
        for s in d.parameters where s.isLength { if let v = e.parameters[s.id] { e.parameters[s.id] = AnimatedValue(v.value(at: 0) * 0.35) } }
        return e
    }

    func request(_ key: String, _ effects: [Effect], frame: Double = 22) {
        guard images[key] == nil, !queue.contains(where: { $0.key == key }) else { return }
        var p = Self.scene.project
        if let i = p.main.index(of: Self.scene.layer) { p.main.layers[i].effects = effects }
        queue.append(Job(key: key, project: p, frames: [frame])); pump()
    }

    /// The night scene cut against a bright day, for transitions.
    private static let pair: (project: Project, first: UUID, second: UUID) = {
        var p = scene.project
        func shape(_ k: ShapeSpec.Kind, _ w: Double, _ h: Double, _ x: Double, _ y: Double, _ c: RGBA) -> Layer {
            var s = ShapeSpec(k); s.width = w; s.height = h; s.fill = c
            var l = Layer(name: "Shape", content: .shape(s), startFrame: 30, durationFrames: 30)
            l.transform.positionX = AnimatedValue(x); l.transform.positionY = AnimatedValue(y)
            return l
        }
        let day = [Layer(name: "Sky", content: .solid(RGBA(0.98, 0.8, 0.55)), startFrame: 30, durationFrames: 30), shape(.rectangle, 260, 60, 0, 56, RGBA(0.2, 0.55, 0.6)),
                   shape(.ellipse, 60, 60, -58, -26, RGBA(1, 0.97, 0.9)), shape(.rectangle, 26, 96, 28, 6, RGBA(0.86, 0.34, 0.3)), shape(.rectangle, 30, 66, 60, 20, RGBA(0.93, 0.5, 0.36)), shape(.rectangle, 24, 82, 92, 12, RGBA(0.7, 0.26, 0.34))]
        p.main.layers += day
        let second = p.precompose(Set(day.map(\.id)), name: "Day")!
        p.main.layers[p.main.index(of: scene.layer)!].durationFrames = 30
        return (p, scene.layer, second)
    }()
    static let loopFrames = Array(stride(from: 20.0, through: 42, by: 2))

    static func sample(_ t: TransitionPreset) -> Project {
        var p = pair.project
        try? TransitionBuilder.apply(t.kind, to: &p.main, outgoing: pair.first, incoming: pair.second, frames: 18, angle: t.angle, strength: t.strength)
        return p
    }

    func request(_ t: TransitionPreset) {
        let key = "transition." + t.name
        guard loops[key] == nil, !queue.contains(where: { $0.key == key }) else { return }
        queue.append(Job(key: key, project: Self.sample(t), frames: Self.loopFrames, loops: true)); pump()
    }
    /// Frees the pictures of a tile that has scrolled away.
    func release(_ t: TransitionPreset) {
        let key = "transition." + t.name
        queue.removeAll { $0.key == key }; loops[key] = nil
    }

    /// One picture of a running preview; nothing is stored.
    func still(_ effects: [Effect], frame: Double) async -> UIImage? {
        var p = Self.scene.project
        if let i = p.main.index(of: Self.scene.layer) { p.main.layers[i].effects = effects }
        return await draw(p, frame, scale: 1.6)
    }

    private func draw(_ p: Project, _ frame: Double, scale: Double) async -> UIImage? {
        if renderer == nil { renderer = try? CompositionRenderer(package: FileManager.default.temporaryDirectory) }
        let s = RenderSettings(scale: scale, motionBlurSamples: 6, flow: .fast)
        guard let f = try? await renderer?.render(p, p.main, frame: frame, settings: s) else { return nil }
        return f.cgImage().map { UIImage(cgImage: $0) }
    }

    /// Newest requests first: they are the rows on screen.
    private func pump() {
        guard !busy, let job = queue.popLast() else { return }
        busy = true
        Task {
            var made: [UIImage] = []
            for f in job.frames { if let i = await draw(job.project, f, scale: 1) { made.append(i) } }
            if job.loops { loops[job.key] = made } else { images[job.key] = made.first }
            busy = false; pump()
        }
    }
}

struct EffectThumbnail: View {
    let key: String, effects: [Effect]
    var body: some View {
        PreviewImage(image: EffectPreviewer.shared.images[key]).onAppear { EffectPreviewer.shared.request(key, effects) }
    }
}

/// Plays the transition over and over; stands still in the middle of it when motion is reduced.
struct TransitionThumbnail: View {
    let preset: TransitionPreset
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let loop = EffectPreviewer.shared.loops["transition." + preset.name] ?? []
        SwiftUI.TimelineView(.animation(minimumInterval: 1 / 14, paused: still || loop.isEmpty)) { t in
            PreviewImage(image: loop.isEmpty ? nil : loop[still ? loop.count / 2 : step(t.date, loop.count)])
        }
        .onAppear { EffectPreviewer.shared.request(preset) }.onDisappear { EffectPreviewer.shared.release(preset) }
    }
    /// Rests on the first and last picture before starting again.
    private func step(_ d: Date, _ n: Int) -> Int { min(max(Int(d.timeIntervalSinceReferenceDate * 14) % (n + 12) - 5, 0), n - 1) }
}

private struct PreviewImage: View {
    let image: UIImage?
    var body: some View {
        ZStack {
            Theme.raised
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .aspectRatio(1.5, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
    }
}

/// Description, settings and a running preview of one effect.
struct EffectDetail: View {
    let effect: EffectDescriptor
    var apply: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        NavigationStack {
            List {
                ZStack { Theme.raised; if let image { Image(uiImage: image).resizable().scaledToFit() } }.aspectRatio(1.5, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10)).listRowInsets(.init())
                Text(effect.summary)
                LabeledContent("Suite", value: effect.suite); LabeledContent("Category", value: effect.category)
                if effect.needs != .nothing { Text(need).font(.footnote).foregroundStyle(.secondary) }
                Section("Settings, all keyframeable") {
                    ForEach(effect.parameters) { p in LabeledContent(p.title, value: "\(p.range.lowerBound.formatted()) to \(p.range.upperBound.formatted())\(p.isLength ? " px" : "")") }
                }
            }
            .navigationTitle(effect.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if let apply { ToolbarItem(placement: .confirmationAction) { Button("Add") { apply(); dismiss() } } }
            }
            .task {
                let e = [EffectPreviewer.typical(effect)]
                var f = 0.0
                while !Task.isCancelled {
                    image = await EffectPreviewer.shared.still(e, frame: f)
                    f = f >= 58 ? 0 : f + 2
                    try? await Task.sleep(for: .milliseconds(45))
                }
            }
        }
    }
    private var need: String {
        switch effect.needs {
        case .motion: "Follows the real movement in the picture, measured with optical flow."
        case .neighbours: "Compares each frame with the ones before and after it."
        case .lut: "Uses a .cube file that you import."
        case .nothing: ""
        }
    }
}
