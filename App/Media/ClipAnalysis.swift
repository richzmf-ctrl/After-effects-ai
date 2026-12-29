import AVFoundation
import ImageIO
import Speech
import Vision
import ZMFCore

/// The measurements behind the clip tools: where a subject is, how the camera
/// shook, what was said and which pixels are a person. Everything runs on this device.
enum ClipAnalysis {
    typealias Report = @Sendable (Double) -> Void

    // MARK: Subject

    /// Positions about ten times a second between two source times.
    static func subject(_ url: URL, from: Double, to: Double, face: Bool, report: Report) async throws -> [SubjectSample] {
        let r = try await VideoFrameReader(url: url, maxSide: 960)
        let a = r.index(at: min(from, to)), b = r.index(at: max(from, to)), step = max(1, Int((r.frameRate / 10).rounded()))
        return try face ? faces(r, a, b, step, report) : anything(r, a, b, step, report)
    }

    private static func sample(_ box: CGRect, _ i: Int, _ r: VideoFrameReader) -> SubjectSample {
        // Vision's origin is bottom-left.
        SubjectSample(time: Double(i) / r.frameRate, x: box.midX, y: 1 - box.midY, size: max(box.width, box.height))
    }

    private static func faces(_ r: VideoFrameReader, _ a: Int, _ b: Int, _ step: Int, _ report: Report) throws -> [SubjectSample] {
        var out: [SubjectSample] = [], last: CGRect?
        for i in stride(from: a, through: b, by: step) {
            try Task.checkCancellation()
            guard let p = try r.frame(i) else { continue }
            let rq = VNDetectFaceRectanglesRequest()
            try VNImageRequestHandler(cvPixelBuffer: p).perform([rq])
            // Stay with the same person: nearest to the last position, or the largest face to begin with.
            let boxes = (rq.results ?? []).map(\.boundingBox)
            let pick = last.map { l in boxes.min { hypot($0.midX - l.midX, $0.midY - l.midY) < hypot($1.midX - l.midX, $1.midY - l.midY) } } ?? boxes.max { $0.width * $0.height < $1.width * $1.height }
            if let pick { out.append(sample(pick, i, r)); last = pick }
            report(Double(i - a) / Double(max(1, b - a)))
        }
        guard out.count > 1 else { throw MediaError.unsupported("No face was found in this clip.") }
        return out
    }

    private static func anything(_ r: VideoFrameReader, _ a: Int, _ b: Int, _ step: Int, _ report: Report) throws -> [SubjectSample] {
        guard let first = try r.frame(a) else { throw MediaError.unsupported("This clip could not be read.") }
        // Whatever draws the eye in the first frame is followed from there.
        let eye = VNGenerateObjectnessBasedSaliencyImageRequest(), look = VNGenerateAttentionBasedSaliencyImageRequest()
        try VNImageRequestHandler(cvPixelBuffer: first).perform([eye, look])
        let seen0 = (eye.results?.first?.salientObjects ?? []) + (look.results?.first?.salientObjects ?? [])
        guard let start = seen0.max(by: { $0.confidence < $1.confidence }) else {
            throw MediaError.unsupported("Nothing in this clip stands out enough to follow.")
        }
        var out = [sample(start.boundingBox, a, r)], seen = VNDetectedObjectObservation(boundingBox: start.boundingBox)
        let sequence = VNSequenceRequestHandler()
        for i in stride(from: a + 1, through: b, by: max(1, step / 2)) {
            try Task.checkCancellation()
            guard let p = try r.frame(i) else { continue }
            let rq = VNTrackObjectRequest(detectedObjectObservation: seen)
            rq.trackingLevel = .accurate
            try sequence.perform([rq], on: p)
            guard let o = rq.results?.first as? VNDetectedObjectObservation, o.confidence > 0.25 else { break }
            seen = o; out.append(sample(o.boundingBox, i, r))
            report(Double(i - a) / Double(max(1, b - a)))
        }
        guard out.count > 1 else { throw MediaError.unsupported("The subject was lost right away. Try a clip with a clearer subject.") }
        return out
    }

    // MARK: Camera

    /// One step per source frame. Returns the time of the first frame and the frame rate as well.
    static func camera(_ url: URL, from: Double, to: Double, report: Report) async throws -> (steps: [ClipTools.CameraStep], start: Double, rate: Double) {
        let r = try await VideoFrameReader(url: url, maxSide: 640), a = r.index(at: min(from, to)), b = r.index(at: max(from, to))
        var meter = CameraMotionMeter()
        for i in a...b {
            try Task.checkCancellation()
            guard let p = try r.frame(i), let f = AnalysisService.analysisFrame(p) else { continue }
            meter.add(f)
            if i % 5 == 0 { report(Double(i - a) / Double(max(1, b - a))) }
        }
        return (meter.steps, Double(a) / r.frameRate, r.frameRate)
    }

    // MARK: Speech

    /// Whether captions can work here, without asking for permission.
    static var speechStatus: String {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .denied, .restricted: "Off in Settings"
        default: (SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")))?.supportsOnDeviceRecognition == true ? "Ready" : "Needs an on-device dictation language"
        }
    }

    /// Words with their times. Uses Apple's on-device recogniser only; sound is never sent anywhere.
    static func words(_ url: URL, id: UUID, locale: Locale = .current) async throws -> [ClipTools.Word] {
        let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard status == .authorized else { throw MediaError.unsupported("Speech recognition is off. Turn it on in Settings > Privacy & Security > Speech Recognition.") }
        guard let recogniser = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recogniser.supportsOnDeviceRecognition else {
            throw MediaError.unsupported("This iPhone has no on-device speech model for your language. Add the language under Settings > General > Keyboard > Dictation.")
        }
        guard let pcm = try await AudioDecoder.pcm(for: url, id: id) else { throw MediaError.unsupported("This clip has no sound.") }
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("speech-\(UUID().uuidString).wav")
        try AudioDecoder.writeWAV(pcm.mono(), to: wav)
        defer { try? FileManager.default.removeItem(at: wav) }
        let rq = SFSpeechURLRecognitionRequest(url: wav)
        rq.requiresOnDeviceRecognition = true; rq.shouldReportPartialResults = true; rq.addsPunctuation = true
        let job = SpeechJob()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in job.start(recogniser, rq, c) }
        } onCancel: { job.cancel() }
    }

    /// Collects finished utterances. Newer systems restart the transcript after each pause,
    /// so everything already final is kept and only later words are added.
    private final class SpeechJob: @unchecked Sendable {
        private let lock = NSLock()
        private var task: SFSpeechRecognitionTask?
        private var words: [ClipTools.Word] = []
        private var waiting: CheckedContinuation<[ClipTools.Word], Error>?

        func start(_ r: SFSpeechRecognizer, _ rq: SFSpeechRecognitionRequest, _ c: CheckedContinuation<[ClipTools.Word], Error>) {
            lock.withLock { waiting = c }
            let t = r.recognitionTask(with: rq) { [self] result, error in
                if let result, result.isFinal || result.speechRecognitionMetadata != nil {
                    let new = result.bestTranscription.segments.map { ClipTools.Word($0.substring, $0.timestamp, $0.timestamp + $0.duration) }
                    lock.withLock { let end = words.last?.end ?? -1; words += new.filter { $0.start >= end - 0.05 && $0.end > $0.start } }
                }
                if let error { finish(words.isEmpty ? .failure(error) : .success(words)) } else if result?.isFinal == true { finish(.success(words)) }
            }
            lock.withLock { task = t }
        }
        private func finish(_ r: Result<[ClipTools.Word], Error>) {
            let c = lock.withLock { let c = waiting; waiting = nil; return c }
            c?.resume(with: r)
        }
        func cancel() { lock.withLock { task }?.cancel(); finish(.failure(CancellationError())) }
    }

    // MARK: Person matte

    /// Writes a black-and-white video, frame for frame with the clip, that is white where a person is.
    static func personMatte(_ url: URL, to out: URL, report: Report) async throws {
        let r = try await VideoFrameReader(url: url, maxSide: 1280), w = r.width, h = r.height
        let writer = try AVAssetWriter(url: out, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? MediaError.unreadable(url.lastPathComponent) }
        writer.startSession(atSourceTime: .zero)
        let rq = VNGeneratePersonSegmentationRequest(), handler = VNSequenceRequestHandler()
        rq.qualityLevel = .balanced; rq.outputPixelFormat = kCVPixelFormatType_OneComponent8
        var found = false
        do {
            for i in 0..<r.frameCount {
                try Task.checkCancellation()
                guard let p = try r.frame(i) else { break }
                try handler.perform([rq], on: p)
                guard let mask = rq.results?.first?.pixelBuffer, let pool = adaptor.pixelBufferPool else { throw MediaError.unsupported("Person detection is not available on this device.") }
                var made: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
                guard let made else { throw RenderError.outOfMemory }
                found = stretch(mask, into: made) || found
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
                guard adaptor.append(made, withPresentationTime: CMTime(value: Int64(i) * 1000, timescale: Int32((r.frameRate * 1000).rounded()))) else { throw writer.error ?? MediaError.unreadable(url.lastPathComponent) }
                if i % 5 == 0 { report(Double(i) / Double(r.frameCount)) }
            }
            guard found else { throw MediaError.unsupported("No person was found in this clip.") }
        } catch { writer.cancelWriting(); try? FileManager.default.removeItem(at: out); throw error }
        input.markAsFinished()
        await writer.finishWriting()
        if let e = writer.error { throw e }
    }

    /// Resamples the mask to the clip's size as grey BGRA. Returns whether anything is white.
    private static func stretch(_ mask: CVPixelBuffer, into b: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(mask, .readOnly); CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly); CVPixelBufferUnlockBaseAddress(b, []) }
        guard let mp = CVPixelBufferGetBaseAddress(mask)?.assumingMemoryBound(to: UInt8.self), let bp = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt32.self) else { return false }
        let mw = CVPixelBufferGetWidth(mask), mh = CVPixelBufferGetHeight(mask), mr = CVPixelBufferGetBytesPerRow(mask)
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), br = CVPixelBufferGetBytesPerRow(b) / 4
        // 8-bit fixed-point bilinear.
        let cols = (0..<w).map { x -> (Int, Int) in let u = max(0, (Double(x) + 0.5) * Double(mw) / Double(w) - 0.5); return (min(Int(u), mw - 1), Int((u - u.rounded(.down)) * 256)) }
        var white = 0
        for y in 0..<h {
            let v = max(0, (Double(y) + 0.5) * Double(mh) / Double(h) - 0.5), y0 = min(Int(v), mh - 1), y1 = min(y0 + 1, mh - 1), fy = Int((v - v.rounded(.down)) * 256)
            let a = mp + y0 * mr, c = mp + y1 * mr, o = bp + y * br
            for x in 0..<w {
                let (x0, fx) = cols[x], x1 = min(x0 + 1, mw - 1)
                let t = Int(a[x0]) * (256 - fx) + Int(a[x1]) * fx, d = Int(c[x0]) * (256 - fx) + Int(c[x1]) * fx
                let g = UInt32((t * (256 - fy) + d * fy) >> 16)
                if g > 200 { white += 1 }
                o[x] = 0xFF00_0000 | g << 16 | g << 8 | g
            }
        }
        return white > w * h / 500
    }

    // MARK: Animated GIF

    /// Constant frame rate, black where the GIF is transparent. Frames are decoded one at a time.
    static func movie(fromGIF s: CGImageSource, to out: URL) async throws {
        let n = CGImageSourceGetCount(s)
        guard let first = CGImageSourceCreateImageAtIndex(s, 0, nil) else { throw MediaError.unreadable("GIF") }
        // Browsers play delays under 0.02 s as 0.1 s.
        let delays = (0..<n).map { i -> Double in
            let p = CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [CFString: Any], g = p?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let d = (g?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (g?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            return d < 0.015 ? 0.1 : d
        }
        let fps = Int32(min(max((1 / delays.min()!).rounded(), 10), 50)), k = min(1, 1920 / Double(max(first.width, first.height)))
        let w = max(2, Int(Double(first.width) * k) / 2 * 2), h = max(2, Int(Double(first.height) * k) / 2 * 2)
        let writer = try AVAssetWriter(url: out, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(2_000_000, w * h * 8)]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? MediaError.unreadable("GIF") }
        writer.startSession(atSourceTime: .zero)
        do {
            var end = 0.0, frame = 0
            for i in 0..<n {
                try Task.checkCancellation()
                end += delays[i]
                guard let image = CGImageSourceCreateImageAtIndex(s, i, nil) else { continue }
                while Double(frame) / Double(fps) < end - 1e-6 || frame == 0 {
                    var made: CVPixelBuffer?
                    guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == 0, let made else { throw RenderError.outOfMemory }
                    CVPixelBufferLockBaseAddress(made, [])
                    let c = CGContext(data: CVPixelBufferGetBaseAddress(made), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(made), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                    c?.setFillColor(red: 0, green: 0, blue: 0, alpha: 1); c?.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    c?.interpolationQuality = .high
                    c?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                    CVPixelBufferUnlockBaseAddress(made, [])
                    while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
                    guard adaptor.append(made, withPresentationTime: CMTime(value: Int64(frame), timescale: fps)) else { throw writer.error ?? MediaError.unreadable("GIF") }
                    frame += 1
                }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: Int64(frame), timescale: fps))
        } catch { writer.cancelWriting(); try? FileManager.default.removeItem(at: out); throw error }
        await writer.finishWriting()
        if let e = writer.error { throw e }
    }

    // MARK: Proxies

    /// A 960×540-class copy for smooth previews; exports always read the original.
    static func proxy(_ url: URL, to out: URL) async throws {
        guard let e = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPreset960x540) else { throw MediaError.unreadable(url.lastPathComponent) }
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: out)
        try await e.export(to: out, as: .mp4)
    }
}
