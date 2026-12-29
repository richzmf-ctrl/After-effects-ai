import Metal
import ModelIO
import SceneKit
import SceneKit.ModelIO
import UIKit
import ZMFCore

/// Draws 3D models and extruded text with SceneKit into a transparent texture.
/// Confined to the renderer actor.
final class ObjectRenderer {
    enum Kind { case model(MediaAsset), text(TextSpec) }

    private final class Stage {
        let scene = SCNScene()
        let camera = SCNNode()
        /// Turned by the layer's X and Y rotation.
        let pivot = SCNNode()
        let lights = SCNNode()
    }

    private let gpu: MetalContext
    private let package: URL
    private let renderer: SCNRenderer
    private var stages: [String: Stage] = [:]
    private var order: [String] = []

    init(gpu: MetalContext, package: URL) {
        self.gpu = gpu; self.package = package
        renderer = SCNRenderer(device: gpu.device, options: nil)
    }

    func purge() { stages.removeAll(); order.removeAll(); renderer.scene = nil }
    func forget(_ id: UUID) { stages[id.uuidString] = nil }

    /// Formats that Apple's Model I/O reads on every supported system.
    static let fileExtensions = ["usdz", "usd", "usda", "usdc", "obj", "stl", "ply", "abc"]

    static func load(_ url: URL) throws -> SCNNode {
        let scene: SCNScene
        if ["usdz", "usd", "usda", "usdc"].contains(url.pathExtension.lowercased()) { scene = try SCNScene(url: url, options: [.checkConsistency: false]) } else {
            let asset = MDLAsset(url: url)
            asset.loadTextures()
            scene = SCNScene(mdlAsset: asset)
        }
        let node = SCNNode()
        for c in scene.rootNode.childNodes { node.addChildNode(c) }
        let (lo, hi) = node.boundingBox
        guard hi.x > lo.x || hi.y > lo.y || hi.z > lo.z else { throw MediaError.unreadable(url.lastPathComponent) }
        return node
    }

    private func stage(_ k: Kind) throws -> Stage? {
        let key: String = switch k { case .model(let a): a.id.uuidString; case .text(let t): "\(t)" }
        if let s = stages[key] { return s }
        let node: SCNNode
        var fits = true
        switch k {
        case .model(let a):
            let url = ProjectArchive.mediaURL(a, in: package)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            node = try Self.load(url)
        case .text(let t):
            let g = SCNText(string: t.string, extrusionDepth: t.extrusion)
            g.font = UIFont(name: t.fontName, size: t.size) ?? .systemFont(ofSize: t.size, weight: .bold)
            g.flatness = max(0.4, t.size / 160)
            g.chamferRadius = min(t.extrusion * 0.12, t.size * 0.03)
            g.alignmentMode = (t.alignment == .left ? CATextLayerAlignmentMode.left : t.alignment == .right ? .right : .center).rawValue
            func material(_ c: RGBA) -> SCNMaterial {
                let m = SCNMaterial()
                m.lightingModel = .physicallyBased; m.diffuse.contents = UIColor(c); m.roughness.contents = 0.35; m.metalness.contents = 0.1
                return m
            }
            let side = t.strokeWidth > 0 ? t.strokeColor : RGBA(t.color.r * 0.55, t.color.g * 0.55, t.color.b * 0.55)
            // Front, back, sides, and the two bevels.
            g.materials = [material(t.color), material(t.color), material(side), material(t.color), material(t.color)]
            node = SCNNode(geometry: g)
            fits = false
        }
        let s = Stage(), (lo, hi) = node.boundingBox, holder = SCNNode()
        // Turn around the middle; models are scaled to fill two thirds of a unit frame.
        node.position = SCNVector3(-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, -(lo.z + hi.z) / 2)
        holder.addChildNode(node)
        if fits { let k = 0.66 / max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z); holder.scale = SCNVector3(k, k, k) }
        s.pivot.addChildNode(holder)
        s.scene.rootNode.addChildNode(s.pivot); s.scene.rootNode.addChildNode(s.camera); s.scene.rootNode.addChildNode(s.lights)
        s.camera.camera = SCNCamera()
        s.scene.background.contents = UIColor.clear
        stages[key] = s; order.append(key)
        while order.count > 6 { stages[order.removeFirst()] = nil }
        return s
    }

    /// Returns false when the file is missing. `frame` is the layer's box in composition pixels.
    func draw(_ k: Kind, into out: MTLTexture, commandBuffer: MTLCommandBuffer, frame: CGSize, inset: Double, rotation: (x: Double, y: Double), lights: [ResolvedLight], holds: inout [AnyObject]) throws -> Bool {
        guard let s = try stage(k) else { return false }
        let full = CGSize(width: frame.width + inset * 2, height: frame.height + inset * 2)
        // The same view as the editor's default camera: the z = 0 plane fills the frame 1:1.
        let fov = 39.6, distance = Double(full.height) / 2 / tan(fov * .pi / 360)
        s.camera.camera!.fieldOfView = fov; s.camera.camera!.projectionDirection = .vertical
        s.camera.camera!.zNear = distance * 0.01; s.camera.camera!.zFar = distance * 10
        s.camera.position = SCNVector3(0, 0, distance)
        if case .model = k { let u = Float(min(frame.width, frame.height)); s.pivot.scale = SCNVector3(u, u, u) }
        // Screen Y points down in the editor and up in SceneKit.
        s.pivot.eulerAngles = SCNVector3(Float(rotation.x * .pi / 180), Float(-rotation.y * .pi / 180), 0)

        s.lights.childNodes.forEach { $0.removeFromParentNode() }
        func add(_ type: SCNLight.LightType, _ c: RGBA, _ intensity: Double, at p: SCNVector3? = nil) {
            let n = SCNNode(), l = SCNLight()
            l.type = type; l.color = UIColor(c); l.intensity = CGFloat(intensity)
            n.light = l
            if let p { n.position = p; if type == .directional { n.look(at: SCNVector3Zero) } }
            s.lights.addChildNode(n)
        }
        if lights.isEmpty {
            add(.ambient, .white, 420)
            add(.directional, .white, 850, at: SCNVector3(-0.5, 0.8, 1)); add(.directional, .white, 260, at: SCNVector3(0.9, -0.2, 0.6))
        } else {
            for l in lights {
                if let p = l.position {
                    // Lights are given in the layer's own pixels, away from the viewer being positive.
                    add(.directional, l.color, 950 * l.intensity, at: SCNVector3(p.x - Double(full.width) / 2, Double(full.height) / 2 - p.y, -p.z))
                } else { add(.ambient, l.color, 900 * l.intensity) }
            }
        }
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = out; d.colorAttachments[0].loadAction = .clear; d.colorAttachments[0].storeAction = .store
        d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        let z = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: out.width, height: out.height, mipmapped: false)
        z.usage = .renderTarget; z.storageMode = .private
        guard let depth = gpu.device.makeTexture(descriptor: z) else { throw RenderError.outOfMemory }
        holds.append(depth)
        d.depthAttachment.texture = depth; d.depthAttachment.loadAction = .clear; d.depthAttachment.clearDepth = 1; d.depthAttachment.storeAction = .dontCare
        renderer.scene = s.scene; renderer.pointOfView = s.camera
        renderer.render(atTime: 0, viewport: CGRect(x: 0, y: 0, width: out.width, height: out.height), commandBuffer: commandBuffer, passDescriptor: d)
        return true
    }
}
