import SwiftUI
import ZMFCore

struct GraphEditorView: View {
    @Bindable var session: ProjectSession
    @State private var showSpeed = false
    @State private var selectedKey: UUID?
    @State private var showReference = true
    @State private var copied: SegmentCurve?
    /// Frozen while dragging so the axes don't rescale underfoot.
    @State private var frozen: ClosedRange<Double>?
    /// Keys picked in "select several" mode.
    @State private var chosen: Set<UUID> = []
    @State private var several = false
    @State private var asking: Ask?
    @State private var typed = ""
    @State private var second = ""
    @Environment(AppModel.self) private var model
    private enum Ask: String { case value = "Keyframe value", frame = "Keyframe frame", stretch = "Stretch keyframes", velocity = "Keyframe velocity", saveCurve = "Save curve" }

    var body: some View {
        if let l = session.selected {
            let paths = available(l), path = session.focusedPath.flatMap { p in paths.contains(p) ? p : nil } ?? paths.first ?? .transform(.scale)
            VStack(spacing: 0) {
                HStack {
                    Menu {
                        ForEach(paths, id: \.self) { p in Button(l.title(p)) { session.focusedPath = p; selectedKey = nil } }
                    } label: { Label(l.title(path), systemImage: "chevron.up.chevron.down").font(.subheadline).lineLimit(1) }.accessibilityIdentifier("graphProperty")
                    Spacer()
                    Picker("Graph", selection: $showSpeed) { Text("Value").tag(false); Text("Speed").tag(true) }.pickerStyle(.segmented).frame(width: 140)
                    if reference(l, path) != nil { IconButton("Reference curve", "waveform.path.ecg", active: showReference) { showReference.toggle() } }
                }.padding(.horizontal, 10).frame(height: 44)
                GeometryReader { g in graph(l, path, g.size) }.background(Theme.background).clipped()
                controls(l, path)
            }
            .onChange(of: path) { _, _ in chosen = []; selectedKey = nil }
            .alert(asking?.rawValue ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { a in
                TextField(a == .velocity ? "Units per second" : a == .saveCurve ? "Name" : a == .stretch ? "Time, %" : "Number", text: $typed).keyboardType(a == .saveCurve ? .default : .numbersAndPunctuation)
                if a == .velocity || a == .stretch { TextField(a == .velocity ? "Influence, %" : "Value, %", text: $second).keyboardType(.numbersAndPunctuation) }
                Button("Set") { answer(a, l, path) }
                Button("Cancel", role: .cancel) {}
            }
        } else { ContentUnavailableView("Select one layer", systemImage: "point.topleft.down.to.point.bottomright.curvepath", description: Text("Its animated properties appear here as editable curves.")) }
    }

    private func available(_ l: Layer) -> [PropertyPath] {
        var p = l.animatedPaths
        for t in [TransformProperty.positionX, .positionY, .scale, .rotation, .opacity] where !p.contains(.transform(t)) { p.append(.transform(t)) }
        if case .video = l.content, !p.contains(.timeRemap) { p.append(.timeRemap) }
        if let f = session.focusedPath, !p.contains(f), l[f] != nil { p.append(f) }
        return p
    }

    private func value(_ l: Layer, _ p: PropertyPath) -> AnimatedValue {
        if p == .timeRemap, l.timeRemap == nil {
            let fps = session.comp.frameRate, n = Double(max(1, l.durationFrames - 1))
            return AnimatedValue(keyframes: [Keyframe(0, l.sourceStart, .linear), Keyframe(n, l.sourceStart + n / fps * l.speed, .linear)])
        }
        return l[p] ?? AnimatedValue(0)
    }

    /// The measured path from the reference, scaled onto this layer's curve so shapes can be compared.
    private func reference(_ l: Layer, _ p: PropertyPath) -> [Double]? {
        guard let i = l.referenceShot, let b = session.project.blueprint, b.shots.indices.contains(i), case .transform(let t) = p else { return nil }
        let m = b.shots[i].motion, raw: [Double]
        switch t { case .positionX: raw = m.rawX; case .positionY: raw = m.rawY; case .scale: raw = m.rawScale; case .rotation: raw = m.rawRotation; default: return nil }
        guard raw.count > 2, let lo = raw.min(), let hi = raw.max(), hi - lo > 1e-6 else { return nil }
        let own = value(l, p).sampled(frames: l.durationFrames)
        guard let a = own.min(), let z = own.max(), z - a > 1e-6 else { return nil }
        return raw.map { a + ($0 - lo) / (hi - lo) * (z - a) }
    }

    private func graph(_ l: Layer, _ path: PropertyPath, _ size: CGSize) -> some View {
        let v = value(l, path), n = max(1, l.durationFrames - 1), fps = session.comp.frameRate
        let samples = (0...min(400, n * 4)).map { i -> (Double, Double) in
            let f = Double(i) / Double(min(400, n * 4)) * Double(n)
            return (f, showSpeed ? v.velocity(at: f) * fps : v.value(at: f))
        }
        let ref = showReference && !showSpeed ? reference(l, path) : nil
        let all = samples.map(\.1) + (ref ?? []), lo0 = all.min() ?? 0, hi0 = all.max() ?? 1, pad = max((hi0 - lo0) * 0.18, abs(hi0) * 0.02, 0.01)
        let r = frozen ?? (lo0 - pad)...(hi0 + pad), span = r.upperBound - r.lowerBound
        func pt(_ f: Double, _ y: Double) -> CGPoint { CGPoint(x: 16 + f / Double(n) * (size.width - 32), y: size.height - (y - r.lowerBound) / span * size.height) }
        return ZStack(alignment: .topLeading) {
            Canvas { ctx, s in
                for i in 0...4 {
                    let y = r.lowerBound + span * Double(i) / 4, p = pt(0, y)
                    ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: p.y)); $0.addLine(to: CGPoint(x: s.width, y: p.y)) }, with: .color(.white.opacity(0.08)))
                    ctx.draw(Text(y.formatted(.number.precision(.fractionLength(0...2)))).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: 4, y: p.y - 6), anchor: .leading)
                }
                if let ref {
                    ctx.stroke(Path { p in for (i, y) in ref.enumerated() { let q = pt(Double(i), y); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } } }, with: .color(.cyan.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                ctx.stroke(Path { p in for (i, q) in samples.enumerated() { let c = pt(q.0, q.1); if i == 0 { p.move(to: c) } else { p.addLine(to: c) } } }, with: .color(Theme.accent), lineWidth: 2)
                let x = pt(Double(session.playhead - l.startFrame), 0).x
                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: s.height)) }, with: .color(Theme.playhead))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in session.seek(l.startFrame + Int(((g.location.x - 16) / max(1, size.width - 32) * Double(n)).rounded())) })
            if !showSpeed {
                handles(l, path, v, pt, size, n, span, r)
                ForEach(v.keyframes) { k in
                    Rectangle().fill(selectedKey == k.id || chosen.contains(k.id) ? .white : Theme.key).frame(width: 11, height: 11).rotationEffect(.degrees(45)).frame(width: 40, height: 40).contentShape(Rectangle())
                        .position(pt(k.frame, k.value))
                        .onTapGesture { if several { if chosen.remove(k.id) == nil { chosen.insert(k.id) } }; selectedKey = k.id }
                        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("graph")).onChanged { g in
                            if frozen == nil { frozen = r; session.beginGesture() }
                            selectedKey = k.id
                            let f = ((g.location.x - 16) / (size.width - 32) * Double(n)).rounded(), y = r.lowerBound + (size.height - g.location.y) / size.height * span
                            if several, chosen.count > 1, chosen.contains(k.id), let now = v.keyframes.first(where: { $0.id == k.id }) {
                                // The whole selection moves together.
                                let df = f - now.frame, dv = y - now.value, all = v.keyframes.filter { chosen.contains($0.id) }
                                guard let lo = all.first?.frame, let hi = all.last?.frame, lo + df >= 0, hi + df <= Double(n) else { return }
                                change(l, path) { a in for q in df > 0 ? all.reversed() : all { a.moveKeyframe(q.id, toFrame: q.frame + df, value: q.value + dv) } }
                            } else { change(l, path) { $0.moveKeyframe(k.id, toFrame: min(max(0, f), Double(n)), value: y) } }
                        }.onEnded { _ in frozen = nil; session.endGesture("Move keyframe") })
                        .accessibilityLabel("Keyframe at frame \(Int(k.frame)), value \(k.value.formatted())")
                }
            }
        }.coordinateSpace(name: "graph")
    }

    /// Bezier handles of the selected key's outgoing segment.
    @ViewBuilder private func handles(_ l: Layer, _ path: PropertyPath, _ v: AnimatedValue, _ pt: @escaping (Double, Double) -> CGPoint, _ size: CGSize, _ n: Int, _ span: Double, _ r: ClosedRange<Double>) -> some View {
        if let i = v.keyframes.firstIndex(where: { $0.id == selectedKey }), i + 1 < v.keyframes.count {
            let a = v.keyframes[i], b = v.keyframes[i + 1], df = b.frame - a.frame, dv = b.value - a.value
            // Flat segments still need draggable handles, so give them height.
            let unit = abs(dv) > span * 0.02 ? dv : span * 0.4
            if case .bezier(let x1, let y1, let x2, let y2) = a.curve {
                let p1 = pt(a.frame + df * x1, a.value + unit * y1), p2 = pt(a.frame + df * x2, abs(dv) > span * 0.02 ? a.value + dv * y2 : b.value + unit * (y2 - 1))
                Path { $0.move(to: pt(a.frame, a.value)); $0.addLine(to: p1); $0.move(to: pt(b.frame, b.value)); $0.addLine(to: p2) }.stroke(.white.opacity(0.5), lineWidth: 1).allowsHitTesting(false)
                ForEach(0..<2, id: \.self) { h in
                    Circle().fill(Theme.accent).overlay(Circle().stroke(.white)).frame(width: 13, height: 13).frame(width: 40, height: 40).contentShape(Rectangle())
                        .position(h == 0 ? p1 : p2)
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("graph")).onChanged { g in
                            if frozen == nil { frozen = r; session.beginGesture() }
                            let f = (g.location.x - 16) / (size.width - 32) * Double(n), y = r.lowerBound + (size.height - g.location.y) / size.height * span
                            let x = min(max((f - a.frame) / df, 0), 1), q = abs(dv) > span * 0.02 ? (y - a.value) / dv : h == 0 ? (y - a.value) / unit : (y - b.value) / unit + 1
                            let yy = min(max(q, -2), 3)
                            change(l, path) { $0.setCurve(a.id, h == 0 ? .bezier(x1: x, y1: yy, x2: x2, y2: y2) : .bezier(x1: x1, y1: y1, x2: x, y2: yy)) }
                        }.onEnded { _ in frozen = nil; session.endGesture("Edit curve") })
                        .accessibilityLabel(h == 0 ? "Outgoing handle" : "Incoming handle")
                }
            }
        }
    }

    private func change(_ l: Layer, _ path: PropertyPath, _ f: (inout AnimatedValue) -> Void) {
        session.editLayer(l.id, "Edit curve") { l in
            var v = l[path] ?? value(l, path)
            f(&v)
            l[path] = v
        }
    }

    private func controls(_ l: Layer, _ path: PropertyPath) -> some View {
        let v = value(l, path), local = Double(session.playhead - l.startFrame), key = v.keyframes.first { $0.id == selectedKey }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                IconButton("Add keyframe at playhead", "diamond") { change(l, path) { $0.setKeyframe($0.value(at: local), at: local) } }.accessibilityIdentifier("addKey")
                IconButton("Delete keyframe", "trash") { change(l, path) { $0 = $0.removing(picked) }; selectedKey = nil; chosen = [] }.disabled(picked.isEmpty)
                IconButton("Select several keyframes", "checklist", active: several) { several.toggle(); if !several { chosen = [] } }
                Menu {
                    if let key {
                        Button("Set value") { typed = key.value.formatted(.number.grouping(.never)); asking = .value }
                        Button("Set frame") { typed = "\(Int(key.frame))"; asking = .frame }
                        Button("Set velocity") { typed = "0"; second = "33"; asking = .velocity }
                    }
                    Button("Copy keyframes") { session.keyClipboard = v.copied(picked.isEmpty ? nil : picked) }.disabled(!v.isAnimated)
                    Button("Paste keyframes at playhead") { change(l, path) { $0 = $0.pasting(session.keyClipboard, at: local) } }.disabled(session.keyClipboard.isEmpty)
                    Button("Duplicate at playhead") { let k = v.copied(picked.isEmpty ? nil : picked); change(l, path) { $0 = $0.pasting(k, at: local) } }.disabled(!v.isAnimated)
                    Button("Reverse") { change(l, path) { $0 = $0.reversed(picked.count > 1 ? picked : nil) } }.disabled(v.keyframes.count < 2)
                    Button("Stretch or scale") { typed = "100"; second = "100"; asking = .stretch }.disabled(v.keyframes.count < 2)
                    Divider()
                    Button("Copy curve") { copied = key?.curve }.disabled(key == nil)
                    Button("Paste curve") { if let c = copied { apply(l, path, c) } }.disabled(copied == nil)
                    Button("Save this curve") { typed = ""; asking = .saveCurve }.disabled(key == nil)
                    if path.supportsExpressions { Divider(); Button("Expression") { session.editingExpression = ExpressionTarget(layer: l.id, path: path) } }
                } label: { Image(systemName: "ellipsis.circle").frame(width: 40, height: 40) }.accessibilityLabel("Keyframe tools").accessibilityIdentifier("keyTools")
                ForEach(model.curves) { p in
                    Button(p.name) { apply(l, path, p.curve) }.buttonStyle(.bordered).controlSize(.small).tint(key?.curve == p.curve ? Theme.accent : .teal)
                        .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { model.deleteCurve(p) } }
                }
                ForEach(SegmentCurve.presets, id: \.name) { p in
                    Button(p.name) { apply(l, path, p.curve) }.buttonStyle(.bordered).controlSize(.small).tint(key?.curve == p.curve ? Theme.accent : .gray)
                }
                if path == .timeRemap {
                    Menu("Velocity") { ForEach(VelocityPreset.allCases, id: \.self) { p in Button(p.title) { session.editComp("Velocity") { try $0.applyVelocity(l.id, p) } } } }.buttonStyle(.bordered).controlSize(.small)
                    if l.timeRemap != nil { Button("Remove remap") { session.editLayer(l.id, "Remove time remap") { $0.timeRemap = nil } }.buttonStyle(.bordered).controlSize(.small) }
                }
            }.padding(.horizontal, 8)
        }.frame(height: 48).background(Theme.panel)
    }

    private var picked: Set<UUID> { chosen.isEmpty ? Set([selectedKey].compactMap { $0 }) : chosen }

    private func answer(_ a: Ask, _ l: Layer, _ path: PropertyPath) {
        func n(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")).flatMap { $0.isFinite ? $0 : nil } }
        let v = value(l, path)
        if a == .saveCurve {
            if !typed.isEmpty, let k = v.keyframes.first(where: { $0.id == selectedKey }) { model.saveCurve(SavedCurve(name: typed, curve: k.curve)) }
            return
        }
        guard let x = n(typed) else { return }
        if a == .stretch { change(l, path) { $0 = $0.scaled(picked.count > 1 ? picked : nil, time: max(x, 1) / 100, value: (n(second) ?? 100) / 100) }; return }
        guard let i = v.keyframes.firstIndex(where: { $0.id == selectedKey }) else { return }
        let k = v.keyframes[i], fps = session.comp.frameRate
        switch a {
        case .value: change(l, path) { $0.moveKeyframe(k.id, toFrame: k.frame, value: x) }
        case .frame: change(l, path) { $0.moveKeyframe(k.id, toFrame: min(max(0, x), Double(l.durationFrames)), value: k.value) }
        default:
            // Speed through a key: the same on both sides, so the movement stays smooth.
            let pull = min(max((n(second) ?? 33) / 100, 0.01), 1)
            func curve(_ a: Keyframe, _ b: Keyframe, out: Bool) -> SegmentCurve {
                let d = b.value - a.value, s = (b.frame - a.frame) / fps, was = a.curve.velocity(delta: d, seconds: s)
                return out ? .fromVelocity(outSpeed: x, outInfluence: pull, inSpeed: was?.inSpeed ?? 0, inInfluence: was?.inInfluence ?? 0.33, delta: d, seconds: s)
                    : .fromVelocity(outSpeed: was?.outSpeed ?? 0, outInfluence: was?.outInfluence ?? 0.33, inSpeed: x, inInfluence: pull, delta: d, seconds: s)
            }
            change(l, path) { q in
                if i + 1 < v.keyframes.count { q.setCurve(k.id, curve(k, v.keyframes[i + 1], out: true)) }
                if i > 0 { q.setCurve(v.keyframes[i - 1].id, curve(v.keyframes[i - 1], k, out: false)) }
            }
        }
    }

    /// To the selected segment, or every segment when none is selected.
    private func apply(_ l: Layer, _ path: PropertyPath, _ c: SegmentCurve) {
        change(l, path) { v in if picked.isEmpty { v.setAllCurves(c) } else { for k in picked { v.setCurve(k, c) } } }
    }
}
