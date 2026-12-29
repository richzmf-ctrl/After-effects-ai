import Foundation
@testable import ZMFCore

/// Procedural footage with exactly known content, motion and grading.
struct Scene {
    var seed: UInt64
    var tint = [1.0, 1.0, 1.0]
    private var blobs: [(x: Double, y: Double, r: Double, c: [Double])] = []

    init(seed: UInt64, tint: [Double] = [1, 1, 1]) {
        self.seed = seed; self.tint = tint
        var g = SplitMix(seed: seed)
        blobs = (0..<260).map { _ -> (x: Double, y: Double, r: Double, c: [Double]) in
            // Channels of real pictures are strongly correlated.
            let x = g.unit() * 3 - 1, y = g.unit() * 3 - 1, r = 0.05 + g.unit() * 0.13, l = g.unit()
            return (x, y, r, (0..<3).map { _ in 0.7 * l + 0.3 * g.unit() })
        }
    }

    /// `x`,`y` shift the picture (fractions of width/height); `scale` enlarges it.
    func frame(x: Double = 0, y: Double = 0, scale: Double = 1, rotation: Double = 0, gain: Double = 1, lift: Double = 0,
               rgbShift: Double = 0, w: Int = 90, h: Int = 160) -> AnalysisFrame {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        let asp = Double(h) / Double(w), c = cos(-rotation * .pi / 180) / scale, s = sin(-rotation * .pi / 180) / scale
        func sample(_ i: Double, _ j: Double, _ ch: Int) -> Double {
            let u = (i + 0.5) / Double(w) - 0.5 - x, v = ((j + 0.5) / Double(h) - 0.5 - y) * asp
            let a = c * u - s * v + 0.5, b = s * u + c * v + 0.5 * asp
            var o = 0.25
            for q in blobs {
                let dx = a - q.x, dy = b - q.y * asp, d = (dx * dx + dy * dy) / (q.r * q.r)
                if d < 4 { let k = max(0, min(1, (1.15 - d) * 4)); o = o * (1 - k) + q.c[ch] * k }
            }
            return o * tint[ch] * gain + lift
        }
        for j in 0..<h { for i in 0..<w { for ch in 0..<3 {
            let off = ch == 0 ? rgbShift * Double(w) : ch == 2 ? -rgbShift * Double(w) : 0
            px[(j * w + i) * 4 + ch] = UInt8(max(0, min(1, sample(Double(i) - off, Double(j), ch))) * 255)
        } } }
        return AnalysisFrame(width: w, height: h, rgba: px)
    }
}

func blend(_ a: AnalysisFrame, _ b: AnalysisFrame, _ t: Double) -> AnalysisFrame {
    AnalysisFrame(width: a.width, height: a.height, rgba: zip(a.rgba, b.rgba).map { UInt8(Double($0) * (1 - t) + Double($1) * t) })
}

func analyse(_ frames: [AnalysisFrame], fps: Double = 30) -> ReferenceBlueprint {
    var s = ReferenceAnalysisSession(width: 1080, height: 1920, frameRate: fps)
    frames.forEach { s.add($0) }
    return s.finish()
}

func clickTrack(bpm: Double, seconds: Double, rate: Double = 22050, offset: Double = 0.2, from: Double = 0) -> [Float] {
    var x = [Float](repeating: 0, count: Int(seconds * rate))
    var g = SplitMix(seed: 9)
    var t = offset
    while t < seconds {
        if t >= from {
            let a = Int(t * rate)
            for i in 0..<Int(0.09 * rate) where a + i < x.count {
                let k = Double(i) / rate
                x[a + i] += Float(0.7 * exp(-k * 45) * sin(2 * .pi * 70 * k) + 0.25 * exp(-k * 200) * (g.unit() - 0.5))
            }
        }
        t += 60 / bpm
    }
    return x
}

func testProject(clips: Int = 3, length: Int = 30) -> Project {
    var c = Composition(name: "Main", durationFrames: clips * length)
    var assets: [MediaAsset] = []
    for i in 0..<clips {
        var a = MediaAsset(name: "clip\(i).mov", kind: .video, fileName: "clip\(i).mov", duration: 10, width: 1920, height: 1080, frameRate: 30, hasAudio: true)
        a.descriptors = [ShotDescriptor()]
        assets.append(a)
        c.layers.append(Layer(name: "Clip \(i + 1)", content: .video(assetID: a.id), startFrame: i * length, durationFrames: length))
    }
    var p = Project(name: "Test", composition: c, date: Date(timeIntervalSince1970: 1_000_000))
    p.assets = assets
    return p
}
