# Dependencies and licences

The app contains no third-party source code, binaries, fonts, models or media. It links only Apple system frameworks, under the Xcode and Apple SDKs agreement. Fonts offered in the text tool are the ones installed with iOS.

Build-time only, not distributed with the app:

| Tool | Licence | Used for |
| --- | --- | --- |
| XcodeGen 2.44.1 | MIT | Generating the Xcode project |

Effects, transitions and curves are independent implementations. The build uses GitHub's `actions/checkout`, `actions/upload-artifact` and `actions/download-artifact` (MIT) and, on request, `anthropics/claude-code-action` (MIT); none of them end up in the app.
