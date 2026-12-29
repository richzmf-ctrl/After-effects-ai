import CoreVideo
import Metal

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

    // MARK: Textures

    private func key(_ w: Int, _ h: Int, _ f: MTLPixelFormat) -> String { "\(w)x\(h)-\(f.rawValue)" }

    func texture(_ w: Int, _ h: Int, _ format: MTLPixelFormat = MetalContext.workingFormat) throws -> MTLTexture {
        let k = key(w, h, format)
        if let t = pool[k]?.popLast() { poolBytes -= t.allocatedSize; return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(1, w), height: max(1, h), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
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
