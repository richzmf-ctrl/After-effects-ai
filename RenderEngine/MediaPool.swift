import CoreGraphics
import CoreVideo
import ImageIO
import Metal
import UIKit
import ZMFCore

/// A decoded moment of video, plus what is needed to synthesise in-betweens.
final class VideoMoment {
    let current: MTLTexture
    let next: MTLTexture?
    /// Position between `current` and `next`, 0…1.
    let mix: Double
    let forward: MTLTexture?
    let backward: MTLTexture?
    let flowSign: Float
    private let owners: [AnyObject]
    init(current: MTLTexture, next: MTLTexture? = nil, mix: Double = 0, flow: FlowPair? = nil, owners: [AnyObject]) {
        self.current = current; self.next = next; self.mix = mix
        forward = flow?.forward; backward = flow?.backward; flowSign = flow?.sign ?? 1
        self.owners = owners + (flow.map { [$0] } ?? [])
    }
}

/// Three consecutive frames of a clip.
final class FrameNeighbours {
    let before: MTLTexture, now: MTLTexture, after: MTLTexture
    private let owners: [AnyObject]
    init(_ a: MTLTexture, _ b: MTLTexture, _ c: MTLTexture, owners: [AnyObject]) { before = a; now = b; after = c; self.owners = owners }
}

/// Decoders and rasterised content for one project. Confined to the renderer actor.
final class MediaPool {
    private let package: URL
    private let gpu: MetalContext
    private var readers: [String: VideoFrameReader] = [:]
    private var recent: [String] = []
    private var failed: Set<UUID> = []
    private var images: [UUID: (texture: MTLTexture, side: Int)] = [:]
    private var rasters: [String: MTLTexture] = [:]
    private var rasterOrder: [String] = []
    private var luts: [String: MTLTexture] = [:]
    private let flow: OpticalFlowEngine
    let objects: ObjectRenderer

    init(package: URL, gpu: MetalContext) {
        self.package = package; self.gpu = gpu
        flow = OpticalFlowEngine(gpu: gpu); objects = ObjectRenderer(gpu: gpu, package: package)
    }

    func purge() {
        readers.values.forEach { $0.drop() }
        readers.removeAll(); recent.removeAll(); images.removeAll(); rasters.removeAll(); rasterOrder.removeAll(); failed.removeAll(); luts.removeAll()
        flow.purge(); objects.purge()
    }

    func forget(_ id: UUID) {
        for k in readers.keys where k.hasPrefix(id.uuidString) { readers[k] = nil }
        images[id] = nil; failed.remove(id); objects.forget(id)
    }

    /// Where a clip's low-resolution copy lives, if it has one.
    static func proxyURL(_ a: MediaAsset, in package: URL) -> URL { package.appendingPathComponent("proxies", isDirectory: true).appendingPathComponent(a.id.uuidString + ".mp4") }

    private func reader(_ a: MediaAsset, _ maxSide: Int, proxies: Bool) async throws -> VideoFrameReader? {
        if failed.contains(a.id) { return nil }
        // Coarse size steps stop small zoom changes from reopening files.
        let side = [360, 640, 960, 1280, 1920, 2560, 3840, 7680].first { $0 >= maxSide } ?? 7680
        let small = Self.proxyURL(a, in: package), proxy = proxies && FileManager.default.fileExists(atPath: small.path)
        let key = "\(a.id.uuidString)-\(proxy ? "proxy" : String(side))"
        recent.removeAll { $0 == key }; recent.append(key)
        if let r = readers[key] { return r }
        let url = proxy ? small : ProjectArchive.mediaURL(a, in: package)
        guard FileManager.default.fileExists(atPath: url.path) else { failed.insert(a.id); return nil }
        let r = try await VideoFrameReader(url: url, maxSide: side)
        readers[key] = r
        // Hardware decoders are a limited resource.
        while recent.count > 5 { let k = recent.removeFirst(); readers[k]?.drop(); readers[k] = nil }
        return r
    }

    func video(_ a: MediaAsset, at time: Double, maxSide: Int, mode: FrameInterpolationMode, vision: Bool, proxies: Bool) async throws -> VideoMoment? {
        guard let r = try await reader(a, maxSide, proxies: proxies), let last = Optional(r.frameCount - 1) else { return nil }
        let pos = min(max(0, time * r.frameRate), Double(last)), i = r.index(at: time)
        guard let b = try r.frame(i) else { return nil }
        let (t, o) = try gpu.texture(from: b)
        let f = pos - Double(i)
        guard mode != .nearest, i < last, f > 0.02, let n = try r.frame(i + 1) else { return VideoMoment(current: t, owners: [b, o]) }
        // Never blend across a cut inside the source clip.
        if flow.isSceneCut(b, n, key: "\(a.id)-\(i)") { return VideoMoment(current: t, owners: [b, o]) }
        let (t2, o2) = try gpu.texture(from: n)
        let pair = mode == .opticalFlow && vision ? flow.flow(from: b, to: n, key: "\(a.id)-\(r.width)-\(i)") : nil
        return VideoMoment(current: t, next: t2, mix: f, flow: pair, owners: [b, o, n, o2])
    }

    func neighbours(_ a: MediaAsset, at time: Double, maxSide: Int, proxies: Bool) async throws -> FrameNeighbours? {
        guard let r = try await reader(a, maxSide, proxies: proxies) else { return nil }
        let i = r.index(at: time)
        guard let first = try r.frame(max(0, i - 1)), let now = try r.frame(i), let last = try r.frame(min(r.frameCount - 1, i + 1)) else { return nil }
        // Across a cut the other shot would leak in; stand still instead.
        let p = i > 0 && !flow.isSceneCut(first, now, key: "\(a.id)-\(i - 1)") ? first : now, n = i + 1 < r.frameCount && !flow.isSceneCut(now, last, key: "\(a.id)-\(i)") ? last : now
        let (tp, op) = try gpu.texture(from: p), (tn, on) = try gpu.texture(from: now), (ta, oa) = try gpu.texture(from: n)
        return FrameNeighbours(tp, tn, ta, owners: [p, now, n, op, on, oa])
    }

    /// Lookup tables are stored as text next to the project, under `luts/`.
    static func lutURL(_ file: String, in package: URL) -> URL { package.appendingPathComponent("luts", isDirectory: true).appendingPathComponent((file as NSString).lastPathComponent) }
    func lut(_ file: String) throws -> MTLTexture? {
        if let t = luts[file] { return t }
        guard let s = try? String(contentsOf: Self.lutURL(file, in: package), encoding: .utf8), let l = try? CubeLUT(s) else { return nil }
        let t = try gpu.texture(l)
        luts[file] = t
        return t
    }

    func image(_ a: MediaAsset, maxSide: Int) throws -> MTLTexture? {
        let side = min(max(256, maxSide), 4096)
        if let c = images[a.id], c.side >= side { return c.texture }
        let url = ProjectArchive.mediaURL(a, in: package)
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(s, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        guard let t = try draw(img.width, img.height, { $0.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height)) }) else { return nil }
        images[a.id] = (t, side)
        return t
    }

    /// Top-left origin drawing is up to the caller; this is a plain CG bitmap.
    private func draw(_ w: Int, _ h: Int, _ body: (CGContext) -> Void) throws -> MTLTexture? {
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        body(c)
        guard let d = c.data else { return nil }
        return try gpu.upload(bgra: d, bytesPerRow: c.bytesPerRow, width: w, height: h)
    }

    /// `inset` leaves that much transparent room on every side.
    func raster(_ content: LayerContent, width: Double, height: Double, inset: Double = 0, scale: Double, time: Double = 0, length: Double = 0) throws -> MTLTexture? {
        if case .solid(let c) = content {
            let px = [UInt8]([c.b * c.a, c.g * c.a, c.r * c.a, c.a].map { UInt8(min(max($0, 0), 1) * 255 + 0.5) })
            return try px.withUnsafeBytes { try gpu.upload(bgra: $0.baseAddress!, bytesPerRow: 4, width: 1, height: 1) }
        }
        // Rendered slightly large so moderate zooms stay crisp.
        let k = min(max(scale * 1.25, 0.2), 4096 / max(width, height, 1)), w = max(1, Int(width * k)), h = max(1, Int(height * k))
        // Moving text is drawn fresh; once it rests, one picture serves every frame.
        var layout: TextLayout?
        if case .text(let t) = content { layout = TextLayout(t, box: CGSize(width: width - inset * 2, height: height - inset * 2)) }
        let states = layout?.states(time: time, length: length), moving = states?.contains { $0 != .init() } ?? false
        let key = moving ? "" : "\(content)|\(w)x\(h)|\(inset)"
        if !moving, let t = rasters[key] { return t }
        let tex = try draw(w, h) { c in
            c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: k, y: -k)
            UIGraphicsPushContext(c)
            c.translateBy(x: inset, y: inset)
            if let layout { layout.draw(states: moving ? states : nil, in: c) } else { Self.paint(content, CGRect(x: 0, y: 0, width: width - inset * 2, height: height - inset * 2), c) }
            UIGraphicsPopContext()
        }
        if moving { return tex }
        rasters[key] = tex; rasterOrder.append(key)
        while rasterOrder.count > 24 { rasters[rasterOrder.removeFirst()] = nil }
        return tex
    }

    private static func paint(_ content: LayerContent, _ r: CGRect, _ c: CGContext) {
        switch content {
        case .shape(let s):
            UIColor(s.fill).setFill()
            switch s.kind {
            case .rectangle: UIBezierPath(roundedRect: r, cornerRadius: min(s.cornerRadius, min(r.width, r.height) / 2)).fill()
            case .ellipse: UIBezierPath(ovalIn: r).fill()
            case .triangle, .star:
                let p = UIBezierPath(), n = s.kind == .star ? 10 : 3
                for i in 0..<n {
                    let a = Double(i) / Double(n) * 2 * Double.pi - Double.pi / 2
                    let q: Double = s.kind == .star && i % 2 == 1 ? 0.42 : 1, rx = Double(r.width) / 2 * q, ry = Double(r.height) / 2 * q
                    let pt = CGPoint(x: Double(r.midX) + cos(a) * rx, y: Double(r.midY) + sin(a) * ry)
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                p.close(); p.fill()
            }
        case .placeholder(let label):
            UIColor(white: 0.13, alpha: 1).setFill(); c.fill(r)
            UIColor(RGBA.purple).withAlphaComponent(0.7).setStroke()
            let box = UIBezierPath(roundedRect: r.insetBy(dx: r.width * 0.04, dy: r.width * 0.04), cornerRadius: r.width * 0.03)
            box.lineWidth = r.width * 0.006; box.setLineDash([r.width * 0.03, r.width * 0.02], count: 2, phase: 0); box.stroke()
            let para = NSMutableParagraphStyle(); para.alignment = .center
            let s = NSAttributedString(string: "\(label)\nAdd footage", attributes: [.font: UIFont.systemFont(ofSize: min(r.width, r.height) * 0.08, weight: .semibold), .foregroundColor: UIColor(white: 0.75, alpha: 1), .paragraphStyle: para])
            let b = s.boundingRect(with: r.size, options: .usesLineFragmentOrigin, context: nil)
            s.draw(with: CGRect(x: 0, y: (r.height - b.height) / 2, width: r.width, height: b.height + 2), options: .usesLineFragmentOrigin, context: nil)
        default: break
        }
    }
}

extension UIColor {
    convenience init(_ c: RGBA) { self.init(red: c.r, green: c.g, blue: c.b, alpha: c.a) }
}
