# Feature status, version 0.1.0

**Nothing here has been run on a physical iPhone or iPad.** Tests run on Linux and in the iPhone 16 Pro simulator on GitHub.

**Test results for this version:** everything passes on build 14 (commit `124c794`): 112 engine tests, 26 rendering tests (every effect, every transition, every style, the ten-second sample) and six interface tests (the auto editor, the fan edit style, recreating a reference edit, a finished export, the 3D tools and every screen).

| Status | Meaning |
| --- | --- |
| Tested | An automated test checks that it works |
| Not device-tested | Written and compiled, but no test covers it or it needs real hardware |
| Experimental | Works, with results that vary |
| Partial | Some of what was asked for is missing; the row says what |
| Not implemented | Not in the app |

## Editing and compositing

| Feature | Status | Notes |
| --- | --- | --- |
| Projects: create, save, reopen, older versions, damaged files | Tested | |
| Undo and redo, history list, autosave, backups | Tested | At most one backup every five minutes. Restoring is not covered by a test |
| Crash recovery | Partial | The last autosave opens again. There is no separate recovery screen |
| Layers: video, image, audio, text, shape, solid, null, adjustment, nested composition, particles, camera, light, 3D model | Tested | |
| Split, trim, move, ripple delete, duplicate, reorder, parent, nest, snap, lock | Tested | Dragging in the timeline is not device-tested |
| Solo, shy, labels, align, relink, proxies | Not device-tested | Making and reading proxies is tested |
| 23 blend modes | Tested | 17 against their formulas, the rest only for a result |
| Track mattes, masks (rectangle, ellipse, drawn; add, subtract, intersect; feather) | Tested | |
| Keyframes: linear, Bezier, hold, elastic, bounce, exponential; copy, reverse, stretch, velocity | Tested | |
| Graph editor, saved curves, multi-select | Not device-tested | The maths behind it is tested |
| Motion paths | Partial | Editable paths and SVG import. No Bezier handles on the path itself; X and Y have separate curves |
| Expressions | Partial | A safe subset: arithmetic, `wiggle`, `loopIn`, `loopOut`, `ease`, `linear`, `clamp`, `random`, `noise`, `Math`, `time`, `value`, audio levels and other layers' properties. Not JavaScript, and not compatible with every After Effects expression |
| 3D layers, cameras, camera moves, lights, depth of field | Tested | Depth of field blurs whole layers |
| Cast shadows between layers | Not implemented | The drop shadow effect works |
| Extruded text, model import (USDZ, USD, OBJ, STL, PLY, Alembic) | Partial | Drawn with SceneKit as a layer of its own, so models don't cut through other layers. Only OBJ is tested |
| Text: fonts, stroke, spacing, 120 presets, animation by letter, word or line | Tested | A few animations are checked in pixels |
| Particles: 10 presets, gravity, wind, turbulence, trails | Tested | |
| Panels: collapsible, resizable, landscape layout, keyboard shortcuts | Partial | Panels can be shown, hidden and resized, but not freely rearranged |

## Effects

| Feature | Status | Notes |
| --- | --- | --- |
| 125 effects in 13 suites | Tested | Each one has to change a moving test picture on the GPU. Whether it looks good was not measured |
| 64 transitions in three levels (simple, advanced, 3D), 663 transition presets | Tested | Every kind has to leave both clips untouched outside its own time and look different from a cut in the middle. The presets are the 64 kinds in several directions, speeds and strengths |
| Transition browser by level, with moving previews | Tested | An interface test opens it, filters 3D and adds a cube between two clips. Still pictures if Reduce Motion is on; that part has no test |
| Velocity, shake and colour presets | Tested | 117, 126 and 126. **These are variations of 13, 14 and 42 recipes** |
| Optical-flow slow motion, vector motion blur | Experimental | Uses Apple's flow on a device and the app's own in the simulator. Fast or overlapping movement can tear |
| `.cube` LUTs | Tested | 3D tables only |
| ZMF Enhance: upscale 2×, denoise, sharpen, deblock | Tested | Conventional image processing, **not AI** |
| Face restoration, AI upscaling, depth from a picture | Not implemented | Needs a licensed local model |

Targets from the brief not reached: 500 effects (125), 1000 transition presets (663), 250 velocity, shake and colour presets each. [Every effect with its settings](Documentation/REGISTRY.md).

## Automatic editing

| Feature | Status | Notes |
| --- | --- | --- |
| Auto editor: 9 core and 23 exclusive styles | Tested | Every style builds an edit that renders. Styles follow the brief's descriptions; they were not compared with anyone's templates |
| Beat patterns: a repeating series of transitions counted from the drop, as in "Fan Edit Drop" and "Fan Edit Drop 3D" | Tested | Needs a clear beat to fit the music. Without music it uses the style's own tempo |
| Split screen on a beat, with the previous clip still running | Tested | |
| Learning a beat pattern from a reference video | Experimental | Finds patterns of 4 to 32 beats if the edit really repeats itself. Tried on one real edit and on generated ones |
| Controls: intensity, shake, glow, velocity, transitions, beats, blur, colour, length, aspect, seed, subject, quality | Tested | |
| Beats, tempo, drops | Tested | On generated music at 90 to 174 BPM, not on commercial songs |
| ZMF EditDNA: cuts, transitions, zoom, pan, shake, speed, colour, some effects, text, beats | Experimental | Accurate on generated videos. On the one real edit it was tried on, it found the cuts, zoom bursts, whips, spins, ink wipes and dissolves; it can't tell a split screen from a cut, and has no way yet to recognise most 3D transitions |
| EditDNA rebuild, side-by-side comparison, match score, `.zmfdna` file | Tested | The score comes from analysing the rebuilt video |
| Style Workshop, `.zmfstyle` | Tested | The editor screens are not device-tested |
| Assistant | Partial | A fixed command parser. It refuses what it doesn't understand. **It is not a language model.** On iOS 26 with Apple Intelligence, Apple's on-device model can reword a request into a known command |
| Follow face or subject, attach a layer to one | Not device-tested | The keyframe part is tested; detection uses Apple's Vision |
| Stabiliser, remove silence | Tested | |
| Captions, person cut-out | Not device-tested | On-device speech and segmentation |
| Green screen | Tested | The chroma key effect |
| Planar and multi-point tracking, rotoscoping, content removal | Not implemented | |

## Audio

| Feature | Status | Notes |
| --- | --- | --- |
| Mixing, trimming, volume keyframes, fades, ducking | Tested | |
| Equaliser, bass, reverb, pitch, compressor, gate, voice clean-up | Tested | Noise reduction is a rumble filter and gate, not spectral |
| Speed changes | Tested | Pitch changes with speed |
| Audio-reactive effects | Tested | Through the `audio` and `bass` expressions |
| Voiceover recording | Not device-tested | Needs a microphone |
| Vocal separation | Not implemented | Needs a licensed local model |

## Files, export and storage

| Feature | Status | Notes |
| --- | --- | --- |
| Import MP4, MOV, H.264, HEVC, PNG, JPEG, HEIC, WAV, MP3, AAC | Tested | H.264 MOV, PNG and WAV are tested; iOS decodes the others |
| Animated GIF | Tested | Converted to a clip. Transparent areas become black |
| Export 480p to 4K at 24 to 60 fps: H.264, HEVC, HEVC with alpha, ProRes, PNG frames, WAV, M4A | Tested | Small files are written and read back. 4K, 60 fps and ProRes are not device-tested |
| Render queue, progress, cancelling, Photos, Files, sharing | Not device-tested | |
| Long exports | Partial | Videos over ten seconds are rendered in five-second parts, so an interrupted export continues where it stopped (tested). iOS still allows only a short time in the background, so the app has to stay open to finish. Audio-only exports start again |
| HDR video | Partial | Converted to SDR |
| JSON animation, keyframe CSV, SVG paths, presets, styles, project packages | Tested | [Formats and limits](Documentation/EXCHANGE.md) |
| After Effects `.aep` and `.ffx` | Not implemented | No claim of support |
| Preview at 1/8 to full, four performance modes, heat and Low Power response, memory warnings | Not device-tested | Real-time playback speed has not been measured |

## GitHub

| Feature | Status | Notes |
| --- | --- | --- |
| Unsigned IPA: build, validation, checksum, artifact | Tested | Runs on every push |
| Installing the IPA with a sideloading tool | Not device-tested | Needs an iPhone and your Apple ID |
| Signed IPA workflow | Partial | The script is tested with a throwaway certificate. A real one needs your secrets |
| Release on a version tag | Not device-tested | No tag has been pushed yet |
| Claude workflow | Not device-tested | Needs a secret and the file on `main` |

## Compared with commercial software

- **After Effects:** no plug-ins, script engine, paint, rotobrush, shape-layer operators, 16-bit or linear-light colour management, planar tracking or project import. Expressions are a subset.
- **Commercial effect suites:** ZMF suites are independent and smaller. They have different settings and will not match those products' results.
- **Kayxe and similar styles:** style names and descriptions came from the brief. Nothing was copied, and results will differ.
- **Reference edits:** a finished video doesn't contain its project. EditDNA estimates settings that look similar; it can't recover hidden layers, exact values or plug-ins.

## Next

1. Test on a real iPhone 16 Pro: playback speed, heat, memory, gestures, microphone, Photos.
2. Shadows between 3D layers, Bezier motion paths.
3. More effects and transitions towards the targets.
4. A licensed Core ML model for upscaling or vocal separation, if one fits in memory.
