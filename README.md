# ZMF Motion Studio AI

A native iPhone and iPad motion editor. Its main job is to take a finished edit you like, measure how it was made, and rebuild it as an editable timeline using your own footage.

Version 0.1.0 · iOS/iPadOS 17 or later · Swift, SwiftUI, Metal, AVFoundation, Vision · no third-party code, accounts, cloud or watermark.

What works, what is unproven and what is missing is listed in [FEATURE_STATUS.md](FEATURE_STATUS.md).

## How recreating an edit works

1. Import a reference video from Photos, Files or a direct https link.
2. **Analyze.** Every frame is read on the device: cuts, transitions, camera movement, speed ramps, colour, some effects, on-screen text, tempo, beats and drops.
3. Review the blueprint, including confidence values and what cannot be recovered.
4. Import your footage.
5. **Match** clips to shots automatically, or pick them yourself.
6. **Build.** The result is ordinary layers, keyframes, curves and effects.
7. **Compare** side by side or as a difference map, and measure the match. The score comes from rendering your edit and running the same analyser on it.

A flattened video does not contain its original project. The app estimates settings that reproduce what is visible; it does not claim to recover the originals.

## Build

You need a Mac with Xcode 26 (the project also targets iOS 17).

```sh
./Scripts/bootstrap.sh       # generates ZMFAfterFXStudio.xcodeproj with XcodeGen
open ZMFAfterFXStudio.xcodeproj
```

| Script | Does |
| --- | --- |
| `Scripts/build.sh` | Builds the app and tests for the simulator |
| `Scripts/test.sh core` | Engine tests. Also runs on Linux: `swift test --package-path Packages/ZMFCore` |
| `Scripts/test.sh unit` / `ui` | Rendering, media, export and session tests / UI tests |
| `Scripts/archive.sh` | Signed archive |
| `Scripts/export-ipa.sh` | Signed IPA from the archive |
| `Scripts/sign-ipa.sh` | Signs a device build with a certificate and profile. Used by the **Signed IPA** workflow |
| `Scripts/build-unsigned-ipa.sh` | Device build with no signature, for signing elsewhere |

Signing steps are in [Documentation/SIGNING.md](Documentation/SIGNING.md).

## Layout

- `Packages/ZMFCore`: project model, keyframes, timeline edits, transitions, audio analysis and mixing, reference analysis, reconstruction, match scoring, styles, assistant. No Apple-only code.
- `App/Sources`: Metal renderer, media decoding, optical flow, audio playback and recording, export, storage and the interface.
- `App/Tests`, `App/UITests`: tests that run in the simulator.
- `project.yml`: the Xcode project definition. The generated project is not committed.

More: [local models](docs/MODELS.md) · [dependencies and licences](docs/LICENSES.md)
