import MetalKit
import SwiftUI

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
