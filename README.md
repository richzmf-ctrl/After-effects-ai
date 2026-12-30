# ZMF AfterFX Studio, Mobile Edition

A native motion-graphics and video editor for iPhone and iPad by ZMF Studios. Version 0.1.0, "The Ultimate Editing Update".

It has a layer compositor with keyframes, graphs, expressions, 3D and 125 GPU effects, 64 transitions from simple to 3D, an auto editor that cuts your clips to music in 32 styles, and **ZMF EditDNA**, which measures a finished edit and rebuilds it as an editable timeline with your own footage. Everything runs on the device: no account, cloud, credits, ads or watermark.

- iOS and iPadOS 18 or later, ARM64. Designed first for iPhone 16 Pro.
- Swift, SwiftUI, Metal, AVFoundation, Vision, SceneKit. No third-party code in the app.
- [What works, what is unproven and what is missing](FEATURE_STATUS.md). Nothing has been run on a physical iPhone yet.

## Get the app

GitHub Actions builds an **unsigned** IPA on every push. iOS refuses unsigned apps, so you sign it with your own Apple ID in AltStore Classic, SideStore or Sideloadly. Step by step: [Documentation/INSTALL.md](Documentation/INSTALL.md).

## Build it yourself

You need a Mac with Xcode 26.

```sh
./Scripts/bootstrap.sh       # generates ZMFAfterFXStudio.xcodeproj with XcodeGen
open ZMFAfterFXStudio.xcodeproj
```

| Command | Does |
| --- | --- |
| `swift test` | Engine tests. Also runs on Linux |
| `Scripts/build.sh`, then `Scripts/test.sh unit` or `ui` | Rendering, media and session tests, or interface tests, in the simulator |
| `Scripts/build-unsigned-ipa.sh` | Device build, packaged, validated and checksummed |
| `Scripts/archive.sh`, `Scripts/export-ipa.sh` | Signed archive and IPA with your Apple Developer account |
| `python3 Scripts/shader-lab/lab.py <folder> <catalog.json>` | Type-checks and runs every effect shader on the CPU, without a Mac |
| `Scripts/update-registry.sh` | Regenerates the effect registry document |

## Where things are

| Folder | Contents |
| --- | --- |
| `Core` | Project model |
| `CompositionEngine` | Frame evaluation, 3D projection, particles, camera moves |
| `TimelineEngine` | Timeline edits, undo, property addressing |
| `AnimationEngine` | Keyframes, curves, expressions, text animation |
| `Effects`, `Transitions` | Effect and transition registries, preset libraries, LUT reader |
| `AudioEngine` | Beat and tempo analysis, mixer, audio effects |
| `AIEngine` | Auto editor, assistant, clip tools |
| `EditDNA`, `StyleWorkshop` | Reference analysis and rebuilding, editing styles |
| `ProjectStorage` | Project packages and exchange formats |
| `MetalShaders`, `RenderEngine` | Shaders, compositor, media decoding, export, render queue |
| `App`, `GraphEditor` | Interface and Apple-framework services |
| `Tests` | Engine, rendering and interface tests |

The first group uses only Foundation, so it builds and is tested on Linux as `ZMFCore`.

## Documents

[Installing](Documentation/INSTALL.md) · [Signing](Documentation/SIGNING.md) · [File formats and exchange](Documentation/EXCHANGE.md) · [Effect registry](Documentation/REGISTRY.md) · [Claude on GitHub](Documentation/CLAUDE_WORKFLOW.md) · [Models](Models/README.md) · [Licences](THIRD_PARTY_LICENSES.md)

Adobe After Effects and other product names belong to their owners. This project is not affiliated with them and contains none of their code, presets or media.
