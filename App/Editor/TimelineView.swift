import SwiftUI
import ZMFCore

struct TimelineView: View {
    @Bindable var session: ProjectSession
    @Environment(AppModel.self) private var model
    @State private var pointsPerFrame = 3.0
    @State private var pinchStart: Double?
    @State private var multi = false
    @State private var search = ""
    @State private var searching = false

    private let row = 40.0, header = 112.0

    /// Front-most layer on top, the way editors expect.
    private var layers: [Layer] { session.comp.layers.reversed().filter { (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) && !(session.hidesShyLayers && $0.isShy) } }

    var body: some View {
        let c = session.comp, width = Double(c.durationFrames) * pointsPerFrame + 60
        VStack(spacing: 0) {
            toolbar
            if searching { TextField("Find a layer", text: $search).textFieldStyle(.roundedBorder).padding(6) }
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 26)
                        ForEach(layers) { LayerHeader(session: session, layer: $0, height: row, select: select) }
                    }.frame(width: header).background(Theme.panel).zIndex(1)
                    ScrollView(.horizontal, showsIndicators: false) {
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                Ruler(session: session, ppf: pointsPerFrame).frame(width: width, height: 26)
                                ForEach(layers) { l in
                                    LayerTrack(session: session, layer: l, ppf: pointsPerFrame, height: row, select: select).frame(width: width, height: row, alignment: .topLeading)
                                }
                            }
                            MarkerLines(comp: c, ppf: pointsPerFrame).frame(width: width).allowsHitTesting(false)
                            Rectangle().fill(Theme.playhead).frame(width: 1.5).offset(x: Double(session.playhead) * pointsPerFrame).allowsHitTesting(false)
                        }
                    }
                    .simultaneousGesture(MagnifyGesture().onChanged { g in
                        if pinchStart == nil { pinchStart = pointsPerFrame }
                        pointsPerFrame = min(40, max(0.3, pinchStart! * g.magnification))
                    }.onEnded { _ in pinchStart = nil })
                }
            }
            .overlay { if c.layers.isEmpty { Text("Add footage, text or shapes to begin.").font(.subheadline).foregroundStyle(.secondary).allowsHitTesting(false) } }
        }.background(Theme.background)
    }

    private func select(_ id: UUID) {
        if multi { if session.selection.remove(id) == nil { session.selection.insert(id) } } else { session.selection = session.selection == [id] ? [] : [id] }
        model.tap()
    }

    private var toolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                IconButton("Undo", "arrow.uturn.backward") { session.undo() }.disabled(!session.canUndo).accessibilityIdentifier("undo")
                IconButton("Redo", "arrow.uturn.forward") { session.redo() }.disabled(!session.canRedo)
                IconButton("Split at playhead", "scissors") { session.split() }.accessibilityIdentifier("split")
                IconButton("Duplicate", "plus.square.on.square") { session.each("Duplicate") { try $0.duplicate($1) } }.disabled(session.selection.isEmpty)
                IconButton("Delete", "trash") { session.each("Delete") { try $0.delete($1) }; session.selection = [] }.disabled(session.selection.isEmpty).accessibilityIdentifier("delete")
                IconButton("Ripple delete", "delete.left") { session.each("Ripple delete") { try $0.delete($1, ripple: true) }; session.selection = [] }.disabled(session.selection.isEmpty)
                IconButton("Bring forward", "arrow.up") { session.each("Reorder") { try $0.reorder($1, by: 1) } }.disabled(session.selection.isEmpty)
                IconButton("Send backward", "arrow.down") { session.each("Reorder") { try $0.reorder($1, by: -1) } }.disabled(session.selection.isEmpty)
                IconButton("Nest into composition", "square.stack.3d.down.right") {
                    let ids = session.selection
                    session.edit("Nest") { p in if let id = p.precompose(ids, name: "Nested") { session.selection = [id] } }
                }.disabled(session.selection.isEmpty)
                IconButton("Select several", "checklist", active: multi) { multi.toggle() }
                IconButton("Hide shy layers", session.hidesShyLayers ? "eye.slash.circle.fill" : "eye.slash.circle", active: session.hidesShyLayers) { session.hidesShyLayers.toggle() }
                IconButton("Add marker", "bookmark") { session.toggleMarker() }
                IconButton("Loop from here", "arrow.right.to.line") { if session.loopRange != nil { session.loopRange = nil } else { session.loopFromHere() } }
                IconButton("Loop until here", "arrow.left.to.line") { session.loopToHere() }
                IconButton("Find layer", "magnifyingglass", active: searching) { searching.toggle(); if !searching { search = "" } }
                IconButton("Zoom out", "minus.magnifyingglass") { pointsPerFrame = max(0.3, pointsPerFrame / 1.5) }
                IconButton("Zoom in", "plus.magnifyingglass") { pointsPerFrame = min(40, pointsPerFrame * 1.5) }
            }
        }.frame(height: 42).background(Theme.panel).overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }
}

private struct Ruler: View {
    let session: ProjectSession, ppf: Double
    var body: some View {
        Canvas { ctx, size in
            let fps = session.comp.frameRate
            let step = [1 / fps, 5 / fps, 0.5, 1, 2, 5, 10, 30, 60].first { $0 * fps * ppf > 56 } ?? 120
            if let r = session.loopRange { ctx.fill(Path(CGRect(x: Double(r.lowerBound) * ppf, y: 0, width: Double(r.upperBound - r.lowerBound) * ppf, height: size.height)), with: .color(Theme.accent.opacity(0.25))) }
            var t = 0.0
            while t * fps * ppf < size.width {
                let x = t * fps * ppf
                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 16)); $0.addLine(to: CGPoint(x: x, y: size.height)) }, with: .color(.white.opacity(0.35)))
                ctx.draw(Text(step < 0.5 ? "f\(Int((t * fps).rounded()))" : timecode(t).dropLast(3)).font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary), at: CGPoint(x: x + 3, y: 8), anchor: .leading)
                t += step
            }
        }
        .background(Theme.raised).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { session.seek(Int(($0.location.x / ppf).rounded())) })
        .accessibilityElement().accessibilityLabel("Time ruler").accessibilityIdentifier("ruler")
        .accessibilityAdjustableAction { session.seek(session.playhead + ($0 == .increment ? 1 : -1)) }
    }
}

private struct MarkerLines: View {
    let comp: Composition, ppf: Double
    var body: some View {
        Canvas { ctx, size in
            for m in comp.markers {
                let x = Double(m.frame) * ppf
                let c: Color = switch m.kind { case .user: Theme.key; case .beat: .cyan.opacity(0.35); case .drop: .pink; case .cut: .white.opacity(0.15) }
                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 18)); $0.addLine(to: CGPoint(x: x, y: size.height)) }, with: .color(c), lineWidth: m.kind == .drop || m.kind == .user ? 1.5 : 1)
            }
        }
    }
}

private struct LayerHeader: View {
    let session: ProjectSession, layer: Layer, height: Double, select: (UUID) -> Void
    private func toggle(_ k: WritableKeyPath<Layer, Bool>, _ label: String) {
        // Lock must be reversible, so it bypasses the locked-layer check.
        session.editComp(label) { c in if let i = c.index(of: layer.id) { c.layers[i][keyPath: k].toggle() } }
    }
    var body: some View {
        HStack(spacing: 0) {
            Button { toggle(\.isVisible, "Visibility") } label: { Image(systemName: layer.isVisible ? "eye" : "eye.slash").frame(width: 28, height: height).contentShape(Rectangle()) }
                .accessibilityLabel(layer.isVisible ? "Hide \(layer.name)" : "Show \(layer.name)")
            Button { select(layer.id) } label: {
                Text(layer.name).font(.caption).lineLimit(2).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            if layer.is3D { Image(systemName: "cube").foregroundStyle(.secondary) }
            if !layer.expressions.isEmpty { Image(systemName: "function").foregroundStyle(.pink) }
            if layer.isLocked { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
            if layer.isSolo { Image(systemName: "headphones").foregroundStyle(Theme.key) }
        }
        .font(.caption).buttonStyle(.plain).frame(height: height).padding(.trailing, 4)
        .background(session.selection.contains(layer.id) ? Theme.accent.opacity(0.22) : .clear)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
        .overlay(alignment: .leading) { if layer.label > 0 { Theme.track(layer).frame(width: 3) } }
        // Hold, then drag onto another layer to change the order.
        .draggable(layer.id.uuidString) { Label(layer.name, systemImage: Theme.icon(layer)).font(.caption).padding(8).background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)) }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first.flatMap(UUID.init), id != layer.id else { return false }
            session.editComp("Reorder") { c in
                guard let from = c.index(of: id), let to = c.index(of: layer.id) else { return }
                try c.reorder(id, by: to - from)
            }
            return true
        }
        .contextMenu {
            Button(layer.isLocked ? "Unlock" : "Lock", systemImage: "lock") { toggle(\.isLocked, "Lock") }
            Button(layer.isSolo ? "Unsolo" : "Solo", systemImage: "headphones") { toggle(\.isSolo, "Solo") }
            Button(layer.isShy ? "Not shy" : "Shy", systemImage: "eye.slash.circle") { toggle(\.isShy, "Shy") }
            Button(layer.is3D ? "Make 2D" : "Make 3D", systemImage: "cube") { toggle(\.is3D, "3D layer") }
            Menu("Label", systemImage: "tag") { ForEach(Theme.labels.indices, id: \.self) { i in Button(Theme.labels[i].name, systemImage: layer.label == i ? "checkmark" : "circle") { session.editComp("Label") { c in if let k = c.index(of: layer.id) { c.layers[k].label = i } } } } }
            if case .audio = layer.content { Button(layer.isMuted ? "Unmute" : "Mute", systemImage: "speaker.slash") { toggle(\.isMuted, "Mute") } }
            if case .video = layer.content { Button(layer.isMuted ? "Unmute" : "Mute", systemImage: "speaker.slash") { toggle(\.isMuted, "Mute") } }
            if layer.referenceShot != nil { Button(layer.isReconstructionLocked ? "Allow regeneration" : "Keep when regenerating", systemImage: "checkmark.seal") { toggle(\.isReconstructionLocked, "Keep clip") } }
        }
    }
}

private struct LayerTrack: View {
    let session: ProjectSession, layer: Layer, ppf: Double, height: Double, select: (UUID) -> Void
    /// Layer edges when the current drag began.
    @State private var origin: (start: Int, end: Int)?
    private var selected: Bool { session.selection.contains(layer.id) }

    var body: some View {
        let w = max(4, Double(layer.durationFrames) * ppf)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(Theme.track(layer).opacity(layer.isVisible ? 1 : 0.4))
            wave.clipShape(RoundedRectangle(cornerRadius: 6))
            Label(layer.name, systemImage: Theme.icon(layer)).font(.caption2).lineLimit(1).padding(.leading, selected ? 18 : 6).padding(.top, 4).frame(width: w, alignment: .leading).clipped()
            keys
            if selected {
                RoundedRectangle(cornerRadius: 6).stroke(.white, lineWidth: 1.5)
                if w > 44 { handle(.leading); handle(.trailing) }
            }
        }
        .frame(width: w, height: height - 4)
        .contentShape(Rectangle())
        .onTapGesture { select(layer.id) }
        // Unselected bars let the drag scroll the timeline instead.
        .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global).onChanged { drag($0, .move) }.onEnded { _ in end("Move") }, isEnabled: selected && !layer.isLocked)
        .offset(x: Double(layer.startFrame) * ppf, y: 2)
        .accessibilityElement(children: .ignore).accessibilityLabel(layer.name)
        .accessibilityValue("\(timecode(session.comp.seconds(Double(layer.startFrame)))) to \(timecode(session.comp.seconds(Double(layer.endFrame))))")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton).accessibilityAction { select(layer.id) }
    }

    private enum Drag { case move, start, end }

    private func drag(_ g: DragGesture.Value, _ kind: Drag) {
        if origin == nil { origin = (layer.startFrame, layer.endFrame); session.beginGesture() }
        guard let o = origin else { return }
        let d = Int((g.translation.width / ppf).rounded()), tol = max(1, Int(8 / ppf)), c = session.comp
        func snap(_ f: Int) -> Int { c.snap(f, excluding: layer.id, playhead: session.playhead, tolerance: tol) }
        session.editComp("Edit clip") { c in
            switch kind {
            case .move:
                var s = snap(o.start + d)
                // Snap by whichever edge is closer to something.
                if s == o.start + d { s = snap(o.end + d) - (o.end - o.start) }
                try c.move(layer.id, toStart: s)
            case .start: try c.trimStart(layer.id, to: snap(o.start + d))
            case .end: try c.trimEnd(layer.id, to: snap(o.end + d))
            }
        }
    }
    private func end(_ label: String) { origin = nil; session.endGesture(label) }

    private func handle(_ e: HorizontalEdge) -> some View {
        Capsule().fill(.white).frame(width: 4, height: 18).frame(width: 18, height: height - 4).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { drag($0, e == .leading ? .start : .end) }.onEnded { _ in end("Trim") })
            .frame(maxWidth: .infinity, alignment: e == .leading ? .leading : .trailing)
    }

    @ViewBuilder private var wave: some View {
        if let id = layer.content.assetID, let p = session.waveforms[id], !p.isEmpty, let a = session.project.asset(id), a.duration > 0 {
            Canvas { ctx, size in
                var path = Path()
                let fps = session.comp.frameRate
                for x in stride(from: 0.0, to: size.width, by: 2) {
                    let t = layer.sourceTime(atCompFrame: Double(layer.startFrame) + x / ppf, frameRate: fps), i = Int(t / a.duration * Double(p.count))
                    guard i >= 0, i < p.count else { continue }
                    let h = max(1, Double(p[i]) * size.height * 0.55)
                    path.addRect(CGRect(x: x, y: size.height - h, width: 1.2, height: h))
                }
                ctx.fill(path, with: .color(.white.opacity(layer.isMuted ? 0.12 : 0.4)))
            }.allowsHitTesting(false)
        }
    }

    private var keys: some View {
        Canvas { ctx, size in
            let frames = Set(layer.animatedPaths.flatMap { layer[$0]?.keyframes.map(\.frame) ?? [] })
            for f in frames where f >= 0 && f < Double(layer.durationFrames) + 1 {
                let c = CGPoint(x: f * ppf, y: size.height - 8)
                ctx.fill(Path { $0.move(to: CGPoint(x: c.x, y: c.y - 4)); $0.addLine(to: CGPoint(x: c.x + 4, y: c.y)); $0.addLine(to: CGPoint(x: c.x, y: c.y + 4)); $0.addLine(to: CGPoint(x: c.x - 4, y: c.y)); $0.closeSubpath() }, with: .color(Theme.key))
            }
        }.allowsHitTesting(false)
    }
}
