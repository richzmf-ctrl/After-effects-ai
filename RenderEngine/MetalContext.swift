import CoreVideo
import Metal
import ZMFCore

enum RenderError: LocalizedError {
    case noMetal, missingKernel(String), outOfMemory, gpu(String)
    var errorDescription: String? {
        switch self {
        case .noMetal: "This device has no usable Metal GPU."
        case .missingKernel(let n): "The effect “\(n)” has no renderer."
        case .outOfMemory: "Not enough memory to render at this size. Try a lower resolution."
        case .gpu(let m): "The GPU reported an error: \(m)"
        }
    }
}

/// Device, pipelines and a texture pool. Used only from `CompositionRenderer`'s
/// actor, apart from the immutable `device`/`queue`.
final class MetalContext {
    static let workingFormat = MTLPixelFormat.rgba16Float
    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    let textureCache: CVMetalTextureCache
    private var pipelines: [String: MTLComputePipelineState] = [:]
    private var pool: [String: [MTLTexture]] = [:]
    private var poolBytes = 0

    init() throws {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(), let l = d.makeDefaultLibrary() else { throw RenderError.noMetal }
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, d, nil, &cache)
        guard let cache else { throw RenderError.noMetal }
        device = d; queue = q; library = l; textureCache = cache
    }

    func pipeline(_ name: String) throws -> MTLComputePipelineState {
        if let p = pipelines[name] { return p }
        guard let f = library.makeFunction(name: name) else { throw RenderError.missingKernel(name) }
        let p = try device.makeComputePipelineState(function: f)
        pipelines[name] = p
        return p
    }

    private var particlePipelines: [Bool: MTLRenderPipelineState] = [:]

    /// Premultiplied output either adds light or covers what is behind it.
    func particlePipeline(additive: Bool) throws -> MTLRenderPipelineState {
        if let p = particlePipelines[additive] { return p }
        guard let v = library.makeFunction(name: "particleVertex"), let f = library.makeFunction(name: "particleFragment") else { throw RenderError.missingKernel("particles") }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = v; d.fragmentFunction = f
        let c = d.colorAttachments[0]!
        c.pixelFormat = Self.workingFormat
        c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
        c.destinationRGBBlendFactor = additive ? .one : .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        let p = try device.makeRenderPipelineState(descriptor: d)
        particlePipelines[additive] = p
        return p
    }

    /// A lookup table as a filterable 3D texture covering 0…1.
    func texture(_ l: CubeLUT) throws -> MTLTexture {
        let n = l.size, d = MTLTextureDescriptor()
        d.textureType = .type3D; d.pixelFormat = .rgba16Unorm; d.width = n; d.height = n; d.depth = n; d.usage = .shaderRead; d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d) else { throw RenderError.outOfMemory }
        let plain = l.domainMin == [0, 0, 0] && l.domainMax == [1, 1, 1]
        var px = [UInt16](repeating: .max, count: n * n * n * 4)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let i = (b * n + g) * n + r
            // Tables made for another input range are resampled to 0…1.
            let c: [Double] = plain ? (0..<3).map { Double(l.values[i * 3 + $0]) } : l.color(Double(r) / Double(n - 1), Double(g) / Double(n - 1), Double(b) / Double(n - 1))
            for k in 0..<3 { px[i * 4 + k] = UInt16(min(max(c[k], 0), 1) * 65535 + 0.5) }
        } } }
        px.withUnsafeBytes { t.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 8, bytesPerImage: n * n * 8) }
        return t
    }

    // MARK: Textures

    private func key(_ w: Int, _ h: Int, _ f: MTLPixelFormat) -> String { "\(w)x\(h)-\(f.rawValue)" }

    func texture(_ w: Int, _ h: Int, _ format: MTLPixelFormat = MetalContext.workingFormat) throws -> MTLTexture {
        let k = key(w, h, format)
        if let t = pool[k]?.popLast() { poolBytes -= t.allocatedSize; return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(1, w), height: max(1, h), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite, .renderTarget]
        d.storageMode = .private
        guard let t = device.makeTexture(descriptor: d) else { throw RenderError.outOfMemory }
        return t
    }

    func recycle(_ textures: [MTLTexture]) {
        for t in textures where poolBytes < 400_000_000 {
            pool[key(t.width, t.height, t.pixelFormat), default: []].append(t)
            poolBytes += t.allocatedSize
        }
    }

    func purge() { pool.removeAll(); poolBytes = 0; CVMetalTextureCacheFlush(textureCache, 0) }

    /// CPU-readable output.
    func sharedTexture(_ w: Int, _ h: Int) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d) else { throw RenderError.outOfMemory }
        return t
    }

    /// Zero-copy view of a pixel buffer. The returned owner must outlive GPU use.
    func texture(from buffer: CVPixelBuffer, format: MTLPixelFormat = .bgra8Unorm) throws -> (MTLTexture, CVMetalTexture) {
        var out: CVMetalTexture?
        let attrs = [kCVMetalTextureUsage: MTLTextureUsage([.shaderRead, .shaderWrite]).rawValue] as CFDictionary
        CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, buffer, attrs, format, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &out)
        guard let out, let t = CVMetalTextureGetTexture(out) else { throw RenderError.outOfMemory }
        return (t, out)
    }

    func upload(bgra: UnsafeRawPointer, bytesPerRow: Int, width: Int, height: Int) throws -> MTLTexture {
        let t = try sharedTexture(width, height)
        t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bgra, bytesPerRow: bytesPerRow)
        return t
    }

    func dispatch(_ enc: MTLComputeCommandEncoder, _ name: String, _ dst: MTLTexture) throws {
        let p = try pipeline(name)
        enc.setComputePipelineState(p)
        let w = p.threadExecutionWidth, h = max(1, p.maxTotalThreadsPerThreadgroup / w)
        // Threadgroup dispatch works on every simulator and device family.
        enc.dispatchThreadgroups(MTLSize(width: (dst.width + w - 1) / w, height: (dst.height + h - 1) / h, depth: 1),
                                 threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
    }

    static func makePixelBuffer(_ w: Int, _ h: Int) -> CVPixelBuffer? {
        var b: CVPixelBuffer?
        let a = [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, a, &b)
        return b
    }
}
