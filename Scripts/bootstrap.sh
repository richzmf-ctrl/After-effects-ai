#!/bin/bash
# Generates ZMFAfterFXStudio.xcodeproj. Uses an installed XcodeGen, or downloads a pinned release into build/.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${XCODEGEN:-2.44.1}"
if command -v xcodegen >/dev/null; then gen=xcodegen; else
  gen="build/tools/xcodegen/bin/xcodegen"
  if [ ! -x "$gen" ]; then
    mkdir -p build/tools
    curl -fsSL -o build/tools/xcodegen.zip "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
    unzip -qo build/tools/xcodegen.zip -d build/tools
  fi
fi
"$gen" generate
