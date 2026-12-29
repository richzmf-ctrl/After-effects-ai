import AVFoundation
import CoreVideo
import Vision
import ZMFCore

/// Bridges AVFoundation and Vision to the portable analysis engine.
enum AnalysisService {
    struct Progress: Sendable { var stage: String; var fraction: Double }
    typealias Report = @Sendable (Progress) -> Void

    static func analysisFrame(_ b: CVPixelBuffer) -> AnalysisFrame? {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return nil }
        return AnalysisFrame(bgra: UnsafeRawBufferPointer(start: base, count: CVPixelBufferGetDataSize(b)), bytesPerRow: CVPixelBufferGetBytesPerRow(b),
                             width: CVPixelBufferGetWidth(b), height: CVPixelBufferGetHeight(b))
    }

    /// Reads every frame of the reference: cuts, motion, colour, effects, text and sound.
    static func reference(url: URL, assetID: UUID, report: @escaping Report) async throws -> ReferenceBlueprint {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
        let (natural, tf) = try await track.load(.naturalSize, .preferredTransform)
        let size = natural.applying(tf)
        // Decoding at four times the analysis size and averaging avoids aliasing.
        let reader = try await VideoFrameReader(url: url, maxSide: 640)
        var session = ReferenceAnalysisSession(width: Int(abs(size.width).rounded()), height: Int(abs(size.height).rounded()), frameRate: reader.frameRate)
        report(Progress(stage: "Measuring cuts, motion and colour", fraction: 0))
        try reader.forEach { i, b in
            try Task.checkCancellation()
            guard let f = analysisFrame(b) else { return false }
            session.add(f)
            if i % 10 == 0 { report(Progress(stage: "Measuring cuts, motion and colour", fraction: 0.8 * Double(i) / Double(reader.frameCount))) }
            return true
        }
        guard session.frameCount > 1 else { throw MediaError.unreadable(url.lastPathComponent) }

        report(Progress(stage: "Finding on-screen text", fraction: 0.8))
        let texts = try await text(url: url, frameRate: reader.frameRate, count: session.frameCount) { report(Progress(stage: "Finding on-screen text", fraction: 0.8 + 0.1 * $0)) }

        report(Progress(stage: "Listening for beats and drops", fraction: 0.9))
        var audio: AudioBlueprint?
        if let pcm = try await AudioDecoder.pcm(for: url, id: assetID) {
            let (x, rate) = AudioDecoder.analysisSamples(pcm)
            audio = AudioAnalyzer.analyze(x, sampleRate: rate)
        }
        try Task.checkCancellation()
        report(Progress(stage: "Building the blueprint", fraction: 0.97))
        let bp = session.finish(audio: audio, texts: texts)
        report(Progress(stage: "Done", fraction: 1))
        return bp
    }

    /// Measures a rendered reconstruction with the same analyser.
    static func reconstruction(_ project: Project, package: URL, renderer: CompositionRenderer, report: @escaping Report) async throws -> ReferenceBlueprint {
        let c = project.main
        var session = ReferenceAnalysisSession(width: c.width, height: c.height, frameRate: c.frameRate)
        let s = RenderSettings(scale: 640 / Double(max(c.width, c.height)), motionBlurSamples: 6, flow: .off)
        for i in 0..<c.durationFrames {
            try Task.checkCancellation()
            let f = try await renderer.render(project, c, frame: Double(i), settings: s)
            let bytes = f.bytes()
            if let a = bytes.withUnsafeBytes({ AnalysisFrame(bgra: $0, bytesPerRow: f.texture.width * 4, width: f.texture.width, height: f.texture.height) }) { session.add(a) }
            if i % 5 == 0 { report(Progress(stage: "Measuring your edit", fraction: Double(i) / Double(c.durationFrames))) }
        }
        // Beats come from the real mix, not from the reference.
        let sources = try await AudioDecoder.sources(for: project, package: package)
        var audio: AudioBlueprint?
        if !sources.isEmpty {
            let mixer = AudioMixer(project: project, sources: sources), total = Int(c.duration * AudioMixer.sampleRate)
            var x: [Float] = []; x.reserveCapacity(total / 2 + 1)
            for at in stride(from: 0, to: total, by: 48000) {
                try Task.checkCancellation()
                let b = mixer.render(c, from: at, count: min(48000, total - at))
                for i in stride(from: 0, to: b.count - 1, by: 2) { x.append((b.left[i] + b.left[i + 1] + b.right[i] + b.right[i + 1]) * 0.25) }
            }
            audio = AudioAnalyzer.analyze(x, sampleRate: AudioMixer.sampleRate / 2)
        }
        var bp = session.finish(audio: audio)
        // Text layers are known exactly; no need to read them back from pixels.
        bp.texts = c.layers.compactMap { (l: Layer) -> ReferenceBlueprint.TextSegment? in
            guard case .text(let t) = l.content, l.isVisible else { return nil }
            let cw = Double(c.width), ch = Double(c.height)
            let h: Double = t.size / 0.85 / ch
            let x: Double = l.transform.positionX.value(at: 0) / cw + 0.5
            let y: Double = l.transform.positionY.value(at: 0) / ch + 0.5
            let w: Double = min(0.96, Double(t.string.count) * t.size * 0.55 / cw)
            return .init(string: t.string, startFrame: l.startFrame, endFrame: l.endFrame, x: x - w / 2, y: y - h / 2, width: w, height: h, confidence: 1)
        }
        return bp
    }

    private static func text(url: URL, frameRate: Double, count: Int, progress: (Double) -> Void) async throws -> [ZMFCore.TextObservation] {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 1280, height: 1280)
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        let step = max(1, Int(frameRate * max(0.33, Double(count) / frameRate / 240)))
        var out: [ZMFCore.TextObservation] = []
        for f in stride(from: 0, to: count, by: step) {
            try Task.checkCancellation()
            guard let img = try? await g.image(at: CMTime(seconds: (Double(f) + 0.5) / frameRate, preferredTimescale: 60000)).image else { continue }
            let rq = VNRecognizeTextRequest()
            rq.recognitionLevel = .accurate; rq.usesLanguageCorrection = true; rq.minimumTextHeight = 0.02
            try? VNImageRequestHandler(cgImage: img).perform([rq])
            for o in rq.results ?? [] {
                guard let c = o.topCandidates(1).first, c.confidence > 0.4, c.string.count > 1 else { continue }
                let b = o.boundingBox // Vision's origin is bottom-left.
                out.append(ZMFCore.TextObservation(frame: f, string: c.string, x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height, confidence: Double(c.confidence)))
            }
            progress(Double(f) / Double(count))
        }
        return out
    }

    /// One descriptor per second of footage, for matching and colour transfer.
    static func descriptors(_ a: MediaAsset, url: URL, report: @escaping @Sendable (Double) -> Void) async throws -> [ShotDescriptor] {
        switch a.kind {
        case .audio, .model: return []
        case .image:
            guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let img = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary),
                  let b = MetalContext.makePixelBuffer(img.width, img.height) else { throw MediaError.unreadable(a.name) }
            CVPixelBufferLockBaseAddress(b, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b),
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            c?.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            CVPixelBufferUnlockBaseAddress(b, [])
            var s2 = ReferenceAnalysisSession(width: a.width, height: a.height, frameRate: 1)
            guard let f = analysisFrame(b) else { return [] }
            s2.add(f)
            return s2.descriptors().map { locate($0, in: b) }
        case .video:
            let r = try await VideoFrameReader(url: url, maxSide: 640)
            var s = ReferenceAnalysisSession(width: a.width, height: a.height, frameRate: r.frameRate)
            let per = max(1, Int(r.frameRate)), mid = per / 2
            var found: [Int: ShotDescriptor] = [:]
            try r.forEach { i, b in
                try Task.checkCancellation()
                guard let f = analysisFrame(b) else { return false }
                s.add(f)
                if i % per == mid || i == 0 { found[i / per] = locate(ShotDescriptor(), in: b); report(Double(i) / Double(r.frameCount)) }
                return true
            }
            return s.descriptors().enumerated().map { i, d in
                var d = d
                if let l = found[i] ?? found[i - 1] { d.subjectX = l.subjectX; d.subjectY = l.subjectY; d.subjectSize = l.subjectSize; d.hasFace = l.hasFace }
                return d
            }
        }
    }

    /// Faces first, then whatever draws the eye.
    private static func locate(_ d: ShotDescriptor, in b: CVPixelBuffer) -> ShotDescriptor {
        var d = d
        let faces = VNDetectFaceRectanglesRequest(), eye = VNGenerateAttentionBasedSaliencyImageRequest()
        let h = VNImageRequestHandler(cvPixelBuffer: b)
        try? h.perform([faces])
        if let f = faces.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
            d.subjectX = f.boundingBox.midX; d.subjectY = 1 - f.boundingBox.midY; d.subjectSize = f.boundingBox.height; d.hasFace = true
            return d
        }
        try? h.perform([eye])
        if let o = eye.results?.first?.salientObjects?.max(by: { $0.confidence < $1.confidence }) {
            d.subjectX = o.boundingBox.midX; d.subjectY = 1 - o.boundingBox.midY; d.subjectSize = o.boundingBox.height
        }
        return d
    }
}
