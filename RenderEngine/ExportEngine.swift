import AVFoundation
import ImageIO
import Metal
import UniformTypeIdentifiers
import VideoToolbox
import ZMFCore

struct ExportSettings: Codable, Equatable, Sendable {
    enum Format: String, Codable, CaseIterable, Sendable {
        case h264, hevc, hevcAlpha, prores422, prores4444, png, wav, m4a
        var title: String {
            switch self {
            case .h264: "H.264"
            case .hevc: "HEVC"
            case .hevcAlpha: "HEVC with alpha"
            case .prores422: "ProRes 422"
            case .prores4444: "ProRes 4444 (alpha)"
            case .png: "PNG sequence"
            case .wav: "WAV audio"
            case .m4a: "M4A audio"
            }
        }
        var isAudioOnly: Bool { self == .wav || self == .m4a }
        var hasAlpha: Bool { self == .hevcAlpha || self == .prores4444 || self == .png }
        var codec: AVVideoCodecType? {
            switch self {
            case .h264: .h264
            case .hevc: .hevc
            case .hevcAlpha: .hevcWithAlpha
            case .prores422: .proRes422
            case .prores4444: .proRes4444
            default: nil
            }
        }
        /// Compressed video may be MP4; the professional codecs need MOV.
        var allowsMP4: Bool { self == .h264 || self == .hevc }
    }

    var format = Format.h264
    var mp4 = true
    /// Pixels on the short side.
    var shortSide = 1080
    var frameRate = 30.0
    /// nil picks a rate from size and frame rate.
    var megabitsPerSecond: Double?
    var transparent = false

    var fileExtension: String {
        switch format {
        case .wav: "wav"
        case .m4a: "m4a"
        case .png: "png"
        default: mp4 && format.allowsMP4 ? "mp4" : "mov"
        }
    }

    func bitrate(_ w: Int, _ h: Int) -> Int {
        if let m = megabitsPerSecond { return Int(m * 1_000_000) }
        let bpp = format == .h264 ? 0.14 : 0.09
        return Int(Double(w * h) * max(24, frameRate) * bpp)
    }

    struct Preset: Identifiable { let id: String; let settings: ExportSettings }
    static let presets: [Preset] = [
        .init(id: "TikTok", settings: .init(format: .h264, shortSide: 1080, frameRate: 60)),
        .init(id: "Instagram Reels", settings: .init(format: .h264, shortSide: 1080, frameRate: 30)),
        .init(id: "YouTube Shorts", settings: .init(format: .h264, shortSide: 1080, frameRate: 60)),
        .init(id: "YouTube 4K", settings: .init(format: .hevc, shortSide: 2160, frameRate: 60)),
        .init(id: "Cinematic 24", settings: .init(format: .hevc, shortSide: 2160, frameRate: 24)),
    ]
}

enum ExportError: LocalizedError {
    case unsupported(String), failed(String), noSpace, empty
    var errorDescription: String? {
        switch self {
        case .unsupported(let s): s
        case .failed(let s): "Export failed: \(s)"
        case .noSpace: "There isn't enough free storage for this export."
        case .empty: "This composition has nothing to export."
        }
    }
}

enum ExportEngine {
    /// Asks the system which encoders exist instead of guessing from the model.
    static func isSupported(_ f: ExportSettings.Format, width: Int, height: Int) -> Bool {
        guard let c = f.codec else { return true }
        let type: CMVideoCodecType = switch c {
        case .h264: kCMVideoCodecType_H264
        case .hevc: kCMVideoCodecType_HEVC
        case .hevcWithAlpha: kCMVideoCodecType_HEVCWithAlpha
        case .proRes422: kCMVideoCodecType_AppleProRes422
        default: kCMVideoCodecType_AppleProRes4444
        }
        var s: VTCompressionSession?
        let r = VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: type, encoderSpecification: nil,
                                           imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        if let s { VTCompressionSessionInvalidate(s) }
        return r == noErr
    }

    static func size(_ comp: Composition, _ s: ExportSettings) -> (Int, Int) {
        CompositionRenderer.outputSize(comp, scale: Double(s.shortSide) / Double(min(comp.width, comp.height)))
    }

    /// Writes to `url` (a folder for PNG sequences). Cancelling the task stops
    /// promptly and removes partial output.
    ///
    /// With a `parts` folder, a long video is rendered in pieces that stay there. Calling again with
    /// the same project, settings and folder continues after the last finished piece. The caller deletes the folder.
    static func export(_ project: Project, package: URL, settings: ExportSettings, to url: URL, renderer: CompositionRenderer? = nil, parts: URL? = nil, partSeconds: Double = 5,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        let comp = project.main
        guard comp.durationFrames > 0 else { throw ExportError.empty }
        try? FileManager.default.removeItem(at: url)
        do {
            let sources = try await AudioDecoder.sources(for: project, package: package)
            let mixer = AudioMixer(project: project, sources: sources)
            if settings.format.isAudioOnly {
                guard !sources.isEmpty else { throw ExportError.unsupported("This project has no audible audio to export.") }
                try await write(project, comp, mixer, nil, settings, url, progress)
            } else {
                let (w, h) = size(comp, settings)
                guard isSupported(settings.format, width: w, height: h) else {
                    throw ExportError.unsupported("This device can't encode \(settings.format.title) at \(w)×\(h).")
                }
                let r = try renderer ?? CompositionRenderer(package: package)
                if settings.format == .png { try await writeImages(project, comp, r, settings, url, parts, progress) }
                else if let parts, comp.duration > partSeconds * 2 { try await writeParts(project, comp, sources.isEmpty ? nil : mixer, r, settings, url, parts, partSeconds, progress) }
                else { try await write(project, comp, sources.isEmpty ? nil : mixer, r, settings, url, progress) }
                await r.purge()
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            if (error as NSError).code == AVError.diskFull.rawValue || (error as NSError).code == NSFileWriteOutOfSpaceError { throw ExportError.noSpace }
            throw error
        }
    }

    private static func renderSettings(_ comp: Composition, _ s: ExportSettings) -> RenderSettings {
        RenderSettings(scale: Double(s.shortSide) / Double(min(comp.width, comp.height)), motionBlurSamples: 16, transparentBackground: s.transparent && s.format.hasAlpha)
    }

    private static func writeImages(_ p: Project, _ comp: Composition, _ r: CompositionRenderer, _ s: ExportSettings, _ url: URL, _ parts: URL?, _ progress: @escaping @Sendable (Double) -> Void) async throws {
        let dir = parts?.appendingPathComponent("frames", isDirectory: true) ?? url, fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let rs = renderSettings(comp, s), n = frames(comp, s)
        for i in 0..<n {
            try Task.checkCancellation()
            let u = dir.appendingPathComponent(String(format: "frame_%05d.png", i)), draft = u.appendingPathExtension("part")
            if fm.fileExists(atPath: u.path) { progress(Double(i + 1) / Double(n)); continue }
            let f = try await r.render(p, comp, frame: Double(i) * comp.frameRate / s.frameRate, settings: rs)
            guard let img = f.cgImage(), let d = CGImageDestinationCreateWithURL(draft as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw ExportError.failed("could not create image") }
            CGImageDestinationAddImage(d, img, nil)
            guard CGImageDestinationFinalize(d) else { throw ExportError.noSpace }
            try? fm.removeItem(at: u)
            try fm.moveItem(at: draft, to: u)
            progress(Double(i + 1) / Double(n))
        }
        if dir != url { try fm.moveItem(at: dir, to: url) }
    }

    /// Renders pieces of a few seconds, then joins them without encoding the picture again.
    private static func writeParts(_ project: Project, _ comp: Composition, _ mixer: AudioMixer?, _ renderer: CompositionRenderer, _ s: ExportSettings, _ url: URL, _ folder: URL, _ seconds: Double,
                                   _ progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default, total = frames(comp, s), length = max(1, Int((seconds * s.frameRate).rounded()))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // A piece gets its final name only once it is complete.
        func piece(_ name: String, _ make: (URL) async throws -> Void) async throws -> URL {
            let u = folder.appendingPathComponent(name)
            if fm.fileExists(atPath: u.path) { return u }
            let draft = folder.appendingPathComponent("draft-" + name)
            try? fm.removeItem(at: draft)
            try await make(draft)
            try fm.moveItem(at: draft, to: u)
            return u
        }
        func time(_ frame: Int) -> CMTime { CMTime(value: Int64((Double(frame) * 60000 / s.frameRate).rounded()), timescale: 60000) }

        let movie = AVMutableComposition()
        guard let picture = movie.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw ExportError.failed("the pieces could not be joined") }
        // Tracks don't keep their files open, so hold on to them until everything is joined.
        var open: [AVURLAsset] = []
        for start in stride(from: 0, to: total, by: length) {
            let end = min(total, start + length)
            let u = try await piece(String(format: "part-%05d.mov", start / length)) { draft in
                try await write(project, comp, nil, renderer, s, draft, as: .mov, frames: start..<end) { progress((Double(start) + $0 * Double(end - start)) / Double(total) * 0.97) }
            }
            progress(Double(end) / Double(total) * 0.97)
            let asset = AVURLAsset(url: u)
            open.append(asset)
            guard let t = try await asset.loadTracks(withMediaType: .video).first else { throw ExportError.failed("a piece is damaged") }
            try picture.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeSubtract(time(end), time(start))), of: t, at: time(start))
        }
        if let mixer {
            var sound = s
            sound.format = s.format == .prores422 || s.format == .prores4444 ? .wav : .m4a
            let u = try await piece("sound.\(sound.fileExtension)") { try await write(project, comp, mixer, nil, sound, $0) { _ in } }
            let asset = AVURLAsset(url: u), length = try await asset.load(.duration)
            open.append(asset)
            if let t = try await asset.loadTracks(withMediaType: .audio).first, let track = movie.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(time(total), length)), of: t, at: .zero)
            }
        }
        try Task.checkCancellation()
        guard let join = AVAssetExportSession(asset: movie, presetName: AVAssetExportPresetPassthrough) else { throw ExportError.failed("the pieces could not be joined") }
        join.shouldOptimizeForNetworkUse = true
        try await join.export(to: url, as: s.fileExtension == "mp4" ? .mp4 : .mov)
        withExtendedLifetime(open) {}
        progress(1)
    }

    private static func frames(_ c: Composition, _ s: ExportSettings) -> Int { max(1, Int((c.duration * s.frameRate).rounded())) }

    private static func write(_ project: Project, _ comp: Composition, _ mixer: AudioMixer?, _ renderer: CompositionRenderer?, _ s: ExportSettings, _ url: URL,
                              as fileType: AVFileType? = nil, frames part: Range<Int>? = nil, _ progress: @escaping @Sendable (Double) -> Void) async throws {
        let type: AVFileType = fileType ?? { switch s.fileExtension { case "mp4": .mp4; case "wav": .wav; case "m4a": .m4a; default: .mov } }()
        let writer = try AVAssetWriter(outputURL: url, fileType: type)
        writer.shouldOptimizeForNetworkUse = true
        var video: AVAssetWriterInput?, adaptor: AVAssetWriterInputPixelBufferAdaptor?
        if let codec = s.format.codec, renderer != nil {
            let (w, h) = size(comp, s)
            var o: [String: Any] = [AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]]
            if codec == .h264 || codec == .hevc || codec == .hevcWithAlpha {
                var c: [String: Any] = [AVVideoAverageBitRateKey: s.bitrate(w, h), AVVideoExpectedSourceFrameRateKey: Int(s.frameRate.rounded()), AVVideoMaxKeyFrameIntervalDurationKey: 2]
                if codec == .h264 { c[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
                o[AVVideoCompressionPropertiesKey] = c
            }
            guard writer.canApply(outputSettings: o, forMediaType: .video) else { throw ExportError.unsupported("These video settings aren't supported on this device.") }
            let v = AVAssetWriterInput(mediaType: .video, outputSettings: o)
            v.expectsMediaDataInRealTime = false
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
            writer.add(v); video = v
        }
        var audio: AVAssetWriterInput?
        if mixer != nil {
            let pcm: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24,
                                      AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
            let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000]
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: s.format == .wav || s.format == .prores422 || s.format == .prores4444 ? pcm : aac)
            a.expectsMediaDataInRealTime = false
            writer.add(a); audio = a
        }
        guard writer.startWriting() else { throw writer.error ?? ExportError.failed("the file could not be created") }
        writer.startSession(atSourceTime: .zero)

        let range = part ?? 0..<frames(comp, s), total = range.count, samples = Int(Double(total) / s.frameRate * AudioMixer.sampleRate), chunk = 4800, rs = renderSettings(comp, s)
        let scale: Int32 = 60000
        var vi = 0, ai = 0, videoDone = video == nil, audioDone = audio == nil
        do {
            while !videoDone || !audioDone {
                try Task.checkCancellation()
                guard writer.status == .writing else { throw writer.error ?? ExportError.failed("the encoder stopped") }
                var worked = false
                // The writer decides how far one stream may run ahead. Holding audio back here can
                // deadlock: it may refuse video until it has more audio.
                if let a = audio, !audioDone, a.isReadyForMoreMediaData, let mixer {
                    let n = min(chunk, samples - ai)
                    if n > 0 {
                        let b = try sampleBuffer(mixer.render(comp, from: ai, count: n), at: ai)
                        guard a.append(b) else { throw writer.error ?? ExportError.failed("audio was rejected") }
                        ai += n
                    }
                    if ai >= samples { a.markAsFinished(); audioDone = true }
                    worked = true
                }
                if let v = video, !videoDone, v.isReadyForMoreMediaData, let adaptor, let renderer {
                    guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? ExportError.failed("no encoder buffers") }
                    var buf: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buf)
                    guard let buf else { throw RenderError.outOfMemory }
                    try await renderer.render(project, comp, frame: Double(range.lowerBound + vi) * comp.frameRate / s.frameRate, settings: rs, into: buf)
                    let t = CMTime(value: Int64((Double(vi) * Double(scale) / s.frameRate).rounded()), timescale: scale)
                    guard adaptor.append(buf, withPresentationTime: t) else { throw writer.error ?? ExportError.failed("a frame was rejected") }
                    vi += 1
                    if vi >= total { v.markAsFinished(); videoDone = true }
                    worked = true
                }
                progress(video == nil ? Double(ai) / Double(max(1, samples)) : Double(vi) / Double(total) * 0.99)
                if !worked { try await Task.sleep(for: .milliseconds(3)) }
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(Double(total) / s.frameRate * Double(scale)), timescale: scale))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? ExportError.failed("the file could not be finished") }
        progress(1)
    }

    private static func sampleBuffer(_ b: StereoBuffer, at sample: Int) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(mSampleRate: AudioMixer.sampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                               mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var fmt: CMAudioFormatDescription?, block: CMBlockBuffer?, out: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
        var x = [Float](repeating: 0, count: b.count * 2)
        for i in 0..<b.count { x[i * 2] = b.left[i]; x[i * 2 + 1] = b.right[i] }
        let bytes = x.count * 4
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let fmt, let block else { throw RenderError.outOfMemory }
        CMBlockBufferReplaceDataBytes(with: x, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: fmt, sampleCount: b.count,
                                                             presentationTimeStamp: CMTime(value: Int64(sample), timescale: 48000), packetDescriptions: nil, sampleBufferOut: &out)
        guard let out else { throw RenderError.outOfMemory }
        return out
    }
}
