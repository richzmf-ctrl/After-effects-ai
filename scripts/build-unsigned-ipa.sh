#!/bin/bash
# Release build for real devices, packaged WITHOUT a signature. It will not install until you sign it.
set -euo pipefail
source "$(dirname "$0")/common.sh"
xcb device build -project ZMFMotionStudio.xcodeproj -scheme ZMFMotionStudio -configuration Release -destination "generic/platform=iOS" -derivedDataPath build/device CODE_SIGNING_ALLOWED=NO -IDEBuildingContinueBuildingAfterErrors=YES
rm -rf build/Payload build/ZMFMotionStudio-unsigned.ipa
mkdir -p build/Payload
cp -R build/device/Build/Products/Release-iphoneos/ZMFMotionStudio.app build/Payload/
(cd build && zip -qry ZMFMotionStudio-unsigned.ipa Payload)
file build/Payload/ZMFMotionStudio.app/ZMFMotionStudio
ls -l build/ZMFMotionStudio-unsigned.ipa
