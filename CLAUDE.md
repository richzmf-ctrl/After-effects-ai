# Working on ZMF AfterFX Studio

Native iOS 18 editor. Read `FEATURE_STATUS.md` before claiming something exists, and update it with every feature.

## Rules
- Never list a feature as working unless it runs and is tested. No buttons without a function.
- No WebView engine, paid service, cloud upload, account, ads or tracking. Media never leaves the device.
- No proprietary code, presets or assets. No claims about opening AEP or FFX files.
- No secrets in code or logs. Workflows keep minimal permissions.
- Projects saved by older versions must still open: add a step to `ProjectArchive` migration and keep `Tests/CoreTests/Fixtures`.

## Structure
- `ZMFCore` = Core, CompositionEngine, TimelineEngine, AnimationEngine, Effects, Transitions, AudioEngine, AIEngine, EditDNA, StyleWorkshop, ProjectStorage. Foundation only; members the app uses must be `public`.
- App target = App, GraphEditor, MetalShaders, RenderEngine, Resources. `project.yml` picks up new files; never commit the `.xcodeproj`.
- In app files write `ZMFCore.Expression`, `ZMFCore.BlendMode` and `ZMFCore.TextObservation`: Apple frameworks have types with the same names.

## Conventions
- Composition time is in frames, source time in seconds. Keyframe frames count from the start of the layer.
- Position is the offset from the composition's centre in composition pixels, y down. Positive Z is away from the viewer.
- `layers` runs from bottom to top.
- Textures are premultiplied, gamma-encoded Rec.709, `rgba16Float`.

## Adding an effect
1. Describe it in `Effects/EffectSuites.swift`. The order of the parameters is the order of `p[]` in the shader; at most 16.
2. Write `kernel void fx_<id>` in `MetalShaders`. Parameters marked `isLength` arrive in texture pixels.
3. Run `Scripts/update-registry.sh`, `swift test`, and the shader lab. `testEveryEffectChangesTheImageAtTypicalSettings` covers it on the GPU.

## Checking
`swift test` (any platform), `Scripts/shader-lab` (Metal without a Mac), `Scripts/build.sh` and `Scripts/test.sh unit|ui` (Mac). The app target only compiles on macOS, so read the **Build iOS app** run after pushing.
