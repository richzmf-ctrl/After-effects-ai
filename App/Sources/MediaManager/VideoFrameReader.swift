import AVFoundation
import CoreVideo

enum MediaError: LocalizedError {
    case unreadable(String), noVideo, unsupported(String)
    var errorDescription: String? {
        switch self {
        case .unreadable(let n): "“\(n)” could not be read. The file may be damaged or in an unsupported format."
        case .noVideo: "This file has no video track."
        case .unsupported(let s): s
        }
    }
}

/// Random access to upright, SDR Rec.709 frames on a constant-rate grid.
/// Frames are streamed; only a small window is ever held in memory.
final class VideoFrameReader {
    let frameRate: Double
    let frameCount: Int
    let width: Int
    let height: Int
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private let composition: AVVideoComposition
    private var reader: AVAssetReader?
    private var output: AVAssetReaderVideoCompositionOutput?
    /// Index the live reader will produce next.
    private var next = 0
    private var cache: [Int: CVPixelBuffer] = [:]
    private var order: [Int] = []
    private let capacity: Int

    init(url: URL, maxSide: Int) async throws {
        asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let t = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
        track = t
        let (natural, transform, rate, range) = try await t.load(.naturalSize, .preferredTransform, .nominalFrameRate, .timeRange)
        let r = CGRect(origin: .zero, size: natural).applying(transform)
        guard r.width >= 1, r.height >= 1 else { throw MediaError.noVideo }
        let k = min(1, Double(maxSide) / Double(max(r.width, r.height)))
        width = max(2, Int((Double(r.width) * k / 2).rounded()) * 2)
        height = max(2, Int((Double(r.height) * k / 2).rounded()) * 2)
        frameRate = rate > 1 ? Double(min(rate, 240)) : 30
        frameCount = max(1, Int((range.duration.seconds * frameRate).rounded(.down)))
        // Keep roughly 160 MB of decoded frames at most.
        capacity = min(40, max(6, 160_000_000 / (width * height * 4)))

        // Routing through a video composition applies rotation, scaling and
        // HDR-to-SDR conversion in one hardware-assisted step.
        let c = AVMutableVideoComposition()
        c.renderSize = CGSize(width: width, height: height)
        c.frameDuration = CMTime(seconds: 1 / frameRate, preferredTimescale: 60000)
        c.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        c.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        c.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        let li = AVMutableVideoCompositionLayerInstruction(assetTrack: t)
        li.setTransform(transform.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
            .concatenating(CGAffineTransform(scaleX: CGFloat(width) / r.width, y: CGFloat(height) / r.height)), at: .zero)
        let ins = AVMutableVideoCompositionInstruction()
        ins.timeRange = CMTimeRange(start: .zero, end: range.end + CMTime(value: 1, timescale: 1))
        ins.layerInstructions = [li]
        c.instructions = [ins]
        composition = c
    }

    private func start(at index: Int) throws {
        reader?.cancelReading()
        let r = try AVAssetReader(asset: asset)
        let o = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        o.videoComposition = composition
        o.alwaysCopiesSampleData = false
        guard r.canAdd(o) else { throw MediaError.unreadable(asset.url.lastPathComponent) }
        r.add(o)
        r.timeRange = CMTimeRange(start: CMTime(seconds: Double(index) / frameRate, preferredTimescale: 60000), duration: .positiveInfinity)
        guard r.startReading() else { throw r.error ?? MediaError.unreadable(asset.url.lastPathComponent) }
        reader = r; output = o; next = index
    }

    /// The next frame in sequence, or nil at the end.
    private func step() -> CVPixelBuffer? {
        guard let s = output?.copyNextSampleBuffer(), let b = CMSampleBufferGetImageBuffer(s) else { return nil }
        // Trust the timestamp over counting: seeks can land a frame early.
        next = Int((CMSampleBufferGetPresentationTimeStamp(s).seconds * frameRate).rounded()) + 1
        store(next - 1, b)
        return b
    }

    private func store(_ i: Int, _ b: CVPixelBuffer) {
        if cache.updateValue(b, forKey: i) == nil { order.append(i) }
        while order.count > capacity { cache[order.removeFirst()] = nil }
    }

    func index(at seconds: Double) -> Int { min(max(0, Int((seconds * frameRate + 0.001).rounded(.down))), frameCount - 1) }

    func frame(_ index: Int) throws -> CVPixelBuffer? {
        let i = min(max(0, index), frameCount - 1)
        if let b = cache[i] { return b }
        if reader == nil || i < next || i > next + 45 {
            // Going backwards: decode a run ending here so the next few
            // backward steps are already cached.
            let backwards = reader != nil && i < next && i > next - capacity * 2
            try start(at: backwards ? max(0, i - capacity + 2) : i)
        }
        var last: CVPixelBuffer?
        while next <= i {
            guard let b = step() else {
                if let e = reader?.error { reader = nil; throw e }
                // Some files end a frame early; hold the final picture.
                reader = nil
                return last ?? order.last.flatMap { cache[$0] }
            }
            last = b
        }
        return cache[i] ?? last
    }

    /// Every frame in order, for analysis. Does not touch the cache.
    func forEach(_ body: (Int, CVPixelBuffer) throws -> Bool) throws {
        try start(at: 0)
        defer { reader?.cancelReading(); reader = nil; output = nil }
        var i = 0
        while i < frameCount {
            let more = try autoreleasepool { () -> Bool in
                guard let s = output?.copyNextSampleBuffer(), let b = CMSampleBufferGetImageBuffer(s) else { return false }
                return try body(i, b)
            }
            guard more else { break }
            i += 1
        }
        if let e = reader?.error { throw e }
    }

    func drop() { cache.removeAll(); order.removeAll(); reader?.cancelReading(); reader = nil; output = nil }
}
