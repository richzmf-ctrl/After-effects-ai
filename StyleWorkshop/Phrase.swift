import Foundation

/// A pattern of transitions that repeats with the music, counted in beats from the drop.
public struct Phrase: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        /// Beats after the pattern begins.
        public var beat: Double
        /// `TransitionKind`.
        public var transition: String
        /// Where it moves, in degrees: 0 is right, 90 is down.
        public var angle = 0.0
        /// Length of the transition in beats.
        public var length = 0.5
        /// Burst of light on the new clip, 0…1.
        public var flash = 0.0
        /// Black bars at both sides of the new clip, as a share of the frame's width.
        public var bars = 0.0
        /// Share of the picture the new clip takes next to the old one, which plays on. 0 replaces the old clip.
        public var split = 0.0
        /// Strength of the violet and red light on the two halves of a split picture.
        public var wash = 0.0
        public init(_ beat: Double, _ transition: TransitionKind, angle: Double = 0, length: Double = 0.5, flash: Double = 0, bars: Double = 0, split: Double = 0, wash: Double = 0) {
            self.beat = beat; self.transition = transition.rawValue; self.angle = angle; self.length = length
            self.flash = flash; self.bars = bars; self.split = split; self.wash = wash
        }
        public var kind: TransitionKind { TransitionKind(rawValue: transition) ?? .cut }
    }

    /// Length of the pattern.
    public var beats = 16.0
    /// Share of the edit before the drop. It uses the style's ordinary clip lengths and transitions.
    public var intro = 0.3
    /// This many beats ahead of the drop already play the end of the pattern.
    public var pickup = 0.0
    /// Beats per minute when the music has no steady beat.
    public var tempo = 120.0
    public var steps: [Step]

    public init(beats: Double = 16, intro: Double = 0.3, pickup: Double = 0, tempo: Double = 120, steps: [Step]) {
        self.beats = beats; self.intro = intro; self.pickup = pickup; self.tempo = tempo; self.steps = steps
    }

    public var isValid: Bool {
        beats >= 1 && beats <= 256 && (0...0.9).contains(intro) && pickup >= 0 && pickup <= beats && (20...400).contains(tempo)
            && steps.allSatisfy { $0.beat >= 0 && $0.beat.isFinite && $0.length > 0 && $0.length <= 16 && $0.angle.isFinite && (0...1).contains($0.flash) && (0...0.45).contains($0.bars) && (0...0.9).contains($0.split) && (0...1).contains($0.wash) }
    }

    struct Cue: Sendable { var time: Double; var beat: Double; var step: Step }

    /// Where the pattern begins: the strongest drop, else the beat closest to the end of the planned opening.
    func start(duration: Double, audio: AudioBlueprint?) -> Double {
        let beats = audio?.beats ?? [], wanted = duration * intro
        func snapped(_ t: Double) -> Double { beats.min { abs($0 - t) < abs($1 - t) }.flatMap { abs($0 - t) < 0.4 ? $0 : nil } ?? t }
        if let d = (audio?.drops ?? []).filter({ $0.time > min(1, wanted * 0.5) && $0.time < duration * 0.75 }).max(by: { $0.strength < $1.strength }) { return snapped(d.time) }
        return beats.min { abs($0 - wanted) < abs($1 - wanted) } ?? wanted
    }

    /// Every step with its time, over the whole edit.
    func cues(duration: Double, audio: AudioBlueprint?, frameRate: Double) -> [Cue] {
        guard !steps.isEmpty, beats >= 1 else { return [] }
        let heard = audio?.beats ?? [], zero = start(duration: duration, audio: audio)
        var period = 60 / tempo
        if heard.count > 7 { period = audio.map { $0.bpm > 0 ? 60 / $0.bpm : 0 } ?? 0; if period <= 0 { period = median(zip(heard.dropFirst(), heard).map { $0 - $1 }) } }
        // Counted twice as fast or slow where the music's own beat would make it frantic or sleepy.
        while period < 0.33 { period *= 2 }
        while period > 0.75 { period /= 2 }
        // Follows the real beats, which drift; counts on evenly where there are none.
        var grid: [Int: Double] = [0: zero]
        func next(_ t: Double, _ way: Double) -> Double {
            let g = t + way * period
            guard let b = heard.min(by: { abs($0 - g) < abs($1 - g) }), abs(b - g) < period * 0.22 else { return g }
            return b
        }
        var n = 0
        while grid[n]! < duration + period { grid[n + 1] = next(grid[n]!, 1); n += 1 }
        let last = n
        n = 0
        while grid[n]! > -period, -Double(n) < pickup + 1 { grid[n - 1] = next(grid[n]!, -1); n -= 1 }
        let first = n
        func time(_ b: Double) -> Double? {
            let i = Int(b.rounded(.down))
            guard i >= first, i + 1 <= last, let x = grid[i], let y = grid[i + 1] else { return nil }
            return x + (y - x) * (b - Double(i))
        }
        var out: [Cue] = [], cycle = pickup > 0 ? -1 : 0
        let order = steps.sorted { $0.beat < $1.beat }
        while true {
            var any = false
            for s in order where s.beat < beats && (cycle >= 0 || s.beat >= beats - pickup) {
                guard let t = time(Double(cycle) * beats + s.beat) else { continue }
                any = true
                // A frame's room to the start, to the end and to the step before.
                if t > 0.25, t < duration - 0.2, t - (out.last?.time ?? -1) > 1.6 / frameRate { out.append(Cue(time: t, beat: period, step: s)) }
            }
            cycle += 1
            if cycle > 0, !any || cycle > 4000 { break }
        }
        return out
    }

    /// The same pattern with every beat twice or half as long.
    func stretched(_ k: Double) -> Phrase {
        var p = self
        p.beats *= k; p.pickup *= k
        p.steps = steps.map { var s = $0; s.beat *= k; return s }
        return p
    }

    // MARK: Learning

    /// Finds a pattern of cuts that comes back every few beats. Nil when the edit doesn't repeat itself.
    public init?(learnedFrom bp: ReferenceBlueprint) {
        guard let audio = bp.audio, audio.beats.count >= 16, bp.transitions.count >= 8 else { return nil }
        let b = audio.beats, period = median(zip(b.dropFirst(), b).map { $0 - $1 })
        guard period > 0.05 else { return nil }
        func position(_ frame: Int) -> Double {
            let t = Double(frame) / bp.frameRate
            guard let i = b.lastIndex(where: { $0 <= t }) else { return (t - b[0]) / period }
            return i + 1 < b.count ? Double(i) + (t - b[i]) / (b[i + 1] - b[i]) : Double(i) + (t - b[i]) / period
        }
        let events = bp.transitions.map { (at: position($0.frame), t: $0) }, near = 0.35
        /// Whether an event comes back one pattern later: 1 with the same transition, less with another, nil past the end.
        func returns(_ e: (at: Double, t: ReferenceBlueprint.Transition), _ length: Double) -> Double? {
            guard e.at + length <= events.last!.at + near else { return nil }
            guard let m = events.filter({ abs($0.at - e.at - length) < near }).min(by: { abs($0.at - e.at - length) < abs($1.at - e.at - length) }) else { return 0 }
            return m.t.kind == e.t.kind ? 1 : 0.35
        }
        func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
        var best: (length: Double, from: Int, score: Double)?
        for length in [4.0, 8, 12, 16, 24, 32] {
            // The first event from which on one whole pattern repeats, and so does the rest.
            guard let i = events.indices.first(where: { i in
                guard returns(events[i], length) == 1, events[i].at + length * 1.7 <= events.last!.at else { return false }
                let once = events[i...].filter { $0.at < events[i].at + length - near }.compactMap { returns($0, length) }
                return once.count >= 3 && mean(once) >= 0.72 && mean(events[i...].compactMap { returns($0, length) }) >= 0.62
            }) else { continue }
            let s = mean(events[i...].compactMap { returns($0, length) })
            if s > (best?.score ?? 0) + 0.05 { best = (length, i, s) }
        }
        guard let best else { return nil }
        var from = best.from
        // Line the pattern up with the drop, so that it lands on the drop of other music too.
        if let d = audio.drops.max(by: { $0.strength < $1.strength }).map({ position(Int($0.time * bp.frameRate)) }),
           let j = events[from...].indices.min(by: { abs(events[$0].at - d) < abs(events[$1].at - d) }), abs(events[j].at - d) < 1, events[j].at + best.length * 1.7 <= events.last!.at { from = j }
        let zero = events[from].at.rounded()
        var steps: [Step] = []
        for e in events[from...] where e.at < zero + best.length - near {
            var group: [(at: Double, t: ReferenceBlueprint.Transition)] = [], shift = e.at
            while let m = events.filter({ abs($0.at - shift) < near }).min(by: { abs($0.at - shift) < abs($1.at - shift) }) {
                group.append((m.at - shift + e.at, m.t)); shift += best.length
                if group.count > 200 { break }
            }
            // One-offs belong to one place in the edit, not to the pattern.
            guard group.count > 1, let kind = Dictionary(grouping: group, by: { $0.t.kind }).max(by: { ($0.value.count, $1.key.rawValue) < ($1.value.count, $0.key.rawValue) }) else { continue }
            var at = median(group.map(\.at)) - zero
            // Within a frame or two of a beat means on the beat.
            if abs(at - at.rounded()) < 0.2 { at = at.rounded() } else if abs(at * 2 - (at * 2).rounded()) < 0.24 { at = (at * 2).rounded() / 2 } else { at = (at * 8).rounded() / 8 }
            guard at >= 0, at < best.length, (steps.last?.beat ?? -1) < at else { continue }
            var s = Step(at, kind.key, angle: kind.value[0].t.angle)
            let lengths = kind.value.map { Double($0.t.length) / bp.frameRate / period }.filter { $0 > 0 }
            if !lengths.isEmpty { s.length = min(max(median(lengths), 0.1), 4) }
            let bars = kind.value.compactMap { v in bp.transitions.firstIndex { $0.frame == v.t.frame }.flatMap { bp.shots.indices.contains($0 + 1) ? bp.shots[$0 + 1].effects.first { $0.type == "frameCrop" }?.parameters["sides"] : nil } }
            if bars.count * 2 > kind.value.count { s.bars = min(median(bars), 0.45) }
            steps.append(s)
        }
        guard steps.filter({ $0.kind != .cut }).count >= 2 else { return nil }
        self.init(beats: best.length, intro: min(max(Double(events[from].t.frame) / Double(max(1, bp.frameCount)), 0.05), 0.6), tempo: min(max(60 / period, 20), 400), steps: steps)
    }
}
