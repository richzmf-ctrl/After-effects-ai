import Foundation

public enum TransitionKind: String, Codable, Sendable, CaseIterable {
    case cut, crossfade, flash, dipToBlack, zoom, whip, spin, glitch
    case reverseZoom, warpZoom, pullback, slide, impactSlide, skewSlide, stretch, flip
    case ripple, swirl, vortex, bulgePop, blurThrough, lensBlur, bloom, rgbBurst, pixelate, lightLeak, filmBurn, tear, tracking
    case linearWipe, clockWipe, irisWipe, blinds, gridWipe, dissolve, burnAway, lumaFade, melt
    case push, brightDissolve, zoomFade, starWipe, heartWipe
    case zoomBurst, lensWhip, mirrorSpin, liquid, lightSweep, splitPanel, strips, kaleido, paperTear
    case swing, cube, room, carousel, cardSwap, doors, tumble, flyThrough, pageTurn, stripTurn, tileFlip, shatter, tunnel

    public var title: String {
        switch self {
        case .cut: "Hard cut"
        case .crossfade: "Crossfade"
        case .flash: "Flash"
        case .dipToBlack: "Dip to black"
        case .zoom: "Zoom punch"
        case .whip: "Whip pan"
        case .spin: "Spin"
        case .glitch: "Glitch"
        case .reverseZoom: "Reverse zoom"
        case .warpZoom: "Warp zoom"
        case .pullback: "Pullback"
        case .slide: "Slide"
        case .impactSlide: "Impact slide"
        case .skewSlide: "Skew slide"
        case .stretch: "Stretch"
        case .flip: "Card flip"
        case .ripple: "Ripple"
        case .swirl: "Swirl"
        case .vortex: "Vortex"
        case .bulgePop: "Bulge pop"
        case .blurThrough: "Blur through"
        case .lensBlur: "Defocus"
        case .bloom: "Bloom burst"
        case .rgbBurst: "RGB burst"
        case .pixelate: "Pixelate"
        case .lightLeak: "Light leak"
        case .filmBurn: "Film burn"
        case .tear: "Digital tear"
        case .tracking: "Tracking error"
        case .linearWipe: "Linear wipe"
        case .clockWipe: "Clock wipe"
        case .irisWipe: "Iris"
        case .blinds: "Blinds"
        case .gridWipe: "Grid"
        case .dissolve: "Cloud dissolve"
        case .burnAway: "Burn away"
        case .lumaFade: "Luma fade"
        case .melt: "Melt"
        case .push: "Push"
        case .brightDissolve: "Bright dissolve"
        case .zoomFade: "Zoom fade"
        case .starWipe: "Star wipe"
        case .heartWipe: "Heart wipe"
        case .zoomBurst: "Zoom burst"
        case .lensWhip: "Lens whip"
        case .mirrorSpin: "Mirror spin"
        case .liquid: "Liquid reveal"
        case .lightSweep: "Light sweep"
        case .splitPanel: "Split panel"
        case .strips: "Sliding strips"
        case .kaleido: "Kaleidoscope"
        case .paperTear: "Paper tear"
        case .swing: "Camera swing"
        case .cube: "Cube"
        case .room: "Room turn"
        case .carousel: "Carousel"
        case .cardSwap: "Card swap"
        case .doors: "Swinging doors"
        case .tumble: "Tumble"
        case .flyThrough: "Fly through"
        case .pageTurn: "Page turn"
        case .stripTurn: "Turning strips"
        case .tileFlip: "Tile flip"
        case .shatter: "Shatter"
        case .tunnel: "Tunnel"
        }
    }

    /// How elaborate it is, for browsing from the plain to the showy.
    public enum Level: String, Sendable, CaseIterable { case simple = "Simple", advanced = "Advanced", threeD = "3D" }
    public var level: Level {
        switch self {
        case .cut, .crossfade, .flash, .dipToBlack, .zoom, .reverseZoom, .pullback, .slide, .blurThrough, .linearWipe, .clockWipe, .irisWipe, .blinds, .lumaFade, .push, .brightDissolve, .zoomFade, .starWipe, .heartWipe: .simple
        case .flip, .swing, .cube, .room, .carousel, .cardSwap, .doors, .tumble, .flyThrough, .pageTurn, .stripTurn, .tileFlip, .shatter, .tunnel: .threeD
        default: .advanced
        }
    }

    public enum Family: String, Sendable, CaseIterable { case basic = "Basic", motion = "Motion", warp = "Warp", light = "Light", signal = "Signal", reveal = "Reveal", space = "3D" }
    public var family: Family {
        switch self {
        case .cut, .crossfade, .dipToBlack, .brightDissolve, .zoomFade: .basic
        case .zoom, .whip, .spin, .reverseZoom, .pullback, .slide, .impactSlide, .skewSlide, .stretch, .push, .zoomBurst, .lensWhip, .mirrorSpin: .motion
        case .warpZoom, .ripple, .swirl, .vortex, .bulgePop, .blurThrough, .lensBlur, .melt, .kaleido: .warp
        case .flash, .bloom, .lightLeak, .filmBurn, .lightSweep: .light
        case .glitch, .rgbBurst, .pixelate, .tear, .tracking: .signal
        case .linearWipe, .clockWipe, .irisWipe, .blinds, .gridWipe, .dissolve, .burnAway, .lumaFade, .starWipe, .heartWipe, .liquid, .splitPanel, .strips, .paperTear: .reveal
        case .flip, .swing, .cube, .room, .carousel, .cardSwap, .doors, .tumble, .flyThrough, .pageTurn, .stripTurn, .tileFlip, .shatter, .tunnel: .space
        }
    }
    /// The way the picture moves, in degrees; empty when it has no direction.
    public var directions: [Double] {
        switch self {
        case .flip: [0, 180]
        case .push, .swing, .cube, .room, .carousel, .cardSwap, .strips, .stripTurn: [0, 90, 180, -90]
        case .doors: [0, 90]
        case .splitPanel: [0, 180]
        case .pageTurn: [180, 155, -155, 0]
        case .whip, .slide, .impactSlide, .skewSlide, .stretch, .linearWipe, .blinds, .lensWhip, .lightSweep, .paperTear, .tileFlip: [0, 45, 90, 135, 180, -135, -90, -45]
        default: []
        }
    }
    public var isDirectional: Bool { !directions.isEmpty }
    /// “right”, “top left”, or the angle itself where it has no name.
    public static func directionName(_ angle: Double) -> String {
        let names: [Double: String] = [0: "right", 45: "down right", 90: "down", 135: "down left", 180: "left", -180: "left", -135: "up left", -90: "up", -45: "up right", 155: "bottom left", -155: "top left"]
        return names[angle.rounded()] ?? "\(Int(angle.rounded()))°"
    }
    /// Both clips are on screen at once, so the neighbours are extended to overlap.
    public var overlaps: Bool {
        switch self {
        case .crossfade, .brightDissolve, .zoomFade, .melt, .push, .lightSweep, .cube, .room, .carousel, .cardSwap, .doors, .tumble, .flyThrough, .pageTurn, .stripTurn, .tileFlip, .shatter: true
        default: family == .reveal
        }
    }
}

/// A transition with its settings. Presets carry data only.
public struct TransitionPreset: Codable, Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var kind: TransitionKind
    public var seconds: Double
    public var angle: Double
    public var strength: Double

    /// Every transition in three speeds, with directions or strengths where they make a difference.
    public static let library: [TransitionPreset] = {
        let speeds = [("quick", 0.2), ("medium", 0.4), ("slow", 0.8)]
        var out: [TransitionPreset] = []
        for k in TransitionKind.allCases where k != .cut {
            for (sn, s) in speeds {
                if k.isDirectional {
                    for d in k.directions { out.append(.init(name: "\(k.title) \(TransitionKind.directionName(d)), \(sn)", kind: k, seconds: s, angle: d, strength: 1)) }
                } else if k.overlaps {
                    out.append(.init(name: "\(k.title), \(sn)", kind: k, seconds: s, angle: 0, strength: 1))
                } else {
                    for (n, v) in [("soft", 0.5), ("", 1), ("hard", 1.6)] { out.append(.init(name: "\(k.title)\(n.isEmpty ? "" : " " + n), \(sn)", kind: k, seconds: s, angle: 0, strength: v)) }
                }
            }
        }
        return out
    }()

    /// One of each kind at normal speed and strength, in its usual direction.
    public static let basics: [TransitionPreset] = library.filter { $0.seconds == 0.4 && $0.strength == 1 && $0.angle == $0.kind.directions.first ?? 0 }
}

/// Transitions are written as ordinary keyframes and effects on the two
/// neighbouring layers, so every part of them stays editable.
public enum TransitionBuilder {
    /// `frames` is the full length, centred on the cut. `angle` (degrees, 0 = right)
    /// steers directional kinds; `strength` scales how far things move or glow.
    public static func apply(_ kind: TransitionKind, to comp: inout Composition, outgoing: UUID, incoming: UUID,
                             frames: Int, angle: Double = 0, strength: Double = 1, confidence: Double? = nil) throws {
        guard comp.index(of: outgoing) != nil, comp.index(of: incoming) != nil else { throw TimelineError.layerNotFound }
        // Looked up each time, because some transitions change the order of the layers.
        var o: Int { comp.index(of: outgoing)! }
        var i: Int { comp.index(of: incoming)! }
        guard !comp.layers[o].isLocked, !comp.layers[i].isLocked else { throw TimelineError.layerLocked }
        // Leave at least one untouched frame in each clip.
        let half = min(max(1, frames / 2), max(1, comp.layers[o].durationFrames - 1), max(1, comp.layers[i].durationFrames - 1))
        let h = Double(half)
        let outLen = Double(comp.layers[o].durationFrames)
        let a = outLen - h, z = outLen - 1, w = Double(comp.width), k = min(max(strength, 0.05), 3)
        let dx = cos(angle * .pi / 180), dy = sin(angle * .pi / 180)

        func effect(_ index: Int, _ type: String, _ constants: [String: Double], _ animated: [String: [Keyframe]]) {
            guard let d = EffectCatalog[type] else { return }
            var e = d.make(constants, confidence: confidence)
            for (key, v) in animated {
                let r = d.spec(key)?.range ?? -Double.infinity...Double.infinity
                e.parameters[key] = AnimatedValue(keyframes: v.map { Keyframe($0.frame, min(max($0.value, r.lowerBound), r.upperBound), $0.curve) })
            }
            comp.layers[index].effects.append(e)
        }
        /// Rises on the outgoing clip, falls on the incoming one.
        func pulse(_ type: String, _ constants: [String: Double], _ key: String, _ peak: Double, rest: Double = 0, incoming flipped: Double = 1) {
            effect(o, type, constants, [key: [Keyframe(a, rest, .easeIn), Keyframe(z, peak, .hold)]])
            effect(i, type, constants, [key: [Keyframe(0, peak * flipped, .easeOut), Keyframe(h, rest, .hold)]])
        }
        /// Adds an animated offset on top of whatever the property already does.
        func offset(_ index: Int, _ p: TransformProperty, from: (Double, Double), to: (Double, Double), _ curve: SegmentCurve, multiply: Bool = false) {
            let current = comp.layers[index].transform[p]
            func combined(_ f: Double, _ v: Double) -> Double { multiply ? current.value(at: f) * v : current.value(at: f) + v }
            var next = current
            if !current.isAnimated {
                next = AnimatedValue(keyframes: [Keyframe(from.0, combined(from.0, from.1), curve), Keyframe(to.0, combined(to.0, to.1), .hold)])
            } else {
                // Preserve the existing shape outside the transition window.
                let keep = current.keyframes.filter { $0.frame < from.0 || $0.frame > to.0 }
                next = AnimatedValue(keyframes: keep + [Keyframe(from.0, combined(from.0, from.1), curve), Keyframe(to.0, combined(to.0, to.1), current.keyframes.last(where: { $0.frame <= to.0 })?.curve ?? .linear)])
            }
            comp.layers[index].transform[p] = next
        }
        func scale(_ outPeak: Double, _ inPeak: Double, _ settle: SegmentCurve = .easeOut) {
            offset(o, .scale, from: (a, 1), to: (z, outPeak), .easeIn, multiply: true)
            offset(i, .scale, from: (0, inPeak), to: (h, 1), settle, multiply: true)
        }
        /// Tile offset wraps the image, so no empty edge is revealed.
        func travel(_ distance: Double, _ settle: SegmentCurve = .easeOut) {
            effect(o, "motionTile", [:], ["offsetX": [Keyframe(a, 0, .easeIn), Keyframe(z, dx * distance, .hold)], "offsetY": [Keyframe(a, 0, .easeIn), Keyframe(z, dy * distance, .hold)]])
            effect(i, "motionTile", [:], ["offsetX": [Keyframe(0, -dx * distance, settle), Keyframe(h, 0, .hold)], "offsetY": [Keyframe(0, -dy * distance, settle), Keyframe(h, 0, .hold)]])
        }
        /// Extends both clips across the cut. The window then runs from `a` to `a + 2h` on the outgoing clip and from 0 to 2h on the incoming one.
        func overlap() {
            comp.layers[o].durationFrames += half
            comp.layers[i].startFrame -= half
            comp.layers[i].durationFrames += half
            comp.layers[i].sourceStart -= h / comp.frameRate * comp.layers[i].speed
            comp.layers[i].mapAllAnimation { $0.shifted(by: h) }
            if comp.layers[i].sourceStart < 0, comp.layers[i].timeRemap == nil { comp.layers[i].sourceStart = 0 }
        }
        func reveal(_ type: String, _ constants: [String: Double] = [:], _ curve: SegmentCurve = .easyEase) {
            overlap(); frame(o, a, a + 2 * h); frame(i, 0, 2 * h)
            effect(i, type, constants, ["progress": [Keyframe(0, 1, curve), Keyframe(2 * h, 0, .hold)]])
            stack(incoming, over: outgoing, in: &comp)
        }
        /// The outgoing clip lies on top and is taken away; the next one comes forward out of the shade.
        func peel(_ type: String, _ constants: [String: Double] = [:], _ curve: SegmentCurve = .easyEase) {
            overlap(); frame(o, a, a + 2 * h); frame(i, 0, 2 * h)
            effect(o, type, constants, ["progress": [Keyframe(a, 0, curve), Keyframe(a + 2 * h, 1, .hold)]])
            offset(i, .scale, from: (0, 1 + 0.14 * k), to: (2 * h, 1), .easeOut, multiply: true)
            effect(i, "exposureFlash", [:], ["amount": [Keyframe(0, -0.55, .easeOut), Keyframe(2 * h, 0, .hold)]])
            stack(outgoing, over: incoming, in: &comp)
        }
        /// Between these frames the clip is exactly as large as the frame, whatever the shape of its footage.
        func frame(_ index: Int, _ from: Double, _ to: Double) {
            let t = comp.layers[index].transform
            // Only while the framed picture still covers everything, which a hand-made pan across a wide clip may rely on.
            func covers(_ p: AnimatedValue, _ anchor: AnimatedValue, _ stretch: AnimatedValue, _ size: Double, _ f: Double) -> Bool {
                let s: Double = t.scale.value(at: f) * stretch.value(at: f) / 10_000
                let shift: Double = p.value(at: f) - s * anchor.value(at: f)
                return abs(shift) <= (s - 1) * size / 2 + 1
            }
            for f in [from, to] {
                guard covers(t.positionX, t.anchorX, t.scaleX, w, f), covers(t.positionY, t.anchorY, t.scaleY, Double(comp.height), f) else { return }
            }
            if let e = comp.layers[index].effects.firstIndex(where: { $0.type == "frameCrop" }) {
                guard let old = comp.layers[index].effects[e].parameters["toFrame"], old.isAnimated else { return }
                var keys: [Keyframe] = old.keyframes.filter { $0.frame < from || $0.frame > to }
                keys += [Keyframe(from, 1, .hold), Keyframe(to, 0, .hold)]
                keys.sort { $0.frame < $1.frame }
                comp.layers[index].effects[e].parameters["toFrame"] = AnimatedValue(keyframes: keys)
            } else {
                var e = EffectCatalog["frameCrop"]!.make(["sides": 0], confidence: confidence)
                var keys: [Keyframe] = from > 0 ? [Keyframe(0, 0, .hold)] : []
                keys += [Keyframe(from, 1, .hold), Keyframe(to, 0, .hold)]
                e.parameters["toFrame"] = AnimatedValue(keyframes: keys)
                comp.layers[index].effects.insert(e, at: 0)
            }
        }
        /// Follows `f`, which gets 0…1 across the overlap, on top of what the property already does.
        func follow(_ index: Int, _ p: TransformProperty, multiply: Bool = false, _ f: (Double) -> Double) {
            let n = 2 * half, start = index == o ? a : 0, current = comp.layers[index].transform[p]
            let v = (0...n).map { j -> Double in
                let base = current.value(at: start + Double(j)), x = f(Double(j) / Double(n))
                return multiply ? base * x : base + x
            }
            if !current.isAnimated {
                let fitted = CurveFitting.fit(v, tolerance: p == .positionX || p == .positionY || p == .positionZ ? w * 0.0006 : 0.08)
                if fitted.isAnimated { comp.layers[index].transform[p] = fitted.shifted(by: start) }
            } else {
                let keep = current.keyframes.filter { $0.frame < start || $0.frame > start + Double(n) }
                let resume = current.keyframes.last { $0.frame <= start + Double(n) }?.curve ?? .linear
                let mine = v.enumerated().map { Keyframe(start + Double($0.offset), $0.element, $0.offset == n ? resume : .linear) }
                comp.layers[index].transform[p] = AnimatedValue(keyframes: keep.filter { $0.frame < start } + mine + keep.filter { $0.frame > start })
            }
        }
        /// Both clips as cards in space, turning about the middle of the frame.
        func inSpace() {
            overlap(); frame(o, a, a + 2 * h); frame(i, 0, 2 * h)
            for n in [o, i] {
                comp.layers[n].is3D = true
                var t = comp.layers[n].transform
                let ax = t.anchorX, ay = t.anchorY
                guard !ax.isAnimated, !ay.isAnimated, ax.base != 0 || ay.base != 0, !t.rotation.isAnimated, t.rotation.base == 0 else { continue }
                // The anchor may be on a face; the same picture with the anchor in the middle needs other positions.
                let zoom = t.scale, last = max(1, comp.layers[n].durationFrames - 1)
                func moved(_ p: AnimatedValue, _ s: AnimatedValue, _ anchor: Double) -> AnimatedValue {
                    let v = (0...last).map { j -> Double in
                        let f = Double(j), size: Double = zoom.value(at: f) * s.value(at: f) / 10_000
                        return p.value(at: f) - anchor * size
                    }
                    return CurveFitting.fit(v, tolerance: 0.5, maxKeys: 40)
                }
                t.positionX = moved(t.positionX, t.scaleX, ax.base); t.positionY = moved(t.positionY, t.scaleY, ay.base)
                t.anchorX = AnimatedValue(0); t.anchorY = AnimatedValue(0)
                comp.layers[n].transform = t
            }
        }
        /// Darkens the overlap by `f` (0…1), like a side turned away from the light.
        func shade(_ index: Int, _ f: (Double) -> Double) {
            let n = 2 * half, start = index == o ? a : 0
            let dark = (0...n).map { j -> Double in -min(max(f(Double(j) / Double(n)), 0), 1) }
            let v = CurveFitting.fit(dark, tolerance: 0.02).shifted(by: start)
            guard v.isAnimated else { return }
            var e = EffectCatalog["exposureFlash"]!.make(confidence: confidence); e.parameters["amount"] = v
            comp.layers[index].effects.append(e)
        }
        /// Two neighbouring sides of a ring turning by `step` degrees. The middle of the ring is
        /// `radius` behind the picture, or in front of it when seen from inside.
        func ring(_ radius: Double, step: Double, inside: Bool, dip: Double) {
            inSpace()
            let vertical = abs(dy) > abs(dx), depth = inside ? -radius : radius
            // Which way a positive turn moves the picture differs per axis, and flips when seen from inside.
            let forward: Double = vertical ? (dy < 0 ? -1 : 1) : (dx < 0 ? 1 : -1)
            let sign: Double = inside ? -forward : forward
            let turn = SegmentCurve.bezier(x1: 0.6, y1: 0, x2: 0.2, y2: 1)
            for (n, first) in [(o, 0.0), (i, -step)] {
                func angle(_ t: Double) -> Double { sign * (first + step * turn.progress(t)) }
                func radians(_ t: Double) -> Double { angle(t) * .pi / 180 }
                let across: Double = vertical ? depth : -depth
                follow(n, vertical ? .rotationX : .rotationY, angle)
                follow(n, vertical ? .positionY : .positionX) { t in across * sin(radians(t)) }
                follow(n, .positionZ) { t in
                    let back: Double = depth * (1 - cos(radians(t)))
                    return back + dip * sin(.pi * turn.progress(t))
                }
                shade(n) { t in 0.6 * abs(sin(radians(t))) }
            }
            stack(incoming, over: outgoing, in: &comp)
        }

        switch kind {
        case .cut: break
        case .crossfade, .brightDissolve, .zoomFade:
            overlap()
            if kind == .brightDissolve {
                effect(o, "exposureFlash", [:], ["amount": [Keyframe(a, 0, .easeIn), Keyframe(a + h, 0.65 * k, .easeOut), Keyframe(a + 2 * h, 0, .hold)]])
                effect(i, "exposureFlash", [:], ["amount": [Keyframe(0, 0.65 * k, .linear), Keyframe(h, 0.65 * k, .easeOut), Keyframe(2 * h, 0, .hold)]])
            } else if kind == .zoomFade {
                offset(o, .scale, from: (a, 1), to: (a + 2 * h, 1 + 0.35 * k), .easeIn, multiply: true)
                // Starts mirrored and smaller, so both pictures keep moving towards the viewer.
                effect(i, "motionTile", [:], ["scale": [Keyframe(0, 1 + 0.35 * k, .easeOut), Keyframe(2 * h, 1, .hold)]])
            }
            let full = comp.layers[i].transform.opacity.value(at: 2 * h)
            comp.layers[i].transform.opacity = AnimatedValue(keyframes: [Keyframe(0, 0, .linear), Keyframe(2 * h, full, .hold)])
            stack(incoming, over: outgoing, in: &comp)
        case .flash: pulse("exposureFlash", [:], "amount", min(1, 0.9 * k))
        case .dipToBlack: pulse("exposureFlash", [:], "amount", -1)
        case .zoom:
            scale(1 + 0.6 * k, 1 + 0.6 * k)
            pulse("zoomBlur", [:], "amount", 0.3 * k)
        case .whip:
            travel(1)
            pulse("directionalBlur", ["angle": angle], "length", w * 0.25 * k)
        case .spin:
            offset(o, .rotation, from: (a, 0), to: (z, 35 * k), .easeIn)
            offset(i, .rotation, from: (0, -35 * k), to: (h, 0), .easeOut)
            scale(1 + 0.7 * k, 1 + 0.7 * k)
            pulse("spinBlur", [:], "angle", 14 * k)
        case .glitch:
            pulse("glitch", [:], "amount", 0.8 * k)
            pulse("rgbSplit", [:], "amount", 40 * k)
        case .reverseZoom:
            // The outgoing clip falls away behind mirrored edges; the next one lands from close up.
            effect(o, "motionTile", [:], ["scale": [Keyframe(a, 1, .easeIn), Keyframe(z, 1 + 1.6 * k, .hold)]])
            offset(i, .scale, from: (0, 1 + 0.9 * k), to: (h, 1), .exponentialOut, multiply: true)
            pulse("zoomBlur", [:], "amount", 0.32 * k)
        case .warpZoom:
            scale(1 + 0.5 * k, 1 + 0.5 * k, .exponentialOut)
            pulse("lensDistortion", [:], "amount", 0.9 * k, incoming: -1)
            pulse("zoomBlur", [:], "amount", 0.22 * k)
        case .pullback:
            effect(o, "motionTile", [:], ["scale": [Keyframe(a, 1, .easeIn), Keyframe(z, 1 + 0.9 * k, .hold)]])
            effect(i, "motionTile", [:], ["scale": [Keyframe(0, 1 + 0.9 * k, .easeOut), Keyframe(h, 1, .hold)]])
        case .slide:
            travel(1, .exponentialOut)
            pulse("directionalBlur", ["angle": angle], "length", w * 0.08 * k)
        case .impactSlide:
            travel(1, .overshoot)
            pulse("directionalBlur", ["angle": angle], "length", w * 0.16 * k)
            effect(i, "shake", ["frequency": 14], ["amplitude": [Keyframe(0, 0, .easeIn), Keyframe(h * 0.6, w * 0.022 * k, .exponentialOut), Keyframe(h * 2.2, 0, .hold)],
                                                   "rotation": [Keyframe(0, 0, .easeIn), Keyframe(h * 0.6, 0.6 * k, .exponentialOut), Keyframe(h * 2.2, 0, .hold)]])
        case .skewSlide:
            travel(1, .exponentialOut)
            offset(o, .skewX, from: (a, 0), to: (z, 18 * k * (dx < 0 ? -1 : 1)), .easeIn)
            offset(i, .skewX, from: (0, -18 * k * (dx < 0 ? -1 : 1)), to: (h, 0), .easeOut)
            // Larger while skewed, so the slanted sides stay outside the frame.
            let cover = 1 + 1.9 * tan(min(18 * k, 40) * .pi / 180)
            scale(cover, cover)
        case .stretch:
            let p: TransformProperty = abs(dx) >= abs(dy) ? .scaleX : .scaleY
            offset(o, p, from: (a, 1), to: (z, 1 + 2 * k), .easeIn, multiply: true)
            offset(i, p, from: (0, 1 + 2 * k), to: (h, 1), .exponentialOut, multiply: true)
            pulse("directionalBlur", ["angle": p == .scaleX ? 0 : 90], "length", w * 0.12 * k)
        case .flip:
            let turn: Double = dx < 0 ? -1 : 1
            frame(o, a, z + 1); frame(i, 0, h)
            comp.layers[o].is3D = true; comp.layers[i].is3D = true
            // Stops just short of edge-on, so the frame is never empty.
            offset(o, .rotationY, from: (a, 0), to: (z, 85 * turn), .easeIn)
            offset(i, .rotationY, from: (0, -85 * turn), to: (h, 0), .easeOut)
        case .ripple:
            pulse("ripple", ["wavelength": w * 0.22, "speed": 3, "decay": 0.1], "amplitude", w * 0.07 * k)
            pulse("exposureFlash", [:], "amount", 0.22 * k)
        case .swirl: pulse("swirl", ["radius": 1.2], "angle", 260 * k, incoming: -1)
        case .vortex:
            // Both let go completely, or the clip would stay bent.
            effect(o, "vortex", [:], ["angle": [Keyframe(a, 0, .easeIn), Keyframe(z, 420 * k, .hold)], "pull": [Keyframe(a, 0, .easeIn), Keyframe(z, 1.2 * k, .hold)]])
            effect(i, "vortex", [:], ["angle": [Keyframe(0, -420 * k, .easeOut), Keyframe(h, 0, .hold)], "pull": [Keyframe(0, 1.2 * k, .easeOut), Keyframe(h, 0, .hold)]])
            pulse("exposureFlash", [:], "amount", 0.15 * k)
        case .bulgePop:
            pulse("bulge", ["radius": 1.3], "amount", 1.3 * k)
            pulse("chromaticAberration", [:], "amount", 0.03 * k)
        case .blurThrough: pulse("gaussianBlur", [:], "radius", w * 0.07 * k)
        case .lensBlur: pulse("lensBlur", ["highlights": 1.2], "radius", w * 0.055 * k)
        case .bloom: pulse("deepBloom", ["threshold": 0.25, "radius": w * 0.3], "intensity", 2.6 * k)
        case .rgbBurst:
            pulse("rgbSplit", ["angle": angle], "amount", w * 0.06 * k)
            pulse("chromaticAberration", [:], "amount", 0.05 * k)
        case .pixelate: pulse("pixelate", [:], "size", w * 0.07 * k, rest: 1)
        case .lightLeak:
            effect(o, "lightLeak", [:], ["intensity": [Keyframe(a, 0, .easeIn), Keyframe(z, 1.8 * k, .hold)], "position": [Keyframe(a, -0.2, .linear), Keyframe(z, 0.5, .hold)]])
            effect(i, "lightLeak", [:], ["intensity": [Keyframe(0, 1.8 * k, .easeOut), Keyframe(h, 0, .hold)], "position": [Keyframe(0, 0.5, .linear), Keyframe(h, 1.2, .hold)]])
            pulse("exposureFlash", [:], "amount", 0.35 * k)
        case .filmBurn:
            pulse("filmBurn", ["speed": 1.4], "intensity", 2 * k)
            pulse("exposureFlash", [:], "amount", 0.3 * k)
        case .tear:
            pulse("digitalTear", ["count": 16, "rate": 24], "amount", 0.9 * k)
            pulse("rgbSplit", [:], "amount", w * 0.02 * k)
        case .tracking:
            pulse("trackingDistortion", ["height": 0.5, "speed": 3], "amount", k)
            pulse("analogNoise", [:], "amount", 0.6 * k)
        case .linearWipe: reveal("linearWipe", ["angle": angle])
        case .clockWipe: reveal("radialWipe")
        case .irisWipe: reveal("irisWipe")
        case .blinds: reveal("blindsWipe", ["angle": angle])
        case .gridWipe: reveal("gridWipe")
        case .dissolve: reveal("noiseDissolve")
        case .burnAway: reveal("burnDissolve")
        case .lumaFade: reveal("lumaDissolve")
        case .melt: reveal("displaceDissolve")
        case .push:
            overlap(); frame(o, a, a + 2 * h); frame(i, 0, 2 * h)
            let c = SegmentCurve.bezier(x1: 0.7, y1: 0, x2: 0.15, y2: 1), H = Double(comp.height)
            for (p, d) in [(TransformProperty.positionX, dx * w), (.positionY, dy * H)] where abs(d) > 1 {
                offset(o, p, from: (a, 0), to: (a + 2 * h, d), c)
                offset(i, p, from: (0, -d), to: (2 * h, 0), c)
            }
            stack(incoming, over: outgoing, in: &comp)
        case .starWipe: reveal("shapeWipe", ["shape": 0])
        case .heartWipe: reveal("shapeWipe", ["shape": 1, "turn": 0])
        case .zoomBurst:
            scale(1 + 0.5 * k, 1 + 0.55 * k, .exponentialOut)
            pulse("zoomBlur", [:], "amount", 0.85 * k)
            pulse("chromaticAberration", [:], "amount", 0.03 * k)
            effect(o, "exposureFlash", [:], ["amount": [Keyframe(a, 0, .easeIn), Keyframe(z, 0.3 * k, .hold)]])
            effect(i, "exposureFlash", [:], ["amount": [Keyframe(0, 0.55 * k, .exponentialOut), Keyframe(h * 1.8, 0, .hold)]])
        case .lensWhip:
            travel(2, .exponentialOut)
            pulse("lensDistortion", [:], "amount", 0.95 * k)
            pulse("directionalBlur", ["angle": angle], "length", w * 0.3 * k)
            pulse("chromaticAberration", [:], "amount", 0.03 * k)
        case .mirrorSpin:
            let turn = min(180 * k, 360)
            effect(o, "motionTile", [:], ["rotation": [Keyframe(a, 0, .easeIn), Keyframe(z, turn, .hold)], "scale": [Keyframe(a, 1, .easeIn), Keyframe(z, 1.7, .hold)]])
            effect(i, "motionTile", [:], ["rotation": [Keyframe(0, -turn, .exponentialOut), Keyframe(h, 0, .hold)], "scale": [Keyframe(0, 1.7, .exponentialOut), Keyframe(h, 1, .hold)]])
            pulse("spinBlur", [:], "angle", 40 * k)
        case .liquid:
            reveal("liquidWipe", ["size": w * 0.4, "sheen": 0.3])
            effect(i, "exposureFlash", [:], ["amount": [Keyframe(0, 0.35 * k, .easeOut), Keyframe(2 * h, 0, .hold)]])
        case .lightSweep: reveal("lightWipe", ["angle": angle])
        case .strips: reveal("panelSlide", ["angle": angle])
        case .paperTear: peel("paperRip", ["angle": angle + 90 > 180 ? angle - 270 : angle + 90, "edge": w * 0.026])
        case .splitPanel:
            overlap(); frame(o, a, a + 2 * h); frame(i, 0, 2 * h)
            let side: Double = dx < 0 ? 1 : -1, end = 2 * h
            // In from the side, a moment as a split screen, then open.
            effect(i, "motionTile", [:], ["offsetX": [Keyframe(0, side * 0.5, .exponentialOut), Keyframe(end * 0.4, side * 0.06, .linear), Keyframe(end * 0.62, side * 0.03, .velocitySnap), Keyframe(end, 0, .hold)]])
            effect(i, "slantedPanel", ["angle": 12 * side, "line": w * 0.007], [
                "width": [Keyframe(0, 0, .exponentialOut), Keyframe(end * 0.4, 0.3, .linear), Keyframe(end * 0.62, 0.33, .velocitySnap), Keyframe(end, 1, .hold)],
                "position": [Keyframe(0, side * 1.2, .exponentialOut), Keyframe(end * 0.4, side * 0.12, .linear), Keyframe(end * 0.62, side * 0.06, .velocitySnap), Keyframe(end, 0, .hold)]])
            effect(o, "motionTile", [:], ["offsetX": [Keyframe(a, 0, .exponentialOut), Keyframe(a + end * 0.4, -side * 0.14, .linear), Keyframe(a + end, -side * 0.2, .hold)]])
            effect(o, "exposureFlash", [:], ["amount": [Keyframe(a, 0, .easeOut), Keyframe(a + end * 0.4, -0.3, .hold)]])
            stack(incoming, over: outgoing, in: &comp)
        case .kaleido:
            pulse("kaleidoscope", ["segments": 6, "rotation": 30], "mix", 1)
            scale(1 + 0.3 * k, 1 + 0.3 * k)
            pulse("exposureFlash", [:], "amount", 0.25 * k)
        case .swing:
            // Turns the frame itself in 3D. Mirrored copies around it keep the edges out of sight.
            frame(o, a, outLen); frame(i, 0, h)
            let vertical = abs(dy) > abs(dx), p: TransformProperty = vertical ? .rotationX : .rotationY
            let way: Double = vertical ? (dy < 0 ? 1 : -1) : (dx < 0 ? -1 : 1), turn: Double = min(46 * k, 65) * way, room = 3.4
            comp.layers[o].is3D = true; comp.layers[i].is3D = true
            effect(o, "motionTile", [:], ["scale": [Keyframe(a, 1, .easeIn), Keyframe(z, room, .hold)], vertical ? "offsetY" : "offsetX": [Keyframe(a, 0, .easeIn), Keyframe(z, (vertical ? dy : dx) * 0.8, .hold)]])
            effect(i, "motionTile", [:], ["scale": [Keyframe(0, room, .exponentialOut), Keyframe(h, 1, .hold)], vertical ? "offsetY" : "offsetX": [Keyframe(0, -(vertical ? dy : dx) * 0.8, .exponentialOut), Keyframe(h, 0, .hold)]])
            scale(room, room, .exponentialOut)
            offset(o, p, from: (a, 0), to: (z, turn), .easeIn)
            offset(i, p, from: (0, -turn), to: (h, 0), .exponentialOut)
            pulse("directionalBlur", ["angle": angle], "length", w * 0.07 * k)
        case .cube: ring((abs(dy) > abs(dx) ? Double(comp.height) : w) / 2, step: 90, inside: false, dip: w * 0.35 * k)
        case .room: ring((abs(dy) > abs(dx) ? Double(comp.height) : w) / 2, step: 90, inside: true, dip: w * 0.12 * k)
        case .carousel: ring((abs(dy) > abs(dx) ? Double(comp.height) : w) * 1.05, step: 62, inside: false, dip: w * 0.25 * k)
        case .cardSwap:
            inSpace()
            let vertical = abs(dy) > abs(dx), far = w * 0.9, gap = (vertical ? Double(comp.height) * dy : w * dx) * 1.35
            func smooth(_ x: Double) -> Double { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }
            let slide = SegmentCurve.bezier(x1: 0.7, y1: 0, x2: 0.25, y2: 1)
            func moved(_ t: Double) -> Double { slide.progress((t - 0.18) / 0.64) }
            follow(o, .positionZ) { far * smooth($0 / 0.35) }
            follow(i, .positionZ) { far * smooth((1 - $0) / 0.35) }
            follow(o, vertical ? .positionY : .positionX) { gap * moved($0) }
            follow(i, vertical ? .positionY : .positionX) { gap * (moved($0) - 1) }
            let tilt: Double = 16 * min(k, 2) * (vertical ? 1 : -1) * (gap < 0 ? -1 : 1)
            for n in [o, i] {
                follow(n, vertical ? .rotationX : .rotationY) { t in
                    let x: Double = min(max((t - 0.12) / 0.76, 0), 1)
                    return tilt * sin(.pi * x)
                }
            }
            stack(incoming, over: outgoing, in: &comp)
        case .doors: peel("doorSwing", ["vertical": abs(dy) > abs(dx) ? 1 : 0], .easyEase)
        case .tumble:
            inSpace()
            let H = Double(comp.height)
            // One falls away backwards, then the other drops in from in front of the camera.
            func fall(_ t: Double) -> Double { pow(min(t / 0.8, 1), 1.5) }
            follow(o, .rotationX) { -80 * k * fall($0) }
            follow(o, .rotationY) { 40 * k * fall($0) }
            follow(o, .rotation) { 26 * k * fall($0) }
            follow(o, .positionZ) { H * 1.8 * fall($0) }
            follow(o, .positionY) { H * 1.2 * fall($0) * fall($0) }
            shade(o) { 0.7 * fall($0) }
            func land(_ t: Double) -> Double { pow(1 - min(max((t - 0.4) / 0.6, 0), 1), 2.5) }
            follow(i, .positionZ) { -H * 0.95 * land($0) }
            follow(i, .rotationX) { 32 * k * land($0) }
            follow(i, .rotation) { -14 * k * land($0) }
            let full = comp.layers[i].transform.opacity.value(at: 2 * h)
            comp.layers[i].transform.opacity = AnimatedValue(keyframes: [Keyframe(0, 0, .hold), Keyframe((h * 0.8).rounded(), 0, .linear), Keyframe((h * 1.1).rounded(.up), full, .hold)])
            stack(incoming, over: outgoing, in: &comp)
        case .flyThrough:
            overlap(); frame(o, a, a + 2 * h); frame(i, 0, 2 * h)
            // The camera passes through the first picture while the next one comes up from behind.
            comp.layers[o].is3D = true
            let eye = Double(comp.height) / 2 / tan(CameraSpec().fieldOfView * .pi / 360)
            follow(o, .positionZ) { -eye * 0.95 * $0 * $0 }
            follow(o, .rotation) { 16 * k * $0 * $0 }
            let shown = comp.layers[o].transform.opacity.value(at: a)
            comp.layers[o].transform.opacity = AnimatedValue(keyframes: [Keyframe(a, shown, .hold), Keyframe(a + (h * 0.9).rounded(), shown, .easeIn), Keyframe(a + (h * 1.8).rounded(.up), 0, .hold)])
            effect(o, "zoomBlur", [:], ["amount": [Keyframe(a, 0, .easeIn), Keyframe(a + 2 * h, 0.6 * k, .hold)]])
            effect(i, "motionTile", [:], ["scale": [Keyframe(0, 3, .exponentialOut), Keyframe(2 * h, 1, .hold)]])
            effect(i, "zoomBlur", [:], ["amount": [Keyframe(0, 0.45 * k, .easeOut), Keyframe(2 * h, 0, .hold)]])
            stack(outgoing, over: incoming, in: &comp)
        case .pageTurn: peel("pageCurl", ["angle": angle > 0 ? angle - 180 : angle + 180])
        case .stripTurn, .tileFlip:
            // One grid for both pictures: a tile shows the first until it is edge-on, then the second.
            overlap(); frame(o, a, a + 2 * h); frame(i, 0, 2 * h)
            let vertical = abs(dy) > abs(dx), tall = Double(comp.height) > w, grid: [String: Double] = kind == .stripTurn
                ? ["columns": vertical ? 1 : tall ? 6 : 9, "rows": vertical ? (tall ? 9 : 6) : 1, "order": angle]
                : ["columns": tall ? 5 : 8, "rows": tall ? 9 : 5, "order": angle]
            effect(o, "tileTurn", grid, ["progress": [Keyframe(a, 0, .linear), Keyframe(a + 2 * h, 1, .hold)]])
            effect(i, "tileTurn", grid.merging(["arrives": 1]) { $1 }, ["progress": [Keyframe(0, 1, .linear), Keyframe(2 * h, 0, .hold)]])
            stack(incoming, over: outgoing, in: &comp)
        case .shatter:
            peel("shatter", ["force": 1.2 * k], .easeIn)
            // Still until the hit.
            effect(o, "shake", ["frequency": 16], ["amplitude": [Keyframe(a - 1, 0, .linear), Keyframe(a, w * 0.03 * k, .exponentialOut), Keyframe(a + 2 * h, 0, .hold)],
                                                   "rotation": [Keyframe(a - 1, 0, .linear), Keyframe(a, 0.8 * k, .exponentialOut), Keyframe(a + 2 * h, 0, .hold)]])
        case .tunnel:
            frame(o, a, outLen); frame(i, 0, h)
            pulse("tunnel", ["speed": 2.4], "amount", 1)
            pulse("zoomBlur", [:], "amount", 0.35 * k)
        }
    }

    /// Puts one of two layers just above the other, choosing the move that changes
    /// least about what covers what elsewhere.
    static func stack(_ upper: UUID, over lower: UUID, in comp: inout Composition) {
        guard let u = comp.index(of: upper), let l = comp.index(of: lower), u < l else { return }
        func disturbed(_ moved: Layer, _ between: ArraySlice<Layer>) -> Int { between.filter { $0.startFrame < moved.endFrame && moved.startFrame < $0.endFrame }.count }
        let between = comp.layers[(u + 1)..<l]
        if disturbed(comp.layers[u], between) <= disturbed(comp.layers[l], between) {
            let m = comp.layers.remove(at: u); comp.layers.insert(m, at: l)
        } else {
            let m = comp.layers.remove(at: l); comp.layers.insert(m, at: u)
        }
    }
}
