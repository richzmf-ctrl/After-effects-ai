import Foundation

public struct ClipAssignment: Codable, Equatable, Sendable {
    public var shot: Int
    public var assetID: UUID
    public var sourceStart: Double
    public var descriptor: ShotDescriptor?
    /// 0…1; nil when the user chose the clip.
    public var match: Double?
    public init(shot: Int, assetID: UUID, sourceStart: Double, descriptor: ShotDescriptor? = nil, match: Double? = nil) {
        self.shot = shot; self.assetID = assetID; self.sourceStart = sourceStart; self.descriptor = descriptor; self.match = match
    }
}

/// Picks replacement footage for each shot by measured similarity.
public enum MediaMatcher {
    /// `fixed` assignments are kept and count as used footage.
    public static func assign(_ bp: ReferenceBlueprint, assets: [MediaAsset], fixed: [ClipAssignment] = []) -> [ClipAssignment] {
        let pool = assets.filter { $0.kind != .audio }
        guard !pool.isEmpty else { return fixed }
        var out = fixed
        var uses: [UUID: Int] = [:], ranges: [UUID: [(Double, Double)]] = [:]
        func note(_ a: ClipAssignment, _ length: Double) {
            uses[a.assetID, default: 0] += 1
            ranges[a.assetID, default: []].append((a.sourceStart, a.sourceStart + length))
        }
        for f in fixed where bp.shots.indices.contains(f.shot) { note(f, Double(bp.shots[f.shot].length) / bp.frameRate) }

        for i in bp.shots.indices where !fixed.contains(where: { $0.shot == i }) {
            let shot = bp.shots[i], need = Double(shot.length) / bp.frameRate
            var best: (ClipAssignment, Double)?
            for a in pool {
                let windows = a.descriptors.isEmpty ? [ShotDescriptor()] : a.descriptors
                for d in windows {
                    // Slide back when the window sits too near the end of the file.
                    let start = a.kind == .image ? 0 : max(0, min(d.start, a.duration - need))
                    var cost = a.descriptors.isEmpty ? 0.5 : distance(shot.descriptor, d, isImage: a.kind == .image)
                    if a.kind == .video, a.duration < need { cost += 0.4 * (1 - a.duration / need) }
                    // Repeats are allowed, but only once fresher footage runs out.
                    cost += 0.8 * Double(uses[a.id] ?? 0)
                    if a.kind == .video, (ranges[a.id] ?? []).contains(where: { start < $0.1 && $0.0 < start + need }) { cost += 0.6 }
                    if out.last?.assetID == a.id, pool.count > 1 { cost += 0.15 }
                    if cost < (best?.1 ?? .infinity) {
                        best = (ClipAssignment(shot: i, assetID: a.id, sourceStart: start, descriptor: a.descriptors.isEmpty ? nil : d,
                                               match: a.descriptors.isEmpty ? nil : max(0, 1 - distance(shot.descriptor, d, isImage: a.kind == .image))), cost)
                    }
                }
            }
            if let b = best?.0 { out.append(b); note(b, need) }
        }
        return out.sorted { $0.shot < $1.shot }
    }

    static func distance(_ a: ShotDescriptor, _ b: ShotDescriptor, isImage: Bool) -> Double {
        var c = 0.5 * abs(a.luma - b.luma) + 0.25 * abs(a.saturation - b.saturation)
        c += 0.25 * zip(a.meanColor, b.meanColor).reduce(0) { $0 + abs($1.0 - $1.1) } / 3
        let mb = isImage ? 0 : b.motion
        c += 0.15 * min(2, abs(log((a.motion + 0.002) / (mb + 0.002)))) / 2
        let la = (a.motionX * a.motionX + a.motionY * a.motionY).squareRoot(), lb = (b.motionX * b.motionX + b.motionY * b.motionY).squareRoot()
        if la > 0.003, lb > 0.003, !isImage { c += 0.08 * (1 - (a.motionX * b.motionX + a.motionY * b.motionY) / (la * lb)) }
        if let ax = a.subjectX, let ay = a.subjectY, let bx = b.subjectX, let by = b.subjectY {
            c += 0.3 * min(1, abs(ax - bx) + abs(ay - by))
            if let s = a.subjectSize, let t = b.subjectSize { c += 0.15 * min(1, abs(s - t)) }
        }
        if a.hasFace != b.hasFace { c += 0.1 }
        return c
    }
}
