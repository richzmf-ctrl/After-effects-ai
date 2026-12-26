#!/bin/bash
# Usage: scripts/test.sh [core|unit|ui|all]   (run scripts/build.sh first for unit and ui)
set -euo pipefail
source "$(dirname "$0")/common.sh"
run() {
  rm -rf "build/$1.xcresult"
  xcb "$1" test-without-building -project ZMFMotionStudio.xcodeproj -scheme ZMFMotionStudio -destination "id=$(simulator)" -derivedDataPath build/derived -resultBundlePath "build/$1.xcresult" -parallel-testing-enabled NO -test-timeouts-enabled YES -default-test-execution-time-allowance 300 -maximum-test-execution-time-allowance 900 "-only-testing:$2"
}
what="${1:-all}"
if [ "$what" = core ] || [ "$what" = all ]; then swift test --package-path Packages/ZMFCore; fi
if [ "$what" = unit ] || [ "$what" = all ]; then run unit ZMFMotionStudioTests; fi
if [ "$what" = ui ] || [ "$what" = all ]; then run ui ZMFMotionStudioUITests; fi
