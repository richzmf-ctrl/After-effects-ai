import Foundation

public enum TransitionKind: String, Codable, Sendable, CaseIterable {
    case cut, crossfade, flash, dipToBlack, zoom, whip, spin, glitch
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
        }
    }
}

/// Transitions are written as ordinary keyframes and effects on the two
/// neighbouring layers, so every part of them stays editable.
public enum TransitionBuilder {
    /// `frames` is the full length, centred on the cut. `angle` (degrees, 0 = right)
    /// steers whips.
    public static func apply(_ kind: TransitionKind, to comp: inout Composition, outgoing: UUID, incoming: UUID,
                             frames: Int, angle: Double = 0, confidence: Double? = nil) throws {
        guard let o = comp.index(of: outgoing), let i = comp.index(of: incoming) else { throw TimelineError.layerNotFound }
        guard !comp.layers[o].isLocked, !comp.layers[i].isLocked else { throw TimelineError.layerLocked }
        // Leave at least one untouched frame in each clip.
        let half = min(max(1, frames / 2), max(1, comp.layers[o].durationFrames - 1), max(1, comp.layers[i].durationFrames - 1))
        let h = Double(half)
        let outLen = Double(comp.layers[o].durationFrames)
        let a = outLen - h, z = outLen - 1

        func effect(_ index: Int, _ type: String, _ constants: [String: Double], _ animated: [String: [Keyframe]]) {
            guard var e = EffectCatalog[type]?.make(constants, confidence: confidence) else { return }
            for (k, v) in animated { e.parameters[k] = AnimatedValue(keyframes: v) }
            comp.layers[index].effects.append(e)
        }
        /// Rises on the outgoing clip, falls on the incoming one.
        func pulse(_ type: String, _ constants: [String: Double], _ key: String, _ peak: Double) {
            effect(o, type, constants, [key: [Keyframe(a, 0, .easeIn), Keyframe(z, peak, .hold)]])
            effect(i, type, constants, [key: [Keyframe(0, peak, .easeOut), Keyframe(h, 0, .hold)]])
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

        switch kind {
        case .cut: break
        case .crossfade:
            // Overlap by extending the outgoing clip under the incoming one.
            comp.layers[o].durationFrames += half
            comp.layers[i].startFrame -= half
            comp.layers[i].durationFrames += half
            comp.layers[i].sourceStart -= h / comp.frameRate * comp.layers[i].speed
            comp.layers[i].mapAllAnimation { $0.shifted(by: h) }
            if comp.layers[i].sourceStart < 0, comp.layers[i].timeRemap == nil { comp.layers[i].sourceStart = 0 }
            let full = comp.layers[i].transform.opacity.value(at: 2 * h)
            comp.layers[i].transform.opacity = AnimatedValue(keyframes: [Keyframe(0, 0, .linear), Keyframe(2 * h, full, .hold)])
            if i < o { let l = comp.layers.remove(at: i); comp.layers.insert(l, at: o) }
        case .flash: pulse("exposureFlash", [:], "amount", 0.9)
        case .dipToBlack: pulse("exposureFlash", [:], "amount", -1)
        case .zoom:
            offset(o, .scale, from: (a, 1), to: (z, 1.6), .easeIn, multiply: true)
            offset(i, .scale, from: (0, 1.6), to: (h, 1), .easeOut, multiply: true)
            pulse("zoomBlur", [:], "amount", 0.3)
        case .whip:
            // Tile offset wraps the image, so no empty edge is revealed.
            let dx = cos(angle * .pi / 180), dy = sin(angle * .pi / 180)
            effect(o, "motionTile", [:], ["offsetX": [Keyframe(a, 0, .easeIn), Keyframe(z, dx, .hold)], "offsetY": [Keyframe(a, 0, .easeIn), Keyframe(z, dy, .hold)]])
            effect(i, "motionTile", [:], ["offsetX": [Keyframe(0, -dx, .easeOut), Keyframe(h, 0, .hold)], "offsetY": [Keyframe(0, -dy, .easeOut), Keyframe(h, 0, .hold)]])
            pulse("directionalBlur", ["angle": angle], "length", Double(comp.width) * 0.25)
        case .spin:
            offset(o, .rotation, from: (a, 0), to: (z, 35), .easeIn)
            offset(i, .rotation, from: (0, -35), to: (h, 0), .easeOut)
            offset(o, .scale, from: (a, 1), to: (z, 1.7), .easeIn, multiply: true)
            offset(i, .scale, from: (0, 1.7), to: (h, 1), .easeOut, multiply: true)
            pulse("spinBlur", [:], "angle", 14)
        case .glitch:
            pulse("glitch", [:], "amount", 0.8)
            pulse("rgbSplit", [:], "amount", 40)
        }
    }
}
