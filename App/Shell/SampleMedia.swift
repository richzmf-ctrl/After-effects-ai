#if DEBUG
import AVFoundation
import CoreGraphics
import ZMFCore

/// Draws and encodes small test movies. Compiled only into debug builds, for the automated tests.
enum SampleMedia {
    struct Shot { var seed: Int; var frames: Int; var zoom = 1.0; var pan = 0.0; var tint = (0.55, 0.45, 0.6) }

    /// Real cuts, zooms and a 120 BPM click track, so tests know the true answer.
    static func movie(_ url: URL, width: Int = 360, height: Int = 640, fps: Int32 = 30, shots: [Shot], clicks: Bool, transform: CGAffineTransform = .identity) async throws {
        try? FileManager.default.removeItem(at: url)
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        v.transform = transform
        w.add(v)
        let pcm: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000]
        let a = clicks ? AVAssetWriterInput(mediaType: .audio, outputSettings: pcm) : nil
        if let a { w.add(a) }
        guard w.startWriting() else { throw w.error ?? CocoaError(.fileWriteUnknown) }
        w.startSession(atSourceTime: .zero)
        let total = shots.reduce(0) { $0 + $1.frames }
        if let a {
            let n = Int(Double(total) / Double(fps) * 44100)
            var s = [Int16](repeating: 0, count: n)
            for b in stride(from: 0, to: n, by: 22050) { for i in 0..<min(3000, n - b) { s[b + i] = Int16(sin(Double(i) * 0.09) * exp(-Double(i) / 500) * 26000) } }
            var asbd = AudioStreamBasicDescription(mSampleRate: 44100, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
            var fmt: CMAudioFormatDescription?
            CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
            var block: CMBlockBuffer?, sample: CMSampleBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 2, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: n * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
            s.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: n * 2) }
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: fmt!, sampleCount: n, presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample)
            while !a.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            guard a.append(sample!) else { throw w.error ?? CocoaError(.fileWriteUnknown) }
            a.markAsFinished()
        }
        var frame = 0
        for shot in shots {
            let img = still(shot, width * 2, height * 2)
            for i in 0..<shot.frames {
                while !v.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
                let b = pb!
                CVPixelBufferLockBaseAddress(b, [])
                let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                let t = Double(i) / Double(max(1, shot.frames - 1)), z = 1 + (shot.zoom - 1) * t * 1.0, W = Double(width) * z, H = Double(height) * z
                c.interpolationQuality = .high
                c.draw(img, in: CGRect(x: (Double(width) - W) / 2 + shot.pan * t * Double(width), y: (Double(height) - H) / 2, width: W, height: H))
                CVPixelBufferUnlockBaseAddress(b, [])
                guard adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps)) else { throw w.error ?? CocoaError(.fileWriteUnknown) }
                frame += 1
            }
        }
        v.markAsFinished()
        await w.finishWriting()
        if w.status != .completed { throw w.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// A dense collage: detail everywhere, so movement is measurable.
    static func still(_ s: Shot, _ w: Int, _ h: Int) -> CGImage {
        var g = UInt64(truncatingIfNeeded: s.seed &* 7919 &+ 17)
        func r() -> Double { g = g &* 6364136223846793005 &+ 1442695040888963407; return Double(g >> 33) / Double(1 << 31) }
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.setFillColor(red: s.tint.0 * 0.5, green: s.tint.1 * 0.5, blue: s.tint.2 * 0.5, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for _ in 0..<160 {
            let l = 0.25 + r() * 1.3, d = Double(w) * (0.04 + r() * 0.2)
            c.setFillColor(red: min(1, s.tint.0 * l), green: min(1, s.tint.1 * l), blue: min(1, s.tint.2 * l), alpha: 1)
            let q = CGRect(x: r() * Double(w) - d / 2, y: r() * Double(h) - d / 2, width: d, height: d * (0.5 + r()))
            if r() < 0.5 { c.fill(q) } else { c.fillEllipse(in: q) }
        }
        return c.makeImage()!
    }

    /// Clicks at 120 BPM over a soft tone, louder from the middle on.
    static func music(_ url: URL, seconds: Double) throws {
        let rate = AudioMixer.sampleRate, n = Int(seconds * rate), beat = Int(rate / 2)
        try AudioDecoder.writeWAV((0..<n).map { i in
            let k = i % beat, loud: Float = i > n / 2 ? 0.8 : 0.45
            return loud * Float(sin(Double(k) * 2 * .pi * 70 / rate) * exp(-Double(k) / (rate * 0.06))) + 0.05 * Float(sin(Double(i) * 2 * .pi * 220 / rate))
        }, to: url)
    }

    static let referenceShots = [Shot(seed: 1, frames: 30, zoom: 1.35, tint: (0.45, 0.5, 0.75)), Shot(seed: 2, frames: 30, tint: (0.4, 0.45, 0.7)), Shot(seed: 3, frames: 45, zoom: 1.2, tint: (0.5, 0.5, 0.8))]

    /// Opens a project with a reference and two clips when the UI tests ask for it.
    @MainActor static func seedIfRequested(_ model: AppModel) async {
        let auto = ProcessInfo.processInfo.arguments.contains("-seedAuto")
        guard auto || ProcessInfo.processInfo.arguments.contains("-seedReference") else { return }
        do {
            let t = FileManager.default.temporaryDirectory, ref = t.appendingPathComponent("Reference.mov"), a = t.appendingPathComponent("Clip A.mov"), b = t.appendingPathComponent("Clip B.mov")
            try await movie(ref, shots: referenceShots, clicks: true)
            try await movie(a, shots: [Shot(seed: 11, frames: 90, tint: (0.8, 0.5, 0.35))], clicks: false)
            try await movie(b, shots: [Shot(seed: 12, frames: 90, pan: 0.1, tint: (0.4, 0.75, 0.45))], clicks: false)
            if auto {
                let song = t.appendingPathComponent("Song.wav")
                try music(song, seconds: 12)
                model.newProject(name: "Seeded", width: 1080, height: 1920, fps: 30, seconds: 3, open: .autoEdit)
                model.session?.importFiles([a, song, b], addToTimeline: false)
                return
            }
            model.newProject(name: "Seeded", width: 1080, height: 1920, fps: 30, seconds: 3, open: .reference)
            guard let s = model.session else { return }
            s.setReference(ref)
            while s.activity != nil || s.project.referenceAssetID == nil { try await Task.sleep(for: .milliseconds(100)); if s.error != nil { return } }
            s.importFiles([a, b], addToTimeline: false)
        } catch { model.alert = error.localizedDescription }
    }
}
#endif
