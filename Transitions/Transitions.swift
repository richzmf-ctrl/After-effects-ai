import Foundation

public enum TransitionKind: String, Codable, Sendable, CaseIterable {
    case cut, crossfade, flash, dipToBlack, zoom, whip, spin, glitch
    case reverseZoom, warpZoom, pullback, slide, impactSlide, skewSlide, stretch, flip
    case ripple, swirl, vortex, bulgePop, blurThrough, lensBlur, bloom, rgbBurst, pixelate, lightLeak, filmBurn, tear, tracking
    case linearWipe, clockWipe, irisWipe, blinds, gridWipe, dissolve, burnAway, lumaFade, melt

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
        case .flip: "3D flip"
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
        }
    }

    public enum Family: String, Sendable, CaseIterable { case basic = "Basic", motion = "Motion", warp = "Warp", light = "Light", signal = "Signal", reveal = "Reveal" }
    public var family: Family {
        switch self {
        case .cut, .crossfade, .dipToBlack: .basic
        case .zoom, .whip, .spin, .reverseZoom, .pullback, .slide, .impactSlide, .skewSlide, .stretch, .flip: .motion
        case .warpZoom, .ripple, .swirl, .vortex, .bulgePop, .blurThrough, .lensBlur, .melt: .warp
        case .flash, .bloom, .lightLeak, .filmBurn: .light
        case .glitch, .rgbBurst, .pixelate, .tear, .tracking: .signal
        case .linearWipe, .clockWipe, .irisWipe, .blinds, .gridWipe, .dissolve, .burnAway, .lumaFade: .reveal
        }
    }
    /// Takes a direction in degrees.
    public var isDirectional: Bool { [.whip, .slide, .impactSlide, .skewSlide, .stretch, .linearWipe, .blinds, .flip].contains(self) }
    /// Both clips are on screen at once, so the neighbours are extended to overlap.
    public var overlaps: Bool { self == .crossfade || self == .melt || (family == .reveal) }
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
        let directions = [("right", 0.0), ("down right", 45), ("down", 90), ("down left", 135), ("left", 180), ("up left", -135), ("up", -90), ("up right", -45)]
        var out: [TransitionPreset] = []
        for k in TransitionKind.allCases where k != .cut {
            for (sn, s) in speeds {
                if k.isDirectional {
                    for (dn, d) in k == .flip ? directions.filter({ $0.1 == 0 || $0.1 == 180 }) : directions {
                        out.append(.init(name: "\(k.title) \(dn), \(sn)", kind: k, seconds: s, angle: d, strength: 1))
                    }
                } else if k.overlaps {
                    out.append(.init(name: "\(k.title), \(sn)", kind: k, seconds: s, angle: 0, strength: 1))
                } else {
                    for (n, v) in [("soft", 0.5), ("", 1), ("hard", 1.6)] { out.append(.init(name: "\(k.title)\(n.isEmpty ? "" : " " + n), \(sn)", kind: k, seconds: s, angle: 0, strength: v)) }
                }
            }
        }
        return out
    }()
}

/// Transitions are written as ordinary keyframes and effects on the two
/// neighbouring layers, so every part of them stays editable.
public enum TransitionBuilder {
    /// `frames` is the full length, centred on the cut. `angle` (degrees, 0 = right)
    /// steers directional kinds; `strength` scales how far things move or glow.
    public static func apply(_ kind: TransitionKind, to comp: inout Composition, outgoing: UUID, incoming: UUID,
                             frames: Int, angle: Double = 0, strength: Double = 1, confidence: Double? = nil) throws {
        guard let o = comp.index(of: outgoing), let i = comp.index(of: incoming) else { throw TimelineError.layerNotFound }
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
        /// Extends the outgoing clip under the incoming one, which ends up on top.
        func overlap() {
            comp.layers[o].durationFrames += half
            comp.layers[i].startFrame -= half
            comp.layers[i].durationFrames += half
            comp.layers[i].sourceStart -= h / comp.frameRate * comp.layers[i].speed
            comp.layers[i].mapAllAnimation { $0.shifted(by: h) }
            if comp.layers[i].sourceStart < 0, comp.layers[i].timeRemap == nil { comp.layers[i].sourceStart = 0 }
        }
        func raise() { if i < o { let l = comp.layers.remove(at: i); comp.layers.insert(l, at: o) } }
        func reveal(_ type: String, _ constants: [String: Double] = [:]) {
            overlap()
            effect(i, type, constants, ["progress": [Keyframe(0, 1, .easyEase), Keyframe(2 * h, 0, .hold)]])
            raise()
        }

        switch kind {
        case .cut: break
        case .crossfade:
            overlap()
            let full = comp.layers[i].transform.opacity.value(at: 2 * h)
            comp.layers[i].transform.opacity = AnimatedValue(keyframes: [Keyframe(0, 0, .linear), Keyframe(2 * h, full, .hold)])
            raise()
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
            effect(i, "shake", ["frequency": 14], ["amplitude": [Keyframe(0, 0, .easeIn), Keyframe(h * 0.6, w * 0.022 * k, .exponentialOut), Keyframe(h * 2.2, 0, .hold)]])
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
            comp.layers[o].is3D = true; comp.layers[i].is3D = true
            offset(o, .rotationY, from: (a, 0), to: (z, 90 * turn), .easeIn)
            offset(i, .rotationY, from: (0, -90 * turn), to: (h, 0), .easeOut)
        case .ripple:
            pulse("ripple", ["wavelength": w * 0.22, "speed": 3, "decay": 0.1], "amplitude", w * 0.07 * k)
            pulse("exposureFlash", [:], "amount", 0.22 * k)
        case .swirl: pulse("swirl", ["radius": 1.2], "angle", 260 * k, incoming: -1)
        case .vortex:
            pulse("vortex", ["pull": 1.2 * k], "angle", 420 * k, incoming: -1)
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
        }
    }
}
