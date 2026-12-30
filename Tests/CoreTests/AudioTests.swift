import Foundation
import Testing
@testable import ZMFCore

@Suite struct AudioTests {
    @Test(arguments: [90.0, 120, 128, 150, 174]) func findsTempoAndBeats(bpm: Double) {
        let a = AudioAnalyzer.analyze(clickTrack(bpm: bpm, seconds: 16), sampleRate: 22050)
        // Half and double time are musically equivalent readings.
        let ratio = a.bpm / bpm
        #expect([0.5, 1, 2].contains { abs(ratio - $0) < 0.02 }, "\(bpm) read as \(a.bpm)")
        let period = 60 / bpm
        let errors = a.beats.map { b -> Double in let k = ((b - 0.2) / period).rounded(); return abs(b - 0.2 - k * period) }
        #expect(a.beats.count > 6)
        #expect(errors.max()! < 0.035, "worst beat error \(errors.max()!)")
    }

    @Test func onsetTiming() {
        let a = AudioAnalyzer.analyze(clickTrack(bpm: 120, seconds: 8), sampleRate: 22050)
        for k in 0..<15 { let t = 0.2 + Double(k) * 0.5; #expect(a.onsets.contains { abs($0.time - t) < 0.03 }) }
    }

    @Test func silenceAndNoiseMakeNoBeats() {
        let s = AudioAnalyzer.analyze([Float](repeating: 0, count: 22050 * 4), sampleRate: 22050)
        #expect(s.bpm == 0 && s.beats.isEmpty && s.quietSections.count == 1)
        var g = SplitMix(seed: 3)
        let n = AudioAnalyzer.analyze((0..<22050 * 8).map { _ in Float(g.unit() - 0.5) }, sampleRate: 22050)
        #expect(n.bpmConfidence < 0.15)
    }

    @Test func dropAndQuiet() {
        var x = clickTrack(bpm: 120, seconds: 16, from: 8)
        for i in 0..<(8 * 22050) { x[i] += 0.02 * Float(sin(Double(i) * 0.05)) }
        let a = AudioAnalyzer.analyze(x, sampleRate: 22050)
        #expect(a.drops.contains { abs($0.time - 8.2) < 0.5 }, "\(a.drops)")
    }

    /// Talking can be as loud as the song that follows; the bass starting is the drop.
    @Test func bassGivesTheDropAway() {
        let rate = 22050.0, bpm = 120.0
        var g = SplitMix(seed: 5)
        var x: [Float] = []
        for i in 0..<Int(rate * 24) {
            let t = Double(i) / rate, beat = t.truncatingRemainder(dividingBy: 60 / bpm), voice = sin(t * 2638), hiss = 0.05 * (g.unit() - 0.5)
            let talk: Double = 0.25 * voice * (0.6 + 0.4 * sin(t * 9))
            let kick: Double = 0.5 * exp(-beat * 14) * sin(beat * 389.6)
            x.append(Float(hiss + (t < 10 ? talk : kick + 0.1 * voice)))
        }
        let a = AudioAnalyzer.analyze(x, sampleRate: rate)
        #expect(a.drops.contains { abs($0.time - 10) < 0.6 }, "\(a.drops)")
    }

    @Test func fades() {
        let n = 22050 * 10
        let x = (0..<n).map { i -> Float in
            let t = Double(i) / 22050
            let env: Double = min(1, t / 2) * min(1, (10 - t) / 2)
            return Float(sin(t * 2 * Double.pi * 220) * env * 0.5)
        }
        let a = AudioAnalyzer.analyze(x, sampleRate: 22050)
        #expect(abs(a.fadeIn - 1.6) < 0.5 && abs(a.fadeOut - 1.6) < 0.5, "\(a.fadeIn) \(a.fadeOut)")
        let hard = AudioAnalyzer.analyze(clickTrack(bpm: 120, seconds: 10, offset: 0), sampleRate: 22050)
        #expect(hard.fadeIn == 0)
    }

    private func tone(_ f: Double, _ s: Double, _ amp: Float = 0.5) -> MemoryPCMSource {
        let x = (0..<Int(s * 48000)).map { amp * Float(sin(2 * .pi * f * Double($0) / 48000)) }
        return MemoryPCMSource(StereoBuffer(left: x, right: x))
    }
    private func rms(_ x: ArraySlice<Float>) -> Float { (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot() }

    @Test func mixerIsExactAndSeamless() {
        let p = testProject()
        let src = Dictionary(uniqueKeysWithValues: p.assets.map { ($0.id, tone(440, 10) as PCMSource) })
        let m = AudioMixer(project: p, sources: src)
        let whole = m.render(p.main, from: 0, count: 48000)
        #expect(abs(whole.left[1000] - 0.5 * Float(sin(2 * .pi * 440 * 1000.0 / 48000))) < 1e-3)
        let a = m.render(p.main, from: 0, count: 777), b = m.render(p.main, from: 777, count: 48000 - 777)
        #expect(zip(whole.left, a.left + b.left).allSatisfy { abs($0 - $1) < 1e-6 }, "chunked rendering joins without clicks")
    }

    @Test func fadesMuteAndNesting() {
        var p = testProject(clips: 1, length: 60)
        p.compositions[0].layers[0].fadeInFrames = 30
        let src: [UUID: PCMSource] = [p.assets[0].id: tone(440, 10)]
        let y = AudioMixer(project: p, sources: src).render(p.main, from: 0, count: 96000)
        #expect(rms(y.left[0..<4800]) < 0.05 && abs(rms(y.left[60000..<90000]) - 0.3535) < 0.01)
        let flat = y
        p.precompose([p.main.layers[0].id], name: "n")
        let nested = AudioMixer(project: p, sources: src).render(p.main, from: 0, count: 96000)
        #expect(zip(flat.left, nested.left).allSatisfy { abs($0 - $1) < 1e-4 })
        p.compositions[0].layers[0].isMuted = true
        #expect(AudioMixer(project: p, sources: src).render(p.main, from: 0, count: 4800).left.allSatisfy { $0 == 0 })
    }

    @Test func musicDucksOnlyUnderSpeech() {
        var p = testProject(clips: 2, length: 150)
        p.compositions[0].layers[0].durationFrames = 300
        p.compositions[0].layers[0].ducksUnderVoice = true
        p.compositions[0].layers[1].startFrame = 150
        p.compositions[0].layers[1].isVoiceover = true
        p.compositions[0].layers[1].volume = AnimatedValue(0) // hear only the music
        let y = AudioMixer(project: p, sources: [p.assets[0].id: tone(440, 10), p.assets[1].id: tone(200, 5)]).render(p.main, from: 0, count: 480000)
        #expect(abs(rms(y.left[96000..<192000]) - 0.3535) < 0.01)
        #expect(abs(rms(y.left[300000..<400000]) - 0.0884) < 0.01)
    }

    @Test func voiceEnhancerRemovesHumAndKeepsSpeechBand() {
        let sr = 48000.0
        var g = SplitMix(seed: 5)
        // One second of room noise, then a loud tone.
        let x = (0..<96000).map { i -> Float in Float((g.unit() - 0.5) * 0.004) + (i > 48000 ? 0.2 * Float(sin(2 * .pi * 500 * Double(i) / sr)) : 0) }
        let y = VoiceEnhancer().process(x, sampleRate: sr)
        #expect(y.count == x.count && y.allSatisfy(\.isFinite))
        #expect(abs((y.map(abs).max() ?? 0) - 0.891) < 0.01)
        let before = rms(x[60000..<90000]) / rms(x[20000..<40000]), after = rms(y[60000..<90000]) / rms(y[20000..<40000])
        #expect(after > before * 2, "speech-to-noise improves")
        let hum = (0..<48000).map { i -> Float in
            let t = Double(i) / sr
            let low: Double = sin(2 * Double.pi * 25 * t), high: Double = sin(2 * Double.pi * 1000 * t)
            return Float(0.3 * low + 0.3 * high)
        }
        var hp = Biquad.highPass(80, sr)
        #expect(rms(ArraySlice(hum.map { hp.process($0) }.suffix(24000))) < 0.26)
    }
}
