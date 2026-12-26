import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Optional help from Apple's on-device model on supported iOS 26 devices.
/// It only rewords a request; it never edits anything itself.
enum LocalLanguageModel {
    static var status: String {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "Ready"
            case .unavailable(.appleIntelligenceNotEnabled): return "Off. Turn on Apple Intelligence in Settings"
            case .unavailable(.modelNotReady): return "Still downloading. Built-in commands work"
            case .unavailable: return "Not supported on this device. Built-in commands work"
            }
        }
        #endif
        return "Needs iOS 26 with Apple Intelligence"
    }

    static func rephrase(_ text: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26, *), case .available = SystemLanguageModel.default.availability {
            let s = LanguageModelSession(instructions: """
            Rewrite the user's video-editing request as exactly one of these commands and output nothing else:
            add <effect> [to clip N]; remove <effect> [from clip N]; more <effect>; less <effect>; add motion blur; make the velocity smoother; add velocity [to clip N]; \
            add a <shake|flash|glow|zoom> on every <beat|drop>; add <crossfade|flash|zoom|whip|spin|glitch> transitions; delete clip N; slower [clip N]; faster [clip N]; \
            make the coloring like the reference; warmer; colder; brighter; darker; more contrast; more saturation; cinematic ending; music louder; music quieter.
            Effects: glow, shake, vignette, grain, sharpen, glitch, flare, flicker, blur, zoom blur, rgb, chromatic aberration, light leak.
            If none fits, output: none
            """)
            guard let r = try? await s.respond(to: text).content.trimmingCharacters(in: .whitespacesAndNewlines), r.lowercased() != "none", r.count < 120 else { return nil }
            return r
        }
        #endif
        return nil
    }
}
