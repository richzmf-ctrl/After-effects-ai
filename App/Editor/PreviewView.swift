import MetalKit
import SwiftUI
import ZMFCore

/// Draws finished frames; all compositing happens in `CompositionRenderer`.
struct MetalPreview: UIViewRepresentable {
    let frame: RenderedFrame?
    let gpu: MetalContext

    @MainActor final class Coordinator: NSObject, MTKViewDelegate {
        var texture: MTLTexture?
        let gpu: MetalContext
        private var pipeline: MTLRenderPipelineState?
        init(_ g: MetalContext) {
            gpu = g
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = g.library.makeFunction(name: "blitVertex"); d.fragmentFunction = g.library.makeFunction(name: "blitFragment")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? g.device.makeRenderPipelineState(descriptor: d)
        }
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }
        func draw(in view: MTKView) {
            guard let t = texture, let pipeline, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let cb = gpu.queue.makeCommandBuffer(), let e = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
            let va = view.drawableSize.width / max(1, view.drawableSize.height), ta = Double(t.width) / Double(t.height)
            var fit = va > ta ? SIMD2<Float>(Float(ta / va), 1) : SIMD2<Float>(1, Float(va / ta))
            e.setRenderPipelineState(pipeline)
            e.setVertexBytes(&fit, length: 8, index: 0)
            e.setFragmentTexture(t, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
            cb.present(drawable); cb.commit()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(gpu) }
    func makeUIView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: gpu.device)
        v.colorPixelFormat = .bgra8Unorm
        v.clearColor = MTLClearColor(red: 0.055, green: 0.055, blue: 0.07, alpha: 1)
        v.isPaused = true; v.enableSetNeedsDisplay = true
        v.delegate = context.coordinator
        return v
    }
    func updateUIView(_ v: MTKView, context: Context) { context.coordinator.texture = frame?.texture; v.setNeedsDisplay() }
}

/// The viewer: two-finger zoom and pan, dragging the selected layer, its motion path, and mask drawing.
struct CanvasView: View {
    @Bindable var session: ProjectSession
    @State private var zoom = 1.0
    @State private var offset = CGSize.zero
    @State private var start: (zoom: Double, offset: CGSize)?
    @State private var outline: [CGPoint] = []
    @State private var dragFrom: (x: Double, y: Double)?

    var body: some View {
        GeometryReader { g in
            let c = session.comp, k = min(g.size.width / Double(c.width), g.size.height / Double(c.height))
            let frame = CGRect(x: (g.size.width - Double(c.width) * k) / 2, y: (g.size.height - Double(c.height) * k) / 2, width: Double(c.width) * k, height: Double(c.height) * k)
            ZStack {
                MetalPreview(frame: session.image, gpu: session.renderer.gpu)
                overlay(frame, k)
            }
            .scaleEffect(zoom).offset(offset)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { withAnimation { zoom = 1; offset = .zero } }
            .onTapGesture { if session.drawingMask == nil { session.togglePlay() } }
            .gesture(drag(frame, k))
            .simultaneousGesture(MagnifyGesture().onChanged { m in
                if start == nil { start = (zoom, offset) }
                guard let s = start else { return }
                zoom = min(8, max(0.5, s.zoom * m.magnification))
                // Keep the point between the fingers in place.
                let ax = (m.startAnchor.x - 0.5) * g.size.width, ay = (m.startAnchor.y - 0.5) * g.size.height, r = zoom / s.zoom
                offset = CGSize(width: ax - (ax - s.offset.width) * r, height: ay - (ay - s.offset.height) * r)
            }.onEnded { _ in start = nil })
        }
        .clipped().background(Theme.background)
        .accessibilityElement().accessibilityLabel("Preview").accessibilityIdentifier("preview").accessibilityAction { session.togglePlay() }
        .overlay(alignment: .topTrailing) { if zoom != 1 { Button("\(Int(zoom * 100))%") { withAnimation { zoom = 1; offset = .zero } }.font(.caption.monospacedDigit()).buttonStyle(.bordered).padding(6).accessibilityLabel("Reset zoom") } }
        .overlay(alignment: .top) { if session.drawingMask != nil { Button("Cancel mask") { session.drawingMask = nil; outline = [] }.buttonStyle(.borderedProminent).controlSize(.small).padding(6) } }
    }

    private func overlay(_ f: CGRect, _ k: Double) -> some View {
        Canvas { ctx, _ in
            if outline.count > 1 { ctx.stroke(Path { $0.addLines(outline) }, with: .color(Theme.key), lineWidth: 2 / zoom) }
            guard !session.isPlaying, let l = session.selected else { return }
            if let b = session.bounds(l.id) {
                ctx.stroke(Path(CGRect(x: f.minX + b.minX * k, y: f.minY + b.minY * k, width: b.width * k, height: b.height * k)), with: .color(Theme.accent.opacity(0.8)), style: StrokeStyle(lineWidth: 1 / zoom, dash: [5 / zoom, 4 / zoom]))
            }
            // Where the layer travels, one dot per frame so speed is visible too.
            let t = l.transform
            guard t.positionX.isAnimated || t.positionY.isAnimated, l.parentID == nil, !l.is3D else { return }
            let n = min(l.durationFrames, 600)
            let p = (0..<n).map { i -> CGPoint in
                let q = Double(i) * Double(l.durationFrames) / Double(n)
                return CGPoint(x: f.midX + t.positionX.value(at: q) * k, y: f.midY + t.positionY.value(at: q) * k)
            }
            ctx.stroke(Path { $0.addLines(p) }, with: .color(.white.opacity(0.35)), lineWidth: 1 / zoom)
            for q in p { ctx.fill(Path(ellipseIn: CGRect(x: q.x - 1 / zoom, y: q.y - 1 / zoom, width: 2 / zoom, height: 2 / zoom)), with: .color(.white.opacity(0.7))) }
            for key in Set(t.positionX.keyframes.map(\.frame) + t.positionY.keyframes.map(\.frame)) {
                let q = CGPoint(x: f.midX + t.positionX.value(at: key) * k, y: f.midY + t.positionY.value(at: key) * k), r = 3.5 / zoom
                ctx.fill(Path(CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2)), with: .color(Theme.key))
            }
        }.allowsHitTesting(false)
    }

    private func drag(_ f: CGRect, _ k: Double) -> some Gesture {
        DragGesture(minimumDistance: session.drawingMask == nil ? 8 : 1).onChanged { g in
            if session.drawingMask != nil { outline.append(g.location); return }
            guard start == nil else { return }
            guard let l = session.selected, !l.isLocked, l.content != .adjustment else {
                // Nothing selected: the drag moves the view when zoomed in.
                if zoom > 1 { if dragFrom == nil { dragFrom = (offset.width, offset.height) }; offset = CGSize(width: dragFrom!.x + g.translation.width * zoom, height: dragFrom!.y + g.translation.height * zoom) }
                return
            }
            let t = Double(session.playhead - l.startFrame)
            if dragFrom == nil { dragFrom = (l.transform.positionX.value(at: t), l.transform.positionY.value(at: t)); session.beginGesture() }
            guard let o = dragFrom else { return }
            func snapped(_ v: Double) -> Double { abs(v) < 10 / k ? 0 : v }
            session.set(.transform(.positionX), on: l.id, to: snapped(o.x + g.translation.width / k))
            session.set(.transform(.positionY), on: l.id, to: snapped(o.y + g.translation.height / k))
        }.onEnded { _ in
            if let id = session.drawingMask { finishMask(id, f, k) } else if dragFrom != nil { session.endGesture("Move layer") }
            dragFrom = nil
        }
    }

    /// Screen points into the layer's own 0…1 space.
    private func finishMask(_ id: UUID, _ f: CGRect, _ k: Double) {
        defer { outline = []; session.drawingMask = nil }
        guard outline.count > 5, let l = FrameEvaluator(project: session.project).evaluate(session.comp, frame: Double(session.playhead)).layers.first(where: { $0.layer.id == id }), let m = l.matrices.first?.inverted() else { return }
        let p = outline.map { q -> (x: Double, y: Double) in
            let v = m.apply((q.x - f.minX) / k, (q.y - f.minY) / k)
            return (v.x / l.contentWidth, v.y / l.contentHeight)
        }
        session.editLayer(id, "Draw mask") { $0.masks.append(Mask(path: p)) }
    }
}

struct TransportBar: View {
    @Bindable var session: ProjectSession
    var body: some View {
        HStack(spacing: 2) {
            Text(timecode(session.time)).font(.footnote.monospacedDigit()).frame(width: 62, alignment: .leading)
                .accessibilityLabel("Playhead").accessibilityValue(timecode(session.time))
            Spacer(minLength: 0)
            IconButton("Go to start", "backward.end") { session.seek(0) }
            IconButton("Previous frame", "chevron.left") { session.seek(session.playhead - 1) }
            IconButton(session.isPlaying ? "Pause" : "Play", session.isPlaying ? "pause.fill" : "play.fill") { session.togglePlay() }.accessibilityIdentifier("play")
            IconButton("Next frame", "chevron.right") { session.seek(session.playhead + 1) }
            IconButton("Loop", "repeat", active: session.isLooping) { session.isLooping.toggle() }
            Spacer(minLength: 0)
            Text("f \(session.playhead)").font(.footnote.monospacedDigit()).foregroundStyle(.secondary).frame(width: 62, alignment: .trailing)
        }.padding(.horizontal, 10).frame(height: 44).background(Theme.panel)
    }
}
