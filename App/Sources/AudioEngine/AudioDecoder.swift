import AVFoundation
import ZMFCore

/// Decoded audio stored as interleaved stereo Float32 at 48 kHz and memory
/// mapped, so long files cost disk space rather than RAM.
struct MappedPCM: PCMSource {
    let data: Data
    var frameCount: Int { data.count / 8 }
    func read(from start: Int, count: Int) -> StereoBuffer {
        var out = StereoBuffer(count: count)
        let a = max(0, start), b = min(frameCount, start + count)
        guard a < b else { return out }
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Float] in
            let p = raw.bindMemory(to: Float.self)
            for i in a..<b { out.left[i - start] = p[i * 2]; out.right[i - start] = p[i * 2 + 1] }
        }
        return out
    }
    func mono() -> [Float] {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Float] in
            let p = raw.bindMemory(to: Float.self)
            return (0..<frameCount).map { (i: Int) -> Float in
                let l = p[i * 2], r = p[i * 2 + 1]
                return (l + r) * 0.5
            }
        }
    }
}

enum AudioDecoder {
    static var cacheFolder: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pcm") }

    /// Returns nil when the file has no audio track.
    static func pcm(for url: URL, id: UUID) async throws -> MappedPCM? {
        let fm = FileManager.default
        try fm.createDirectory(at: cacheFolder, withIntermediateDirectories: true)
        let dst = cacheFolder.appendingPathComponent("\(id.uuidString).f32")
        if fm.fileExists(atPath: dst.path) { return MappedPCM(data: try Data(contentsOf: dst, options: .alwaysMapped)) }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: AudioMixer.sampleRate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? MediaError.unreadable(url.lastPathComponent) }
        let tmp = dst.appendingPathExtension(UUID().uuidString)
        fm.createFile(atPath: tmp.path, contents: nil)
        let file = try FileHandle(forWritingTo: tmp)
        defer { try? file.close(); try? fm.removeItem(at: tmp) }
        while let s = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(s) else { continue }
            var d = Data(count: CMBlockBufferGetDataLength(block))
            d.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            try file.write(contentsOf: d)
        }
        if let e = reader.error { throw e }
        try file.close()
        try? fm.removeItem(at: dst)
        try fm.moveItem(at: tmp, to: dst)
        return MappedPCM(data: try Data(contentsOf: dst, options: .alwaysMapped))
    }

    static func writeWAV(_ x: [Float], to url: URL) throws {
        let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioMixer.sampleRate, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: AudioMixer.sampleRate, AVNumberOfChannelsKey: 1,
                                                               AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
        var i = 0
        while i < x.count {
            let n = min(65536, x.count - i)
            let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!
            b.frameLength = AVAudioFrameCount(n)
            x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress! + i, count: n) }
            try file.write(from: b)
            i += n
        }
    }

    /// 22 kHz mono is what the beat detector expects.
    static func analysisSamples(_ p: MappedPCM) -> ([Float], Double) {
        p.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> ([Float], Double) in
            let s = raw.bindMemory(to: Float.self), n = p.frameCount / 2
            // Averaging pairs halves the rate and filters in one go.
            let mono = (0..<n).map { (i: Int) -> Float in
                let a = s[i * 4] + s[i * 4 + 1], b = s[i * 4 + 2] + s[i * 4 + 3]
                return (a + b) * 0.25
            }
            return (mono, AudioMixer.sampleRate / 2)
        }
    }

    /// Everything a mixer needs for a project. Files without audio are skipped.
    static func sources(for project: Project, package: URL) async throws -> [UUID: PCMSource] {
        var out: [UUID: PCMSource] = [:]
        let used = Set(project.compositions.flatMap(\.layers).filter { !$0.isMuted }.compactMap(\.content.assetID))
        for a in project.assets where a.hasAudio && used.contains(a.id) {
            if let p = try? await pcm(for: ProjectArchive.mediaURL(a, in: package), id: a.id) { out[a.id] = p }
        }
        return out
    }
}
