# Feature status, version 0.1.0

- **Implemented and tested**: covered by automated tests that pass on Linux or in the iPhone simulator.
- **Implemented but not device-tested**: written and compiled; no automated test covers it, or it needs real hardware.
- **Experimental**: works, but accuracy or availability varies.
- **Planned**: not in the app, or shown there as unavailable.
- **Blocked**: cannot be finished without something outside this repository.

Nothing has been run on a physical iPhone or iPad yet. Analysis accuracy was tested on generated videos with known answers, not on a collection of real fan edits.

## Implemented and tested

| Feature | Checked by |
| --- | --- |
| Project create, save, reopen, migration, missing-media detection | Engine and session tests |
| Undo and redo; a drag is one step | Engine and session tests |
| Split, trim, move, ripple delete, duplicate, reorder, parent, nest, snap | Engine tests |
| Keyframes, Bezier, hold and overshoot curves, curve fitting, velocity presets | Engine tests |
| Transitions: crossfade, flash, dip to black, zoom, whip, spin, glitch | Engine tests |
| Cut detection, zoom and pan estimation, tempo and beats | Engine tests, and from encoded video in the simulator |
| Automatic clip matching and 1:1 reconstruction into editable layers | Engine and simulator tests |
| Measured match score | Engine and simulator tests |
| Metal compositor: placement, opacity, mattes, multiply blend, motion blur | Pixel tests |
| All 27 built-in effects render and change the image | Pixel tests. Looks were not compared with any reference design |
| 1080p export: H.264 MP4 with sound. The file was read back and had the right size, length, cuts and tempo | Simulator test |
| HEVC, HEVC with alpha and PNG sequence export write files | Simulator test. Picture content was not checked |
| Exact-frame decoding when scrubbing in any order | Simulator test |
| Reference workflow screens, steps 1 to 7 | UI test |
| Create a project, add a shape and an effect, set a keyframe, export to a finished MP4 | UI test |
| Style files, style planning from a description, hybrid styles | Engine tests |
| Assistant commands (built-in parser) | Engine tests |
| Audio mixing, fades, ducking, voice clean-up | Engine tests |
| Signing script | Self-test with a throwaway certificate |

## Implemented but not device-tested

- Voiceover recording (needs a microphone)
- Import from Photos and Files, download from a link, saving to Photos, sharing
- Live playback speed and audio sync, thermal and Low Power behaviour
- Exporting while the app is in the background: iOS allows only a short time
- 4K, 60 and 120 fps, HDR sources (converted to SDR), ProRes, WAV and M4A export
- Timeline gestures, graph handles, masks, colour panel, asset relinking, compositions
- iPad layout. The landscape iPhone layout was only looked at once, and its side panel is cramped
- Haptics

## Experimental

- **MotionFlow** optical-flow slow motion. Unavailable in the simulator, where the app falls back to frame blending, so it has never been seen working.
- Speed-ramp and effect detection. Shown with confidence values.
- On-screen text detection.
- Rewording commands with Apple's on-device model (iOS 26 with Apple Intelligence).

## Known limits

- Glow and blur on videos and images stop at the edge of the picture. Text and shapes have room to spread.

## Planned

| Feature | Version |
| --- | --- |
| Downloadable Core ML models, morphing, energy strokes | 0.2.0 |
| Object and planar tracking, subject masking, depth, AI upscaling | 0.3.0 |
| 3D workspace, cameras, lights, particles | 0.4.0 |
| Captions, speech-to-text, text-to-speech, voice section tools | 0.5.0 |

## Blocked

- **Signed IPA.** Needs your Apple certificate and provisioning profile. The workflow is ready: see [docs/SIGNING.md](docs/SIGNING.md).
- **Device testing.** Needs a signed build on a physical iPhone.
- **Recovering original project settings** from a flattened video is not possible. The app estimates settings that reproduce what is visible.
