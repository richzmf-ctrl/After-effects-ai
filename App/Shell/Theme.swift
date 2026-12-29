import SwiftUI
import ZMFCore

enum Theme {
    static let background = Color(red: 0.055, green: 0.055, blue: 0.07)
    static let panel = Color(red: 0.095, green: 0.095, blue: 0.12)
    static let raised = Color(red: 0.145, green: 0.145, blue: 0.18)
    static let line = Color.white.opacity(0.09)
    static let accent = Color(red: 0.64, green: 0.47, blue: 1)
    static let key = Color(red: 1, green: 0.78, blue: 0.3)
    static let playhead = Color(red: 1, green: 0.35, blue: 0.45)

    /// Timeline label colours; 0 follows the layer type.
    static let labels: [(name: String, color: Color)] = [
        ("Automatic", .clear), ("Red", Color(red: 0.78, green: 0.25, blue: 0.28)), ("Orange", Color(red: 0.82, green: 0.47, blue: 0.18)), ("Yellow", Color(red: 0.68, green: 0.58, blue: 0.15)),
        ("Green", Color(red: 0.24, green: 0.58, blue: 0.32)), ("Teal", Color(red: 0.15, green: 0.55, blue: 0.58)), ("Blue", Color(red: 0.24, green: 0.42, blue: 0.82)), ("Pink", Color(red: 0.78, green: 0.33, blue: 0.6)),
    ]

    static func track(_ l: Layer) -> Color {
        if l.label > 0, labels.indices.contains(l.label) { return labels[l.label].color }
        return switch l.content {
        case .video: Color(red: 0.36, green: 0.33, blue: 0.78)
        case .image: Color(red: 0.22, green: 0.5, blue: 0.72)
        case .audio: l.isVoiceover ? Color(red: 0.72, green: 0.42, blue: 0.2) : Color(red: 0.16, green: 0.55, blue: 0.45)
        case .text: Color(red: 0.75, green: 0.3, blue: 0.5)
        case .shape, .solid: Color(red: 0.55, green: 0.45, blue: 0.2)
        case .adjustment: Color(red: 0.5, green: 0.3, blue: 0.62)
        case .null: Color(white: 0.35)
        case .composition: Color(red: 0.3, green: 0.42, blue: 0.55)
        case .placeholder: Color(white: 0.25)
        case .particles: Color(red: 0.72, green: 0.38, blue: 0.16)
        case .camera: Color(red: 0.2, green: 0.45, blue: 0.6)
        case .light: Color(red: 0.62, green: 0.54, blue: 0.18)
        case .model: Color(red: 0.3, green: 0.5, blue: 0.42)
        }
    }
    static func icon(_ l: Layer) -> String {
        switch l.content {
        case .video: "film"
        case .image: "photo"
        case .audio: l.isVoiceover ? "mic" : "music.note"
        case .text: "textformat"
        case .shape: "square.on.circle"
        case .solid: "square.fill"
        case .adjustment: "circle.lefthalf.filled"
        case .null: "scope"
        case .composition: "square.stack.3d.down.right"
        case .placeholder: "square.dashed"
        case .particles: "aqi.medium"
        case .camera: "video"
        case .light: "lightbulb"
        case .model: "cube"
        }
    }
}

struct IconButton: View {
    let title: String, icon: String
    var active = false
    let action: () -> Void
    init(_ title: String, _ icon: String, active: Bool = false, action: @escaping () -> Void) { self.title = title; self.icon = icon; self.active = active; self.action = action }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(width: 40, height: 40)
                .foregroundStyle(active ? Theme.accent : .primary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.panel)
    }
}

struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }
}
extension View { func card() -> some View { modifier(Card()) } }

/// Slider plus an exact value field.
struct ValueRow: View {
    let title: String
    var unit = ""
    let value: Double
    let range: ClosedRange<Double>
    var animated = false
    var onKeyframe: (() -> Bool)?
    let onBegin: () -> Void
    let onChange: (Double) -> Void
    let onEnd: () -> Void
    var isKeyed = false
    var onSelect: (() -> Void)?
    /// Extra actions on a long press of the title.
    var menu: AnyView?
    /// Shown when an expression drives the value.
    var isDriven = false
    @State private var typing = ""
    @State private var editing = false

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 8) {
                if let onKeyframe {
                    Button { _ = onKeyframe() } label: {
                        Image(systemName: isKeyed ? "diamond.fill" : "diamond").font(.system(size: 13)).foregroundStyle(animated ? Theme.key : .secondary).frame(width: 30, height: 30).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(isKeyed ? "Remove \(title) keyframe" : "Add \(title) keyframe")
                }
                Button { onSelect?() } label: { HStack(spacing: 4) { Text(title).font(.subheadline).lineLimit(1); if isDriven { Image(systemName: "function").font(.caption).foregroundStyle(.pink) } }.contentShape(Rectangle()) }
                    .buttonStyle(.plain).disabled(onSelect == nil).contextMenu { menu }
                Spacer(minLength: 4)
                Button { typing = value.formatted(.number.precision(.fractionLength(0...3)).grouping(.never)); editing = true } label: {
                    Text(value.formatted(.number.precision(.fractionLength(0...2))) + unit).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 8).padding(.vertical, 4).background(Theme.raised, in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).accessibilityLabel("\(title), \(value.formatted())\(unit). Type a value")
            }
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: onChange), in: range) { $0 ? onBegin() : onEnd() }
                .accessibilityLabel(title)
        }
        .alert(title, isPresented: $editing) {
            TextField("Value", text: $typing).keyboardType(.numbersAndPunctuation)
            Button("Set") { if let v = Double(typing.replacingOccurrences(of: ",", with: ".")), v.isFinite { onBegin(); onChange(v); onEnd() } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct ActivityOverlay: View {
    let progress: AnalysisService.Progress
    let cancel: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            Text(progress.stage).font(.headline).multilineTextAlignment(.center)
            ProgressView(value: min(1, max(0, progress.fraction)))
            Text("\(Int(progress.fraction * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Button("Cancel", role: .cancel, action: cancel).buttonStyle(.bordered)
        }
        .padding(20).frame(maxWidth: 320).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)).padding()
        .accessibilityElement(children: .contain).accessibilityIdentifier("activity")
    }
}

struct SessionChrome: ViewModifier {
    @Bindable var session: ProjectSession
    func body(content: Content) -> some View {
        content
            .overlay { if let a = session.activity { ZStack { Color.black.opacity(0.45).ignoresSafeArea(); ActivityOverlay(progress: a) { session.cancelWork() } } } }
            .alert("Something went wrong", isPresented: Binding(get: { session.error != nil }, set: { if !$0 { session.error = nil } })) { Button("OK") {} } message: { Text(session.error ?? "") }
    }
}
extension View { func sessionChrome(_ s: ProjectSession) -> some View { modifier(SessionChrome(session: s)) } }

/// A menu picker that keeps its label outside of forms.
struct MenuRow<Value: Hashable, Content: View>: View {
    let title: String
    @Binding var selection: Value
    let content: Content
    init(_ title: String, selection: Binding<Value>, @ViewBuilder content: () -> Content) { self.title = title; _selection = selection; self.content = content() }
    var body: some View {
        HStack { Text(title); Spacer(minLength: 8); Picker(title, selection: $selection) { content }.labelsHidden().pickerStyle(.menu) }.font(.subheadline)
    }
}
