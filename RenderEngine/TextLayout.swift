import UIKit
import ZMFCore

/// Lays text out once and draws it whole, or piece by piece when it is animated.
final class TextLayout {
    private let spec: TextSpec
    private let box: CGSize
    private let fill: NSLayoutManager, stroke: NSLayoutManager?
    private let storages: [NSTextStorage]
    private let container: NSTextContainer
    private let origin: CGPoint
    /// Glyph ranges of the animated pieces, spaces left out.
    private let pieces: [NSRange]

    init(_ t: TextSpec, box: CGSize) {
        spec = t; self.box = box
        let para = NSMutableParagraphStyle()
        para.alignment = switch t.alignment { case .left: .left; case .center: .center; case .right: .right }
        para.lineHeightMultiple = CGFloat(min(max(t.lineSpacing, 0.3), 5))
        let font = UIFont(name: t.fontName, size: t.size) ?? .systemFont(ofSize: t.size, weight: .bold)
        let base: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: para, .kern: t.tracking / 1000 * t.size]
        func make(_ extra: [NSAttributedString.Key: Any]) -> (NSTextStorage, NSLayoutManager, NSTextContainer) {
            let s = NSTextStorage(string: t.string, attributes: base.merging(extra) { $1 }), m = NSLayoutManager(), c = NSTextContainer(size: CGSize(width: box.width * 0.96, height: .greatestFiniteMagnitude))
            c.lineFragmentPadding = 0; m.addTextContainer(c); s.addLayoutManager(m); m.ensureLayout(for: c)
            return (s, m, c)
        }
        let f = make([.foregroundColor: UIColor(t.color)])
        fill = f.1; container = f.2
        var kept = [f.0]
        if t.strokeWidth > 0 {
            // Drawn underneath at double width, so the outline sits outside the letters.
            let o = make([.strokeColor: UIColor(t.strokeColor), .foregroundColor: UIColor(t.strokeColor), .strokeWidth: t.strokeWidth / t.size * 200])
            stroke = o.1; kept.append(o.0)
        } else { stroke = nil }
        storages = kept
        let used = fill.usedRect(for: container)
        origin = CGPoint(x: box.width * 0.02, y: (box.height - used.height) / 2 - used.minY)

        var found: [NSRange] = []
        if let a = t.animator {
            let s = t.string as NSString
            switch a.unit {
            case .line:
                fill.enumerateLineFragments(forGlyphRange: fill.glyphRange(for: container)) { _, u, _, g, _ in if u.width > 0 { found.append(g) } }
            case .word, .character:
                s.enumerateSubstrings(in: NSRange(location: 0, length: s.length), options: a.unit == .word ? .byWords : .byComposedCharacterSequences) { sub, r, whole, _ in
                    guard let sub, !sub.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    // Words keep the punctuation that touches them.
                    var r = r
                    if a.unit == .word {
                        while NSMaxRange(r) < s.length, let u = UnicodeScalar(s.character(at: NSMaxRange(r))), CharacterSet.punctuationCharacters.union(.symbols).contains(u) { r.length += 1 }
                        while r.location > 0, let u = UnicodeScalar(s.character(at: r.location - 1)), CharacterSet(charactersIn: "\"“‘'([{#@$").contains(u) { r.location -= 1; r.length += 1 }
                    }
                    _ = whole
                    found.append(r)
                }
                found = found.map { [fill] in fill.glyphRange(forCharacterRange: $0, actualCharacterRange: nil) }
            }
        }
        pieces = found
    }

    /// Nil when the text is not animated.
    func states(time: Double, length: Double) -> [TextAnimator.State]? {
        spec.animator.map { a in pieces.indices.map { a.state($0, of: pieces.count, time: time, length: length) } }
    }

    func draw(states: [TextAnimator.State]?, in c: CGContext) {
        let managers = [stroke, fill].compactMap { $0 }
        guard let states else {
            for m in managers { m.drawGlyphs(forGlyphRange: m.glyphRange(for: container), at: origin) }
            return
        }
        for m in managers {
            for (r, s) in zip(pieces, states) where s.opacity > 0.001 && s.scale > 0.001 {
                let b = m.boundingRect(forGlyphRange: r, in: container).offsetBy(dx: origin.x, dy: origin.y)
                c.saveGState()
                c.translateBy(x: b.midX + s.dx * spec.size, y: b.midY + s.dy * spec.size)
                c.rotate(by: s.rotation * .pi / 180); c.scaleBy(x: s.scale, y: s.scale)
                c.translateBy(x: -b.midX, y: -b.midY)
                c.setAlpha(min(1, s.opacity))
                m.drawGlyphs(forGlyphRange: r, at: origin)
                c.restoreGState()
            }
        }
    }
}
