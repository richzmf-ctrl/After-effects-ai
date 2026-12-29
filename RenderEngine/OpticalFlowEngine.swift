import CoreVideo
import Metal
import Vision

final class FlowPair {
    let forward: MTLTexture
    let backward: MTLTexture
    let sign: Float
    private let owners: [AnyObject]
    init(_ f: MTLTexture, _ b: MTLTexture, sign: Float, owners: [AnyObject]) { forward = f; backward = b; self.sign = sign; self.owners = owners }
}

/// MotionFlow: dense bidirectional motion between neighbouring frames, from
/// Apple's on-device Vision framework. Returns nil whenever Vision cannot
/// deliver, and the renderer then uses frame blending.
final class OpticalFlowEngine {
    private let gpu: MetalContext
    private var pairs: [String: FlowPair] = [:]
    private var order: [String] = []
    private var cuts: [String: Bool] = [:]
    /// nil until probed; 0 when optical flow does not work on this machine.
    private static var probedSign: Float?

    init(gpu: MetalContext) { self.gpu = gpu }

    func purge() { pairs.removeAll(); order.removeAll(); cuts.removeAll() }

    static func compute(from a: CVPixelBuffer, to b: CVPixelBuffer) throws -> CVPixelBuffer? {
        let rq = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: b, options: [:])
        rq.computationAccuracy = .medium
        rq.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        try VNImageRequestHandler(cvPixelBuffer: a, options: [:]).perform([rq])
        return rq.results?.first?.pixelBuffer
    }

    /// Measures the vectors' direction on a pattern with a known shift, so the
    /// warp can't silently run backwards on some OS version.
    static func calibratedSign() -> Float {
        if let s = probedSign { return s }
        let w = 256, h = 256, shift = 6
        func pattern(_ dx: Int) -> CVPixelBuffer? {
            guard let b = MetalContext.makePixelBuffer(w, h) else { return nil }
            CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
            let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(b)
            for y in 0..<h { for x in 0..<w {
                let u = Double(x - dx), v = Double(y)
                let l = 128 + 50 * sin(u * 0.13 + v * 0.05) + 40 * sin(u * 0.05 - v * 0.11) + 30 * sin(u * 0.21) * cos(v * 0.17)
                for c in 0..<3 { p[y * row + x * 4 + c] = UInt8(min(max(l, 0), 255)) }
                p[y * row + x * 4 + 3] = 255
            } }
            return b
        }
        var sign: Float = 0
        if let a = pattern(0), let b = pattern(shift), let f = try? compute(from: a, to: b) {
            CVPixelBufferLockBaseAddress(f, .readOnly); defer { CVPixelBufferUnlockBaseAddress(f, .readOnly) }
            let fw = CVPixelBufferGetWidth(f), fh = CVPixelBufferGetHeight(f), row = CVPixelBufferGetBytesPerRow(f)
            if let base = CVPixelBufferGetBaseAddress(f) {
                var sum: Float = 0, n: Float = 0
                for y in stride(from: fh / 4, to: fh * 3 / 4, by: 4) { for x in stride(from: fw / 4, to: fw * 3 / 4, by: 4) {
                    sum += base.advanced(by: y * row + x * 8).assumingMemoryBound(to: Float.self)[0]; n += 1
                } }
                let mean = sum / n * Float(w) / Float(fw)
                if abs(abs(mean) - Float(shift)) < 2.5 { sign = mean > 0 ? 1 : -1 }
            }
        }
        probedSign = sign
        return sign
    }

    func flow(from a: CVPixelBuffer, to b: CVPixelBuffer, key: String) -> FlowPair? {
        if let p = pairs[key] { return p }
        let sign = Self.calibratedSign()
        guard sign != 0, let f = try? Self.compute(from: a, to: b), let g = try? Self.compute(from: b, to: a),
              let (tf, of) = try? gpu.texture(from: f, format: .rg32Float), let (tg, og) = try? gpu.texture(from: g, format: .rg32Float) else { return nil }
        let p = FlowPair(tf, tg, sign: sign, owners: [f, g, of, og])
        pairs[key] = p; order.append(key)
        while order.count > 6 { pairs[order.removeFirst()] = nil }
        return p
    }

    /// Coarse colour histograms are enough to catch hard cuts in source media.
    func isSceneCut(_ a: CVPixelBuffer, _ b: CVPixelBuffer, key: String) -> Bool {
        if let c = cuts[key] { return c }
        func hist(_ p: CVPixelBuffer) -> [Float] {
            CVPixelBufferLockBaseAddress(p, .readOnly); defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
            var h = [Float](repeating: 0, count: 64), n: Float = 0
            guard let base = CVPixelBufferGetBaseAddress(p)?.assumingMemoryBound(to: UInt8.self) else { return h }
            let w = CVPixelBufferGetWidth(p), ht = CVPixelBufferGetHeight(p), row = CVPixelBufferGetBytesPerRow(p)
            for y in stride(from: 0, to: ht, by: max(1, ht / 48)) { for x in stride(from: 0, to: w, by: max(1, w / 48)) {
                let q = base + y * row + x * 4
                h[Int(q[0] >> 6) * 16 + Int(q[1] >> 6) * 4 + Int(q[2] >> 6)] += 1; n += 1
            } }
            return h.map { $0 / n }
        }
        let d = zip(hist(a), hist(b)).reduce(Float(0)) { $0 + abs($1.0 - $1.1) } / 2
        if cuts.count > 4000 { cuts.removeAll() }
        cuts[key] = d > 0.45
        return d > 0.45
    }
}
