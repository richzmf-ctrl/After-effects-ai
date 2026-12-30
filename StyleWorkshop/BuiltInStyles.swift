import Foundation

/// The styles of the automatic editor. Each is plain data: applying one, changing
/// it in the Style Workshop and exporting it all use the same `EditStyle` format.
/// Names ending in “-inspired” describe a genre; no third-party presets, project
/// files or footage were used to make them.
extension EditStyle {
    public static let core = "Core styles", exclusive = "ZMF exclusives"

    private static func style(_ name: String, _ category: String, _ notes: String, _ lengths: [Double], _ transitions: [TransitionKind: Double], length: Double = 0.35, _ build: (inout EditStyle) -> Void) -> EditStyle {
        var s = EditStyle(name: name, category: category, clipLengths: lengths, transitions: Dictionary(uniqueKeysWithValues: transitions.map { ($0.key.rawValue, $0.value) }))
        s.notes = notes; s.transitionLength = length
        build(&s)
        s.id = stableID(name)
        return s
    }
    /// Built-in styles keep the same id between launches.
    private static func stableID(_ name: String) -> UUID {
        var g = SplitMix(seed: name.unicodeScalars.reduce(5381) { ($0 &* 33) &+ UInt64($1.value) })
        let a = g.next(), b = g.next()
        return UUID(uuid: (UInt8(truncatingIfNeeded: a), UInt8(truncatingIfNeeded: a >> 8), UInt8(truncatingIfNeeded: a >> 16), UInt8(truncatingIfNeeded: a >> 24), UInt8(truncatingIfNeeded: a >> 32), UInt8(truncatingIfNeeded: a >> 40), UInt8(truncatingIfNeeded: a >> 48), UInt8(truncatingIfNeeded: a >> 56),
                           UInt8(truncatingIfNeeded: b), UInt8(truncatingIfNeeded: b >> 8), UInt8(truncatingIfNeeded: b >> 16), UInt8(truncatingIfNeeded: b >> 24), UInt8(truncatingIfNeeded: b >> 32), UInt8(truncatingIfNeeded: b >> 40), UInt8(truncatingIfNeeded: b >> 48), UInt8(truncatingIfNeeded: b >> 56)))
    }

    private static func zoom(_ a: Double, _ b: Double, _ c: SegmentCurve = .easyEase) -> MotionTemplate { MotionTemplate(scale: AnimatedValue(keyframes: [Keyframe(0, a, c), Keyframe(1, b, .hold)])) }
    private static func pan(_ x: Double, _ y: Double, _ c: SegmentCurve = .exponentialOut) -> MotionTemplate {
        MotionTemplate(x: AnimatedValue(keyframes: [Keyframe(0, x, c), Keyframe(1, 0, .hold)]), y: AnimatedValue(keyframes: [Keyframe(0, y, c), Keyframe(1, 0, .hold)]))
    }
    private static func roll(_ a: Double, _ b: Double, _ c: SegmentCurve = .easyEase) -> MotionTemplate { MotionTemplate(rotation: AnimatedValue(keyframes: [Keyframe(0, a, c), Keyframe(1, b, .hold)])) }
    private static func speeds(_ names: String...) -> [[Double]] { names.compactMap { n in PresetLibrary.velocity.first { $0.name == n }?.profile } }
    private static func fx(_ t: String, _ v: [String: Double] = [:], _ f: Double = 1) -> EffectHabit { EffectHabit(type: t, parameters: v, frequency: f) }
    private static func color(_ name: String) -> [EffectHabit] {
        (PresetLibrary.colorRecipes.first { $0.name == name }?.effects ?? []).map { EffectHabit(type: $0.type, parameters: $0.parameters.mapValues(\.base)) }
    }
    private static let grain = fx("filmGrain", ["amount": 0.05]), corners = fx("vignette", ["amount": 0.35])

    public static let builtIn: [EditStyle] = coreStyles + exclusiveStyles

    public static let coreStyles: [EditStyle] = [
        style("Molly-inspired", core, "Reverse zooms, ripples and warps that land on the beat, with smooth velocity.", [0.9, 0.6, 1.2, 0.6], [.reverseZoom: 0.4, .warpZoom: 0.3, .ripple: 0.2, .cut: 0.1]) {
            $0.speedProfiles = speeds("Rush then linger, early, strong", "Hold the moment, middle, strong", "Both ends, middle, strong"); $0.motions = [zoom(1.35, 1, .exponentialOut), zoom(1, 1.18), zoom(1.25, 1.02, .exponentialOut)]
            $0.beatHits = [BeatHit(.zoom, 0.9), BeatHit(.shake, 0.9, every: 2), BeatHit(.ripple, 0.6, every: 4, decay: 0.6)]
            $0.shutterAngle = 200; $0.interpolation = .opticalFlow; $0.look = color("Crisp") + [fx("glow", ["intensity": 0.35])]; $0.edges = [fx("gaussianBlur", ["radius": 10])]
        },
        style("Jay-inspired", core, "Rapid velocity, whips, hard hits, flashes and dust.", [0.45, 0.3, 0.6, 0.3, 0.9], [.whip: 0.35, .impactSlide: 0.2, .flash: 0.2, .zoom: 0.15, .cut: 0.1], length: 0.22) {
            $0.speedProfiles = speeds("Hit, early, extreme", "Double hit, middle, extreme", "Rush then linger, early, extreme"); $0.motions = [zoom(1.45, 1.05, .exponentialOut), pan(0.12, 0), pan(-0.12, 0), zoom(1, 1.3, .velocitySnap)]
            $0.rampsEachBeat = true
            $0.beatHits = [BeatHit(.zoom, 1.5, decay: 0.22), BeatHit(.shake, 1.8, decay: 0.3), BeatHit(.flash, 0.8, every: 2, decay: 0.18), BeatHit(.rgb, 0.8, every: 4, decay: 0.25)]
            $0.shutterAngle = 300; $0.interpolation = .blend; $0.look = color("Blockbuster") + [fx("sharpen", ["amount": 0.7])]; $0.overlays = [Overlay("Dust", 0.9), Overlay("Embers", 0.4)]; $0.edges = [fx("directionalBlur", ["length": 60])]
        },
        style("Zoom", core, "Slow-to-fast zooms centred on the face or subject.", [1.2, 0.8, 1.6], [.zoom: 0.55, .warpZoom: 0.2, .cut: 0.25], length: 0.3) {
            $0.speedProfiles = speeds("Linger then rush, late, strong", "Climb, middle, strong"); $0.motions = [zoom(1, 1.5, .exponentialIn), zoom(1.05, 1.4, .velocitySnap), zoom(1.5, 1.05, .exponentialOut)]
            $0.beatHits = [BeatHit(.zoom, 0.8)]; $0.shutterAngle = 270; $0.interpolation = .blend; $0.framing = Framing(zoomsToSubject: true); $0.look = color("Crisp"); $0.edges = [fx("zoomBlur", ["amount": 0.12])]
        },
        style("Slide", core, "Horizontal and vertical slides, impact stops and pullbacks with blurred edges.", [0.8, 0.8, 1.1, 0.6], [.slide: 0.35, .impactSlide: 0.35, .pullback: 0.2, .cut: 0.1], length: 0.32) {
            $0.speedProfiles = speeds("Rush then linger, early, strong", "Both ends, middle, gentle"); $0.motions = [pan(0.14, 0), pan(0, 0.12), pan(-0.14, 0), pan(0, -0.12), zoom(1.25, 1, .exponentialOut)]
            $0.beatHits = [BeatHit(.slideX, 1, every: 2, alternate: true), BeatHit(.slideY, 0.8, every: 4, alternate: true), BeatHit(.shake, 0.8, every: 2)]; 
            $0.shutterAngle = 270; $0.interpolation = .blend; $0.edges = [fx("directionalBlur", ["length": 90])]; $0.look = color("Crisp")
        },
        style("Reverse", core, "Forward and backward footage in turn, with push and pull.", [0.9, 0.9, 1.3], [.reverseZoom: 0.35, .pullback: 0.3, .cut: 0.35]) {
            $0.speedProfiles = speeds("Hit, middle, strong", "Hold the moment, middle, strong"); $0.alternatesDirection = true; $0.reverseShare = 0.5; $0.boomerang = true; $0.motions = [zoom(1, 1.22), zoom(1.22, 1)]
            $0.beatHits = [BeatHit(.zoom, 1, alternate: true), BeatHit(.zoomBlur, 0.6, every: 2)]; $0.shutterAngle = 180; $0.interpolation = .opticalFlow; $0.look = color("Silver Blue"); $0.edges = [corners]
        },
        style("Null Slide", core, "Clips parented to a null object that flicks and slides on the beat.", [0.7, 0.7, 0.7, 1.4], [.cut: 0.5, .slide: 0.25, .impactSlide: 0.25], length: 0.25) {
            $0.speedProfiles = speeds("Rush then linger, early, strong"); $0.beatHits = [BeatHit(.slideX, 1.5, alternate: true), BeatHit(.slideY, 1.1, every: 2, alternate: true), BeatHit(.rotate, 0.8, every: 2, alternate: true), BeatHit(.shake, 1.2, every: 2)]
            $0.shutterAngle = 270; $0.interpolation = .blend; $0.look = [fx("filmStock", ["profile": 4, "amount": 0.7]), fx("rgbDisplacement", ["amount": 10])]; $0.edges = [corners]
        },
        style("Smooth", core, "Optical-flow slow motion, long eased zooms and cinematic colour.", [2.2, 1.8, 2.6], [.crossfade: 0.35, .warpZoom: 0.15, .blurThrough: 0.2, .cut: 0.3], length: 0.6) {
            $0.averageSpeed = 0.45; $0.speedProfiles = speeds("Wide hit, middle, gentle", "Rush then linger, early, gentle"); $0.motions = [zoom(1, 1.14), zoom(1.14, 1)]; $0.shutterAngle = 180; $0.interpolation = .opticalFlow
            $0.framing = Framing(zoomsToSubject: true); $0.look = color("Blockbuster") + [grain]; $0.edges = [corners]; $0.fadeOut = 1
        },
        style("Soft", core, "Gentle velocity, glow, small zooms and soft transitions.", [1.8, 1.4, 2.2], [.crossfade: 0.5, .lensBlur: 0.2, .lightLeak: 0.1, .cut: 0.2], length: 0.55) {
            $0.averageSpeed = 0.7; $0.speedProfiles = speeds("Rush then linger, early, gentle", "Hold the moment, middle, gentle"); $0.motions = [zoom(1, 1.08), zoom(1.08, 1)]; $0.beatHits = [BeatHit(.glow, 0.7, every: 4, decay: 0.8)]
            $0.interpolation = .opticalFlow; $0.shutterAngle = 120; $0.look = color("Cotton Candy") + [fx("deepBloom", ["intensity": 0.55, "threshold": 0.55, "radius": 220])]; $0.overlays = [Overlay("Dust", 0.5)]; $0.edges = [fx("gaussianBlur", ["radius": 14])]; $0.fadeOut = 1
        },
        style("Teddy-inspired", core, "Smooth slow motion with zooms, skew and soft shakes.", [1.5, 1.2, 1.9], [.skewSlide: 0.25, .zoom: 0.25, .crossfade: 0.2, .cut: 0.3], length: 0.45) {
            $0.averageSpeed = 0.6; $0.speedProfiles = speeds("Rush then linger, early, strong", "Hold the moment, middle, gentle"); $0.motions = [zoom(1.02, 1.2), zoom(1.22, 1.02), roll(-2, 2)]; $0.skew = 7
            $0.beatHits = [BeatHit(.skew, 1, every: 2, decay: 0.5, alternate: true), BeatHit(.shake, 0.45, every: 2, decay: 0.5)]; $0.shutterAngle = 180; $0.interpolation = .opticalFlow; $0.look = color("Honey") + [fx("glow", ["intensity": 0.4])]; $0.edges = [corners]
        },
    ]

    /// Sixteen beats of bursts, reveals and whips, with a split screen in the fifth and sixth.
    public static let dropPattern = Phrase(beats: 16, intro: 0.34, pickup: 6, tempo: 125, steps: [
        .init(0, .zoomBurst, length: 0.65, flash: 0.2), .init(0.9, .liquid, angle: 180, length: 0.9), .init(2, .whip, angle: 90, length: 0.65), .init(3.5, .spin, length: 0.65),
        .init(4, .cut, flash: 0.25, bars: 0.07, split: 0.46, wash: 0.55), .init(6, .zoomBurst, length: 0.65, flash: 0.1), .init(6.75, .crossfade, length: 0.35),
        .init(8, .zoomBurst, length: 0.65, flash: 0.25), .init(8.75, .crossfade, length: 0.25), .init(9, .crossfade, length: 0.25), .init(9.3, .cut),
        .init(10, .zoomBurst, length: 0.65, flash: 0.1), .init(12, .zoomBurst, length: 0.65, flash: 0.1), .init(14, .lensWhip, angle: 180, length: 0.65), .init(14.7, .crossfade, length: 0.35, bars: 0.07),
    ])
    /// The same accents with turns through space.
    public static let spacePattern = Phrase(beats: 16, intro: 0.3, pickup: 4, tempo: 125, steps: [
        .init(0, .shatter, length: 1, flash: 0.3), .init(1.5, .cube, length: 0.9), .init(3, .room, angle: 90, length: 0.9),
        .init(4, .cut, flash: 0.2, bars: 0.07, split: 0.46, wash: 0.5), .init(6, .tunnel, length: 1), .init(7, .carousel, angle: 180, length: 0.9),
        .init(8, .flyThrough, length: 1, flash: 0.35), .init(9.5, .stripTurn, angle: 90, length: 0.9), .init(11, .pageTurn, angle: 180, length: 0.9),
        .init(12, .doors, length: 0.9, flash: 0.15), .init(13.25, .tileFlip, length: 0.9), .init(14.5, .cardSwap, length: 0.9),
    ])

    public static let exclusiveStyles: [EditStyle] = [
        style("Fan Edit Drop", exclusive, "A calm opening, then the beat drops: light bursts, ink reveals, whips, spins and a split screen on a fixed 16-beat pattern.", [2.4, 1.2, 1.1, 1.3, 0.6], [.cut: 1], length: 0.3) {
            $0.phrase = dropPattern; $0.motions = [zoom(1, 1.06, .linear), zoom(1.07, 1, .linear), pan(0.02, 0, .linear)]
            $0.look = [fx("colorGrade", ["exposure": -0.3, "contrast": 0.1, "saturation": -0.12, "temperature": 0.08, "blacks": 0.15]), grain]; $0.overlays = [Overlay("Dust", 0.6)]; $0.edges = [corners]
            $0.letterbox = 0.02; $0.shutterAngle = 150; $0.frameRate = 24; $0.width = 1800; $0.height = 1080; $0.fadeIn = 0.5; $0.fadeOut = 1.2; $0.defaultDuration = 24
        },
        style("Fan Edit Drop 3D", exclusive, "The same beat pattern with 3D turns: shattering glass, cubes, rooms, doors and flying tiles.", [2, 1.2, 1.4], [.cut: 1], length: 0.4) {
            $0.phrase = spacePattern; $0.motions = [zoom(1, 1.08, .linear), zoom(1.08, 1, .linear)]
            $0.look = color("Crisp") + [fx("colorGrade", ["exposure": -0.12, "contrast": 0.08])]; $0.overlays = [Overlay("Dust", 0.4)]; $0.edges = [corners]
            $0.shutterAngle = 150; $0.fadeIn = 0.4; $0.fadeOut = 1; $0.defaultDuration = 22
        },
        style("Cinematic Character", exclusive, "Slow, weighty portraits with film colour and bars.", [2.4, 1.6, 2.8], [.crossfade: 0.3, .dipToBlack: 0.15, .cut: 0.55], length: 0.6) {
            $0.averageSpeed = 0.6; $0.motions = [zoom(1, 1.12), zoom(1.12, 1)]; $0.framing = Framing(zoomsToSubject: true); $0.interpolation = .opticalFlow; $0.shutterAngle = 180; $0.letterbox = 0.09
            $0.look = color("Blockbuster") + [fx("halation"), grain]; $0.overlays = [Overlay("Dust", 0.5)]; $0.edges = [corners]; $0.beatHits = [BeatHit(.zoom, 0.4, every: 4, decay: 0.6)]; $0.fadeIn = 0.8; $0.fadeOut = 1.5
        },
        style("Superhero (Marvel-inspired)", exclusive, "Hero slow motion that snaps into action, with impacts and flares.", [1.4, 0.7, 0.5, 1.8], [.zoom: 0.25, .impactSlide: 0.2, .flash: 0.2, .warpZoom: 0.15, .cut: 0.2], length: 0.28) {
            $0.speedProfiles = speeds("Rush then linger, middle, extreme", "Hit, late, extreme", "Hold the moment, middle, extreme"); $0.motions = [zoom(1, 1.2), zoom(1.4, 1.05, .exponentialOut)]; $0.beatHits = [BeatHit(.zoom, 1), BeatHit(.shake, 1.4, every: 2), BeatHit(.flash, 0.6, every: 4)]
            $0.look = color("Hero Red") + [fx("anamorphicFlare", ["intensity": 0.9])]; $0.overlays = [Overlay("Sparks", 0.5), Overlay("Embers", 0.6)]; $0.shutterAngle = 220; $0.interpolation = .opticalFlow; $0.edges = [corners]; $0.framing = Framing(zoomsToSubject: true)
        },
        style("Villain", exclusive, "Cold green shadows, slow menace, sudden glitches.", [1.8, 1.2, 0.5, 0.4], [.glitch: 0.3, .dipToBlack: 0.2, .tear: 0.2, .cut: 0.3], length: 0.3) {
            $0.averageSpeed = 0.7; $0.speedProfiles = speeds("Hold the moment, middle, extreme"); $0.motions = [zoom(1, 1.18), roll(-3, 0)]; $0.beatHits = [BeatHit(.glitch, 0.8, every: 4, decay: 0.25), BeatHit(.shake, 1, every: 2), BeatHit(.rgb, 0.7, every: 2)]
            $0.look = color("Villain Green") + [grain]; $0.overlays = [Overlay("Smoke", 0.6)]; $0.edges = [fx("vignette", ["amount": 0.6])]; $0.interpolation = .opticalFlow; $0.shutterAngle = 180; $0.fadeOut = 1
        },
        style("Hero Origin", exclusive, "Starts quiet and grows: long shots, light beams, rising zooms.", [2.8, 2.2, 1.6, 1, 0.7], [.crossfade: 0.3, .bloom: 0.25, .lightLeak: 0.15, .cut: 0.3], length: 0.5) {
            $0.averageSpeed = 0.7; $0.speedProfiles = speeds("Climb, middle, strong"); $0.motions = [zoom(1, 1.2, .easeIn), pan(0, 0.08, .easyEase)]; $0.beatHits = [BeatHit(.glow, 0.9, every: 4, decay: 0.7), BeatHit(.zoom, 0.6, every: 2)]
            $0.look = color("Golden Hour") + [fx("volumetricBeams", ["intensity": 0.45])]; $0.overlays = [Overlay("Dust", 0.8)]; $0.interpolation = .opticalFlow; $0.shutterAngle = 180; $0.edges = [corners]; $0.fadeIn = 1.2; $0.letterbox = 0.08
        },
        style("Minecraft SMP", exclusive, "Bright, snappy gameplay cuts with blocky hits.", [0.8, 0.5, 1.1, 0.5], [.pixelate: 0.25, .zoom: 0.25, .gridWipe: 0.15, .whip: 0.15, .cut: 0.2], length: 0.25) {
            $0.speedProfiles = speeds("Rush then linger, early, strong"); $0.motions = [zoom(1.2, 1, .exponentialOut), zoom(1, 1.15)]; $0.beatHits = [BeatHit(.zoom, 1.1), BeatHit(.shake, 0.9, every: 2), BeatHit(.flash, 0.4, every: 4)]
            $0.look = color("Blockworld"); $0.shutterAngle = 180; $0.interpolation = .blend; $0.edges = [corners]; $0.width = 1920; $0.height = 1080
        },
        style("Dark Fantasy", exclusive, "Purple shadows, embers and slow dread.", [2, 1.5, 2.4], [.burnAway: 0.25, .dipToBlack: 0.2, .crossfade: 0.25, .cut: 0.3], length: 0.6) {
            $0.averageSpeed = 0.65; $0.motions = [zoom(1, 1.15), roll(-1.5, 1.5)]; $0.beatHits = [BeatHit(.shake, 0.8, every: 4, decay: 0.6), BeatHit(.glow, 0.6, every: 4, decay: 0.8)]; $0.look = color("Dark Realm") + [grain]; $0.overlays = [Overlay("Embers", 0.9), Overlay("Smoke", 0.4)]
            $0.interpolation = .opticalFlow; $0.shutterAngle = 180; $0.edges = [fx("vignette", ["amount": 0.6])]; $0.fadeIn = 0.8; $0.fadeOut = 1.5
        },
        style("Romantic Character", exclusive, "Rose light, soft bloom and lingering looks.", [2.4, 2, 2.8], [.crossfade: 0.55, .lightLeak: 0.25, .lensBlur: 0.1, .cut: 0.1], length: 0.8) {
            $0.averageSpeed = 0.5; $0.motions = [zoom(1, 1.1), zoom(1.1, 1)]; $0.framing = Framing(zoomsToSubject: true); $0.look = color("Rose") + [fx("deepBloom", ["intensity": 0.6, "threshold": 0.55, "tintR": 1.2, "tintG": 0.9, "tintB": 1])]; $0.overlays = [Overlay("Dust", 0.7)]
            $0.interpolation = .opticalFlow; $0.shutterAngle = 120; $0.edges = [fx("gaussianBlur", ["radius": 16])]; $0.beatHits = [BeatHit(.glow, 0.5, every: 4, decay: 1)]; $0.fadeIn = 1; $0.fadeOut = 2
        },
        style("Sad Character", exclusive, "Rain, faded blue and very long shots.", [3.2, 2.6, 3.8], [.crossfade: 0.6, .dipToBlack: 0.25, .cut: 0.15], length: 1) {
            $0.averageSpeed = 0.45; $0.motions = [zoom(1, 1.07), pan(0.02, 0, .linear)]; $0.look = color("Moonlight") + color("Faded"); $0.overlays = [Overlay("Rain", 0.5)]; $0.interpolation = .opticalFlow; $0.edges = [corners]; $0.fadeIn = 1.5; $0.fadeOut = 2.5; $0.beatSync = 0.5
        },
        style("Reality Romance (Love Island-inspired)", exclusive, "Sunny slow motion, glossy light and playful swipes.", [1.4, 1, 1.8], [.whip: 0.25, .lightLeak: 0.25, .slide: 0.2, .crossfade: 0.15, .cut: 0.15], length: 0.35) {
            $0.averageSpeed = 0.7; $0.speedProfiles = speeds("Rush then linger, early, strong"); $0.motions = [zoom(1.12, 1), zoom(1, 1.12)]; $0.look = color("Summer") + [fx("skinTone", ["brightness": 0.25, "even": 0.4, "warmth": 0.2]), fx("glow", ["intensity": 0.4])]
            $0.beatHits = [BeatHit(.zoom, 0.6, every: 2), BeatHit(.flash, 0.3, every: 4)]; $0.interpolation = .opticalFlow; $0.shutterAngle = 180; $0.edges = [fx("gaussianBlur", ["radius": 8])]
        },
        style("Celebrity Fan", exclusive, "Camera flashes, sharp zooms and star glints.", [0.7, 0.5, 1, 0.5], [.flash: 0.4, .zoom: 0.25, .bulgePop: 0.15, .cut: 0.2], length: 0.22) {
            $0.speedProfiles = speeds("Hold the moment, middle, strong", "Hit, early, strong"); $0.motions = [zoom(1.3, 1, .exponentialOut), zoom(1, 1.2, .velocitySnap)]; $0.framing = Framing(zoomsToSubject: true); $0.beatHits = [BeatHit(.zoom, 1), BeatHit(.flash, 0.8, every: 2, decay: 0.2)]
            $0.look = color("Crisp") + [fx("starGlow", ["intensity": 0.6]), fx("skinTone", ["brightness": 0.2])]; $0.shutterAngle = 200; $0.interpolation = .blend; $0.edges = [corners]
        },
        style("Christmas", exclusive, "Falling snow, warm glow and gentle movement.", [1.8, 1.4, 2.2], [.crossfade: 0.4, .bloom: 0.2, .irisWipe: 0.1, .lightLeak: 0.1, .cut: 0.2], length: 0.5) {
            $0.averageSpeed = 0.75; $0.motions = [zoom(1, 1.1), zoom(1.1, 1)]; $0.look = color("Christmas") + [fx("deepBloom", ["intensity": 0.7, "threshold": 0.5, "tintR": 1.2, "tintB": 0.75])]; $0.overlays = [Overlay("Snow", 0.9)]
            $0.beatHits = [BeatHit(.glow, 0.7, every: 2, decay: 0.6)]; $0.interpolation = .opticalFlow; $0.shutterAngle = 120; $0.edges = [corners]; $0.fadeOut = 1.5
        },
        style("Summer Aesthetic", exclusive, "Light leaks, film warmth and easy pacing.", [1.2, 1, 1.5], [.lightLeak: 0.35, .slide: 0.2, .crossfade: 0.2, .cut: 0.25], length: 0.4) {
            $0.motions = [zoom(1.1, 1), pan(0.05, 0, .easeOut)]; $0.look = color("Beach") + color("Portrait Film") + [grain]; $0.beatHits = [BeatHit(.zoom, 0.5, every: 2)]; $0.edges = [corners]; $0.shutterAngle = 120; $0.interpolation = .blend
        },
        style("TikTok Velocity", exclusive, "Speed ramps on every beat with shake, blur and glow.", [0.8, 0.6, 1, 0.6], [.zoom: 0.35, .warpZoom: 0.2, .whip: 0.2, .cut: 0.25], length: 0.24) {
            $0.speedProfiles = speeds("Both ends, middle, extreme", "Hit, early, extreme", "Hold the moment, middle, extreme"); $0.motions = [zoom(1.3, 1, .exponentialOut), zoom(1, 1.3, .exponentialIn)]; $0.rampsEachBeat = true; $0.beatHits = [BeatHit(.zoom, 1.2), BeatHit(.shake, 1.2), BeatHit(.rgb, 0.5, every: 2)]
            $0.look = color("Crisp") + [fx("glow", ["intensity": 0.4])]; $0.shutterAngle = 300; $0.interpolation = .opticalFlow; $0.edges = [fx("zoomBlur", ["amount": 0.1])]; $0.framing = Framing(zoomsToSubject: true)
        },
        style("Instagram Cinematic Reel", exclusive, "Clean slow motion, matte colour and calm cuts.", [1.6, 1.2, 2], [.crossfade: 0.25, .slide: 0.15, .cut: 0.6], length: 0.45) {
            $0.averageSpeed = 0.7; $0.motions = [zoom(1, 1.08), pan(0.04, 0, .easyEase), zoom(1.08, 1)]; $0.look = color("Matte") + color("Portrait Film") + [grain]; $0.edges = [corners]; $0.interpolation = .opticalFlow; $0.shutterAngle = 180; $0.beatHits = [BeatHit(.zoom, 0.3, every: 4, decay: 0.5)]; $0.fadeOut = 0.8
        },
        style("YouTube Trailer", exclusive, "Widescreen build-up with booms, dips to black and bars.", [2.4, 1.4, 0.8, 0.5, 0.4], [.dipToBlack: 0.3, .flash: 0.2, .zoom: 0.2, .cut: 0.3], length: 0.4) {
            $0.speedProfiles = speeds("Hold the moment, middle, strong", "Climb, late, strong"); $0.motions = [zoom(1, 1.12), zoom(1.2, 1, .exponentialOut)]; $0.beatHits = [BeatHit(.shake, 1.2, every: 4, decay: 0.5), BeatHit(.zoom, 0.8, every: 2)]; $0.look = color("Blockbuster") + [grain]
            $0.letterbox = 0.11; $0.width = 1920; $0.height = 1080; $0.shutterAngle = 180; $0.interpolation = .opticalFlow; $0.edges = [corners]; $0.fadeIn = 1; $0.fadeOut = 1.5; $0.defaultDuration = 30
        },
        style("Horror", exclusive, "Static, signal loss, long silences and sudden jolts.", [2.6, 0.3, 1.8, 0.25, 2.2], [.tracking: 0.3, .dipToBlack: 0.25, .glitch: 0.2, .cut: 0.25], length: 0.35) {
            $0.averageSpeed = 0.75; $0.reverseShare = 0.2; $0.motions = [zoom(1, 1.12, .linear), roll(-4, -1, .linear)]; $0.beatHits = [BeatHit(.shake, 1.6, every: 4, decay: 0.4), BeatHit(.glitch, 1, every: 8, decay: 0.2)]; $0.look = color("Horror") + [fx("vhs", ["amount": 0.5]), grain]
            $0.edges = [fx("vignette", ["amount": 0.75])]; $0.overlays = [Overlay("Smoke", 0.4)]; $0.beatSync = 0.6; $0.fadeIn = 1; $0.fadeOut = 0.4
        },
        style("Dreamy", exclusive, "Lavender haze, prism edges and floating movement.", [2, 1.6, 2.4], [.melt: 0.2, .lensBlur: 0.25, .crossfade: 0.35, .cut: 0.2], length: 0.8) {
            $0.averageSpeed = 0.55; $0.motions = [zoom(1.02, 1.12), roll(-1.2, 1.2)]; $0.look = color("Lavender Haze") + [fx("deepBloom", ["intensity": 0.8, "threshold": 0.45, "radius": 300])]; $0.edges = [fx("prism", ["amount": 0.05, "clear": 0.2]), fx("gaussianBlur", ["radius": 10])]
            $0.overlays = [Overlay("Magic", 0.4), Overlay("Dust", 0.7)]; $0.beatHits = [BeatHit(.glow, 0.6, every: 4, decay: 1)]; $0.interpolation = .opticalFlow; $0.shutterAngle = 120; $0.fadeIn = 1; $0.fadeOut = 1.5
        },
        style("Friendship", exclusive, "Bright, bouncy and warm.", [1.1, 0.8, 1.4, 0.8], [.slide: 0.25, .irisWipe: 0.1, .zoom: 0.2, .crossfade: 0.2, .cut: 0.25], length: 0.35) {
            $0.motions = [zoom(1.12, 1, .overshoot), pan(0.06, 0, .overshoot), roll(-3, 0, .overshoot)]; $0.beatHits = [BeatHit(.zoom, 0.7), BeatHit(.rotate, 0.5, every: 2, alternate: true)]; $0.look = color("Summer"); $0.overlays = [Overlay("Confetti", 0.35)]; $0.edges = [corners]; $0.shutterAngle = 120; $0.interpolation = .blend
        },
        style("Nostalgia", exclusive, "Super 8 colour, dust and gate weave.", [1.6, 1.3, 2.1], [.filmBurn: 0.35, .crossfade: 0.25, .flash: 0.1, .cut: 0.3], length: 0.5) {
            $0.averageSpeed = 0.85; $0.motions = [zoom(1, 1.06), zoom(1.06, 1)]; $0.look = color("Seventies") + [fx("filmGrain", ["amount": 0.13, "size": 2.2]), fx("gateWeave"), fx("filmDust", ["amount": 0.3]), fx("flicker", ["amount": 0.08])]; $0.edges = [fx("vignette", ["amount": 0.5])]; $0.fadeOut = 1.2; $0.beatSync = 0.7
        },
        style("Fandom", exclusive, "Fast, glossy and packed: something new on every beat.", [0.5, 0.5, 0.9, 0.4], [.swirl: 0.15, .rgbBurst: 0.15, .stretch: 0.15, .zoom: 0.2, .impactSlide: 0.2, .cut: 0.15], length: 0.24) {
            $0.speedProfiles = speeds("Double hit, middle, strong", "Rush then linger, early, extreme"); $0.motions = [zoom(1.35, 1, .exponentialOut), roll(5, 0, .exponentialOut), pan(-0.1, 0)]; $0.beatHits = [BeatHit(.zoom, 1), BeatHit(.shake, 1), BeatHit(.rgb, 0.7, every: 2), BeatHit(.glow, 0.6, every: 2)]
            $0.look = color("Neon") + [fx("glow", ["intensity": 0.45])]; $0.overlays = [Overlay("Magic", 0.35)]; $0.shutterAngle = 220; $0.interpolation = .blend; $0.edges = [corners]; $0.framing = Framing(zoomsToSubject: true)
        },
        style("Transition Challenge", exclusive, "A different transition at every cut.", [1, 0.8], Dictionary(uniqueKeysWithValues: TransitionKind.allCases.filter { ![.cut, .crossfade, .dipToBlack].contains($0) }.map { ($0, 1.0) }), length: 0.4) {
            $0.speedProfiles = speeds("Both ends, middle, strong"); $0.motions = [zoom(1, 1.08)]; $0.look = color("Crisp"); $0.beatHits = [BeatHit(.zoom, 0.5, every: 2)]; $0.shutterAngle = 180; $0.interpolation = .blend; $0.edges = [corners]
        },
    ]
}
