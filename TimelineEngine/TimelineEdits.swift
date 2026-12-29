import Foundation

public enum TimelineError: Error, Equatable, LocalizedError {
    case layerNotFound, layerLocked, outsideLayer, wouldCreateCycle
    public var errorDescription: String? {
        switch self {
        case .layerNotFound: "That layer no longer exists."
        case .layerLocked: "The layer is locked."
        case .outsideLayer: "The playhead is not over this layer."
        case .wouldCreateCycle: "That would make a layer its own parent."
        }
    }
}

extension Composition {
    private func editable(_ id: UUID) throws -> Int {
        guard let i = index(of: id) else { throw TimelineError.layerNotFound }
        guard !layers[i].isLocked else { throw TimelineError.layerLocked }
        return i
    }

    /// Splits at `frame`; returns the new right-hand layer's id.
    @discardableResult
    public mutating func split(_ id: UUID, at frame: Int) throws -> UUID {
        let i = try editable(id)
        let left = layers[i]
        guard frame > left.startFrame, frame < left.endFrame else { throw TimelineError.outsideLayer }
        let cut = frame - left.startFrame
        var right = left
        right.id = UUID()
        right.startFrame = frame
        right.durationFrames = left.durationFrames - cut
        right.mapAllAnimation { $0.shifted(by: -Double(cut)) }
        right.sourceStart = left.sourceStart + Double(cut) / frameRate * left.speed
        right.fadeInFrames = 0
        right.effects = right.effects.map { var e = $0; e.id = UUID(); return e }
        layers[i].durationFrames = cut
        layers[i].fadeOutFrames = 0
        layers.insert(right, at: i + 1)
        return right.id
    }

    /// Moves the in-point. Content and animation stay put in composition time.
    public mutating func trimStart(_ id: UUID, to frame: Int) throws {
        let i = try editable(id)
        let new = min(max(0, frame), layers[i].endFrame - 1), delta = new - layers[i].startFrame
        guard delta != 0 else { return }
        layers[i].startFrame = new
        layers[i].durationFrames -= delta
        layers[i].sourceStart += Double(delta) / frameRate * layers[i].speed
        layers[i].mapAllAnimation { $0.shifted(by: -Double(delta)) }
    }

    public mutating func trimEnd(_ id: UUID, to frame: Int) throws {
        let i = try editable(id)
        layers[i].durationFrames = max(1, frame - layers[i].startFrame)
        durationFrames = max(durationFrames, layers[i].endFrame)
    }

    public mutating func move(_ id: UUID, toStart frame: Int) throws {
        let i = try editable(id)
        layers[i].startFrame = max(0, frame)
        durationFrames = max(durationFrames, layers[i].endFrame)
    }

    /// Removes a layer and closes the gap for everything that starts after it.
    public mutating func delete(_ id: UUID, ripple: Bool = false) throws {
        let i = try editable(id)
        let gone = layers.remove(at: i)
        for j in layers.indices {
            if layers[j].parentID == id { layers[j].parentID = nil }
            if layers[j].trackMatte?.layerID == id { layers[j].trackMatte = nil }
            if ripple, layers[j].startFrame >= gone.endFrame, !layers[j].isLocked { layers[j].startFrame -= gone.durationFrames }
        }
        if ripple {
            for j in markers.indices where markers[j].kind == .cut && markers[j].frame >= gone.endFrame { markers[j].frame -= gone.durationFrames }
            durationFrames = max(1, layers.map(\.endFrame).max() ?? durationFrames)
        }
    }

    @discardableResult
    public mutating func duplicate(_ id: UUID) throws -> UUID {
        guard let i = index(of: id) else { throw TimelineError.layerNotFound }
        var copy = layers[i]
        copy.id = UUID()
        copy.name += " copy"
        copy.isLocked = false
        copy.effects = copy.effects.map { var e = $0; e.id = UUID(); return e }
        layers.insert(copy, at: i + 1)
        return copy.id
    }

    /// Positive moves towards the viewer.
    public mutating func reorder(_ id: UUID, by offset: Int) throws {
        let i = try editable(id)
        let l = layers.remove(at: i)
        layers.insert(l, at: min(max(0, i + offset), layers.count))
    }

    public mutating func setParent(_ id: UUID, to parent: UUID?) throws {
        let i = try editable(id)
        var p = parent
        while let q = p {
            if q == id { throw TimelineError.wouldCreateCycle }
            p = layer(q)?.parentID
        }
        layers[i].parentID = parent
    }

    /// Stretches a layer to a new constant speed, keeping its source range.
    public mutating func setSpeed(_ id: UUID, _ speed: Double, ripple: Bool = false) throws {
        let i = try editable(id)
        guard speed != 0, speed.isFinite else { return }
        let old = layers[i], oldEnd = old.endFrame
        let factor = abs(old.speed) / abs(speed)
        let n = max(1, Int((Double(old.durationFrames) * factor).rounded()))
        layers[i].durationFrames = n
        layers[i].mapAllAnimation { $0.scaledTime(by: factor) }
        if old.timeRemap == nil {
            if (speed < 0) != (old.speed < 0) {
                // Reversing starts from the other end of the same source range.
                layers[i].sourceStart = old.sourceStart + Double(old.durationFrames) / frameRate * old.speed
            }
        }
        layers[i].speed = speed
        if ripple {
            let shift = layers[i].endFrame - oldEnd
            for j in layers.indices where j != i && layers[j].startFrame >= oldEnd && !layers[j].isLocked { layers[j].startFrame += shift }
        }
        durationFrames = max(durationFrames, layers.map(\.endFrame).max() ?? 1)
    }

    /// Reshapes time inside the layer without moving its edges.
    public mutating func applyVelocity(_ id: UUID, _ preset: VelocityPreset) throws { try applyVelocity(id, speed: preset.speed) }

    public mutating func applyVelocity(_ id: UUID, speed: (Double) -> Double) throws {
        let i = try editable(id)
        let l = layers[i], last = Double(l.durationFrames - 1)
        let a = l.sourceTime(atCompFrame: Double(l.startFrame), frameRate: frameRate)
        let b = l.sourceTime(atCompFrame: Double(l.startFrame) + last, frameRate: frameRate)
        let forward = Velocity.remap(frames: l.durationFrames, frameRate: frameRate, sourceStart: 0,
                                     sourceDuration: abs(b - a), speed: speed)
        layers[i].timeRemap = forward.mapValues { b >= a ? a + $0 : a - $0 }
    }

    /// Changes frame rate while keeping real-time positions.
    public mutating func convert(toFrameRate new: Double) {
        guard new > 0, new != frameRate else { return }
        let k = new / frameRate
        func c(_ f: Int) -> Int { Int((Double(f) * k).rounded()) }
        for i in layers.indices {
            let end = c(layers[i].endFrame)
            layers[i].startFrame = c(layers[i].startFrame)
            layers[i].durationFrames = max(1, end - layers[i].startFrame)
            layers[i].fadeInFrames = c(layers[i].fadeInFrames)
            layers[i].fadeOutFrames = c(layers[i].fadeOutFrames)
            layers[i].mapAllAnimation { $0.scaledTime(by: k) }
        }
        for i in markers.indices { markers[i].frame = c(markers[i].frame) }
        durationFrames = max(1, c(durationFrames))
        frameRate = new
    }

    /// Nearest interesting frame within `tolerance`, else `frame` unchanged.
    public func snap(_ frame: Int, excluding id: UUID? = nil, playhead: Int? = nil, tolerance: Int) -> Int {
        var targets = [0, durationFrames] + markers.map(\.frame)
        if let playhead { targets.append(playhead) }
        for l in layers where l.id != id { targets += [l.startFrame, l.endFrame] }
        guard let best = targets.min(by: { abs($0 - frame) < abs($1 - frame) }), abs(best - frame) <= tolerance else { return frame }
        return best
    }
}

extension Project {
    /// Wraps the given layers of the main composition into a nested one.
    @discardableResult
    public mutating func precompose(_ ids: Set<UUID>, name: String) -> UUID? {
        var comp = main
        let picked = comp.layers.filter { ids.contains($0.id) }
        guard let start = picked.map(\.startFrame).min(), let end = picked.map(\.endFrame).max(),
              let top = comp.layers.lastIndex(where: { ids.contains($0.id) }) else { return nil }
        var nested = Composition(name: name, width: comp.width, height: comp.height, frameRate: comp.frameRate, durationFrames: end - start)
        nested.background = RGBA(0, 0, 0, 0)
        nested.layers = picked.map { l in
            var l = l
            l.startFrame -= start
            if let p = l.parentID, !ids.contains(p) { l.parentID = nil }
            if let m = l.trackMatte, !ids.contains(m.layerID) { l.trackMatte = nil }
            return l
        }
        let holder = Layer(name: name, content: .composition(id: nested.id), startFrame: start, durationFrames: end - start)
        let below = comp.layers[...top].filter { !ids.contains($0.id) }.count
        comp.layers.removeAll { ids.contains($0.id) }
        for i in comp.layers.indices {
            if let p = comp.layers[i].parentID, ids.contains(p) { comp.layers[i].parentID = nil }
            if let m = comp.layers[i].trackMatte, ids.contains(m.layerID) { comp.layers[i].trackMatte = nil }
        }
        comp.layers.insert(holder, at: below)
        main = comp
        compositions.append(nested)
        return holder.id
    }
}

/// Snapshot undo. Value types share storage, so snapshots are cheap.
public struct UndoHistory<State: Equatable & Sendable>: Sendable {
    public private(set) var past: [(label: String, state: State)] = []
    public private(set) var future: [(label: String, state: State)] = []
    public var limit = 100
    public init() {}
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public var undoLabel: String? { past.last?.label }

    public mutating func record(_ label: String, before state: State) {
        past.append((label, state))
        if past.count > limit { past.removeFirst() }
        future.removeAll()
    }
    public mutating func undo(current: State) -> State? {
        guard let p = past.popLast() else { return nil }
        future.append((p.label, current))
        return p.state
    }
    public mutating func redo(current: State) -> State? {
        guard let f = future.popLast() else { return nil }
        past.append((f.label, current))
        return f.state
    }
}
