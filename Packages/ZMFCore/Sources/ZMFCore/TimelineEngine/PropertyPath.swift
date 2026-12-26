import Foundation

/// Addresses any animatable value on a layer.
public enum PropertyPath: Hashable, Sendable, Codable {
    case transform(TransformProperty)
    case effect(UUID, String)
    case timeRemap
    case volume
}

extension Layer {
    public subscript(_ path: PropertyPath) -> AnimatedValue? {
        get {
            switch path {
            case .transform(let p): return transform[p]
            case .effect(let id, let key):
                guard let e = effects.first(where: { $0.id == id }) else { return nil }
                return e.parameters[key] ?? EffectCatalog[e.type]?.spec(key).map { AnimatedValue($0.defaultValue) }
            case .timeRemap: return timeRemap
            case .volume: return volume
            }
        }
        set {
            switch path {
            case .transform(let p): if let newValue { transform[p] = newValue }
            case .effect(let id, let key):
                if let i = effects.firstIndex(where: { $0.id == id }), let newValue { effects[i].parameters[key] = newValue }
            case .timeRemap: timeRemap = newValue
            case .volume: if let newValue { volume = newValue }
            }
        }
    }

    public var animatedPaths: [PropertyPath] {
        var out: [PropertyPath] = TransformProperty.allCases.filter { transform[$0].isAnimated }.map { .transform($0) }
        for e in effects { for k in e.parameters.keys.sorted() where e.parameters[k]!.isAnimated { out.append(.effect(e.id, k)) } }
        if timeRemap?.isAnimated == true { out.append(.timeRemap) }
        if volume.isAnimated { out.append(.volume) }
        return out
    }

    public func title(_ path: PropertyPath) -> String {
        switch path {
        case .transform(let p): return p.title
        case .effect(let id, let key):
            guard let e = effects.first(where: { $0.id == id }), let d = EffectCatalog[e.type] else { return key }
            return "\(d.title) · \(d.spec(key)?.title ?? key)"
        case .timeRemap: return "Time remap"
        case .volume: return "Volume"
        }
    }

    mutating func mapAllAnimation(_ f: (AnimatedValue) -> AnimatedValue) {
        for p in TransformProperty.allCases { transform[p] = f(transform[p]) }
        for i in effects.indices { effects[i].parameters = effects[i].parameters.mapValues(f) }
        timeRemap = timeRemap.map(f)
        volume = f(volume)
    }
}
