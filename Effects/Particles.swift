import Foundation

/// A particle emitter. Every particle's position is a formula of its age, so any
/// frame can be drawn on its own: scrubbing, preview and export always agree.
public struct ParticleSpec: Codable, Equatable, Sendable, Hashable {
    public enum Sprite: String, Codable, Sendable, CaseIterable { case glow, disc, streak, flake, smoke, star }
    public enum Emitter: String, Codable, Sendable, CaseIterable { case point, line, box, ring }

    public var preset = "Sparks"
    public var sprite = Sprite.glow
    public var emitter = Emitter.point
    /// Emitter centre as an offset from the middle of the frame, and its size, in pixels.
    public var x = 0.0, y = 0.0, width = 400.0, height = 400.0
    /// Particles born per second.
    public var rate = 120.0
    public var life = 1.6, lifeVariance = 0.4
    public var speed = 500.0, speedVariance = 0.5
    /// Degrees: 0 is right, 90 is down. `spread` is the full cone.
    public var direction = -90.0, spread = 70.0
    public var gravity = 500.0, windX = 0.0, drag = 0.0
    public var turbulence = 0.0, turbulenceRate = 0.6
    public var sizeStart = 14.0, sizeEnd = 2.0, sizeVariance = 0.5
    public var spin = 0.0
    public var opacity = 1.0
    /// Shares of the lifetime spent fading.
    public var fadeIn = 0.05, fadeOut = 0.4
    public var colorStart = RGBA(1, 0.85, 0.5), colorEnd = RGBA(1, 0.3, 0.05)
    public var additive = true
    /// Length of streaks relative to speed, in seconds of travel.
    public var trail = 0.03
    /// Pixels of depth around the layer; nearer particles look larger and faster.
    public var depth = 0.0
    /// Start with the air already full instead of empty.
    public var prewarm = true
    /// How strongly the soundtrack drives size and brightness.
    public var audioReaction = 0.0
    public var seed = 1
    public init() {}

    public static let presets: [ParticleSpec] = {
        func make(_ name: String, _ f: (inout ParticleSpec) -> Void) -> ParticleSpec { var s = ParticleSpec(); s.preset = name; f(&s); return s }
        return [
            make("Sparks") { $0.sprite = .streak; $0.rate = 160; $0.speed = 900; $0.gravity = 1100; $0.life = 1.1; $0.sizeStart = 6; $0.sizeEnd = 1.5 },
            make("Fire") { $0.emitter = .line; $0.y = 700; $0.width = 500; $0.rate = 260; $0.life = 1.3; $0.speed = 420; $0.spread = 24; $0.gravity = -260; $0.turbulence = 60; $0.sizeStart = 150; $0.sizeEnd = 20; $0.opacity = 0.35
                $0.colorStart = RGBA(1, 0.62, 0.18); $0.colorEnd = RGBA(0.9, 0.12, 0.02); $0.fadeIn = 0.15 },
            make("Snow") { $0.sprite = .flake; $0.emitter = .line; $0.y = -1020; $0.width = 1700; $0.rate = 60; $0.life = 9; $0.speed = 200; $0.speedVariance = 0.4; $0.direction = 90; $0.spread = 16; $0.gravity = 0; $0.windX = 12; $0.turbulence = 50; $0.turbulenceRate = 0.35
                $0.sizeStart = 18; $0.sizeEnd = 18; $0.spin = 60; $0.colorStart = .white; $0.colorEnd = .white; $0.additive = false; $0.fadeOut = 0.1; $0.depth = 700; $0.opacity = 0.9 },
            make("Rain") { $0.sprite = .streak; $0.emitter = .line; $0.y = -1100; $0.width = 1800; $0.rate = 320; $0.life = 1.1; $0.lifeVariance = 0.1; $0.speed = 2300; $0.speedVariance = 0.15; $0.direction = 96; $0.spread = 1; $0.gravity = 0; $0.trail = 0.035
                $0.sizeStart = 3; $0.sizeEnd = 3; $0.colorStart = RGBA(0.75, 0.85, 1); $0.colorEnd = RGBA(0.75, 0.85, 1); $0.opacity = 0.45; $0.fadeOut = 0.05; $0.depth = 500 },
            make("Dust") { $0.emitter = .box; $0.width = 1100; $0.height = 1950; $0.rate = 26; $0.life = 6; $0.speed = 26; $0.spread = 360; $0.gravity = 0; $0.turbulence = 60; $0.turbulenceRate = 0.2; $0.sizeStart = 12; $0.sizeEnd = 12; $0.sizeVariance = 0.8
                $0.colorStart = RGBA(1, 0.96, 0.88); $0.colorEnd = RGBA(1, 0.96, 0.88); $0.opacity = 0.35; $0.fadeIn = 0.3; $0.fadeOut = 0.3; $0.depth = 900 },
            make("Embers") { $0.emitter = .line; $0.y = 1000; $0.width = 1200; $0.rate = 34; $0.life = 4.5; $0.speed = 320; $0.spread = 40; $0.gravity = -40; $0.turbulence = 110; $0.turbulenceRate = 0.5; $0.sizeStart = 10; $0.sizeEnd = 3
                $0.colorStart = RGBA(1, 0.6, 0.2); $0.colorEnd = RGBA(1, 0.18, 0.03); $0.depth = 600; $0.audioReaction = 0.4 },
            make("Magic") { $0.sprite = .star; $0.emitter = .ring; $0.width = 620; $0.height = 620; $0.rate = 90; $0.life = 1.8; $0.speed = 70; $0.spread = 360; $0.gravity = -60; $0.turbulence = 50; $0.sizeStart = 26; $0.sizeEnd = 4; $0.spin = 120
                $0.colorStart = RGBA(0.75, 0.55, 1); $0.colorEnd = RGBA(0.35, 0.75, 1) },
            make("Smoke") { $0.sprite = .smoke; $0.y = 500; $0.emitter = .line; $0.width = 220; $0.rate = 26; $0.life = 4; $0.speed = 190; $0.spread = 26; $0.gravity = -20; $0.turbulence = 90; $0.turbulenceRate = 0.3; $0.sizeStart = 130; $0.sizeEnd = 520; $0.spin = 25
                $0.colorStart = RGBA(0.55, 0.55, 0.58); $0.colorEnd = RGBA(0.35, 0.35, 0.38); $0.additive = false; $0.opacity = 0.16; $0.fadeIn = 0.25; $0.fadeOut = 0.6 },
            make("Confetti") { $0.sprite = .disc; $0.emitter = .line; $0.y = -1050; $0.width = 1200; $0.rate = 70; $0.life = 5; $0.speed = 260; $0.direction = 90; $0.spread = 60; $0.gravity = 90; $0.turbulence = 90; $0.sizeStart = 18; $0.sizeEnd = 18
                $0.colorStart = RGBA(1, 0.35, 0.6); $0.colorEnd = RGBA(0.35, 0.75, 1); $0.additive = false; $0.fadeOut = 0.1 },
            make("Trails") { $0.sprite = .streak; $0.emitter = .ring; $0.width = 200; $0.height = 200; $0.rate = 110; $0.life = 1.5; $0.speed = 520; $0.spread = 360; $0.gravity = 0; $0.drag = 1.2; $0.turbulence = 120; $0.trail = 0.12; $0.sizeStart = 5; $0.sizeEnd = 1
                $0.colorStart = RGBA(0.4, 0.9, 1); $0.colorEnd = RGBA(0.6, 0.3, 1); $0.audioReaction = 0.6 },
        ]
    }()
    public static func preset(_ name: String) -> ParticleSpec? { presets.first { $0.preset == name } }
}

/// One sprite, ready to draw. Lengths are composition pixels relative to the layer's centre.
public struct ParticleInstance: Equatable, Sendable {
    public var x, y, size, rotation: Float
    /// Extra length along `rotation` for streaks.
    public var stretch: Float
    public var r, g, b, a: Float
}

public enum ParticleSystem {
    public static let limit = 6000

    /// `time` is seconds since the layer began. `level` is the loudness at a given layer time.
    public static func instances(_ s: ParticleSpec, time: Double, level: (Double) -> Double = { _ in 0 }) -> [ParticleInstance] {
        let rate = min(max(s.rate, 0), 5000), longest = max(0.05, s.life * (1 + max(0, s.lifeVariance)))
        guard rate > 0, time >= 0 else { return [] }
        let newest = Int((time * rate).rounded(.down)), oldest = max(Int(((time - longest) * rate).rounded(.down)), s.prewarm ? Int.min / 4 : 0, newest - limit + 1)
        guard oldest <= newest else { return [] }
        var out: [ParticleInstance] = []
        out.reserveCapacity(newest - oldest + 1)
        let loud = s.audioReaction > 0 ? min(max(level(time), 0), 1) : 0
        for i in oldest...newest {
            var g = SplitMix(seed: UInt64(bitPattern: Int64(i)) &* 0xD1342543DE82EF95 ^ UInt64(bitPattern: Int64(s.seed &* 7919)))
            _ = g.next()
            func vary(_ v: Double) -> Double { 1 + (g.unit() * 2 - 1) * v }
            let age = time - Double(i) / rate, life = max(0.05, s.life * vary(s.lifeVariance)), u = age / life
            guard age >= 0, u < 1 else { continue }
            var px = s.x, py = s.y
            let a = g.unit(), b = g.unit()
            switch s.emitter {
            case .point: break
            case .line: px += (a - 0.5) * s.width
            case .box: px += (a - 0.5) * s.width; py += (b - 0.5) * s.height
            case .ring: px += cos(a * 2 * .pi) * s.width / 2; py += sin(a * 2 * .pi) * s.height / 2
            }
            let angle = (s.direction + (g.unit() - 0.5) * s.spread) * .pi / 180, speed = s.speed * vary(s.speedVariance)
            var vx = cos(angle) * speed, vy = sin(angle) * speed
            // Closed form of motion with linear drag.
            let travelled = s.drag > 1e-6 ? (1 - exp(-s.drag * age)) / s.drag : age, fade = s.drag > 1e-6 ? exp(-s.drag * age) : 1
            px += vx * travelled + s.windX * age; py += vy * travelled + 0.5 * s.gravity * age * age
            vx = vx * fade + s.windX; vy = vy * fade + s.gravity * age
            let size = vary(s.sizeVariance), turn = g.unit(), z = (g.unit() - 0.5) * s.depth, phase = g.unit() * 1000
            if s.turbulence > 0 {
                let t = age * max(s.turbulenceRate, 0.01), grow = min(1, age * 1.5)
                px += Noise.smooth(t, seed: phase) * s.turbulence * grow; py += Noise.smooth(t, seed: phase + 0.25) * s.turbulence * grow
            }
            let near = 1500 / max(200, 1500 + z), boost = 1 + s.audioReaction * loud * 1.5
            var alpha = s.opacity * (0.6 + 0.4 * near) * (1 + s.audioReaction * loud * 0.5)
            if s.fadeIn > 0 { alpha *= min(1, u / s.fadeIn) }
            if s.fadeOut > 0 { alpha *= min(1, (1 - u) / s.fadeOut) }
            let d = (s.sizeStart + (s.sizeEnd - s.sizeStart) * u) * max(0.05, size) * near * boost
            func mix(_ p: Double, _ q: Double) -> Float { Float(p + (q - p) * u) }
            let c = s.colorStart, e = s.colorEnd
            out.append(ParticleInstance(x: Float(px * near), y: Float(py * near), size: Float(d),
                                        rotation: Float(s.sprite == .streak ? atan2(vy, vx) : turn * 2 * .pi + s.spin * .pi / 180 * age),
                                        stretch: s.sprite == .streak ? Float((vx * vx + vy * vy).squareRoot() * s.trail * near) : 0,
                                        r: mix(c.r, e.r), g: mix(c.g, e.g), b: mix(c.b, e.b), a: Float(min(max(alpha, 0), 1))))
        }
        return out
    }
}
