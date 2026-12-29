# Local models

Version 0.1.0 ships no model files. It uses frameworks built into iOS:

| Purpose | Framework | If unavailable |
| --- | --- | --- |
| Slow-motion frame synthesis | Vision optical flow | The app's own Metal flow, which is less precise |
| Reading on-screen text | Vision text recognition | The blueprint has no text |
| Faces and subject position | Vision face, saliency and object-tracking requests | Matching uses colour and motion only |
| Person cut-out | Vision person segmentation | The tool reports an error |
| Captions | Speech, on-device recognition only | The tool reports that no on-device model is installed |
| Rewording assistant commands (iOS 26) | Foundation Models | Built-in command parser only |

Cuts, motion, curves, beats, colour matching and scoring are ordinary algorithms in `ZMFCore`, not neural networks.

## Adding a Core ML model later

1. Check that the licence covers the code **and** the weights, and record it in `THIRD_PARTY_LICENSES.md`, with its source, version and checksum.
2. Convert to `.mlpackage` and compile on device with `MLModel.compileModel(at:)`; store it in Application Support and show it in `ModelManagerView`.
3. Put it behind the interface it replaces. For interpolation that is `OpticalFlowEngine.flow(from:to:key:)`. Keep the fallback.
4. Add a test that runs the model on a generated movie and checks pixels.

A downloader is not implemented yet.
