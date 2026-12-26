#!/bin/bash
# Builds the app and its tests for the simulator.
set -euo pipefail
source "$(dirname "$0")/common.sh"
xcb build build-for-testing -project ZMFMotionStudio.xcodeproj -scheme ZMFMotionStudio -destination "id=$(simulator)" -derivedDataPath build/derived CODE_SIGNING_ALLOWED=NO -IDEBuildingContinueBuildingAfterErrors=YES
