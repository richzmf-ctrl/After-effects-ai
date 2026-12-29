#!/bin/bash
# Release build for real devices (arm64), packaged WITHOUT a signature, validated, with a SHA-256 checksum.
# iOS will not install it until a sideloading tool or your own certificate signs it.
set -euo pipefail
source "$(dirname "$0")/common.sh"
version="$(awk -F'"' '/MARKETING_VERSION/{print $2; exit}' project.yml)"
name="ZMF-AfterFX-Studio-v${version}-unsigned.ipa"
# On a version tag the tag and the project must agree.
if [[ "${GITHUB_REF:-}" == refs/tags/v* && "${GITHUB_REF#refs/tags/v}" != "$version" ]]; then
  echo "::error::Tag ${GITHUB_REF#refs/tags/} does not match MARKETING_VERSION $version in project.yml"; exit 1
fi
xcb device build -project ZMFAfterFXStudio.xcodeproj -scheme ZMFAfterFXStudio -configuration Release -sdk iphoneos -destination "generic/platform=iOS" \
  -derivedDataPath build/device CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}" -IDEBuildingContinueBuildingAfterErrors=YES
app="$(find build/device/Build/Products/Release-iphoneos -maxdepth 1 -name '*.app' -print -quit)"
[ -n "$app" ] || { echo "::error::xcodebuild produced no .app bundle"; exit 1; }
rm -rf build/Payload build/ipa; mkdir -p build/Payload build/ipa
cp -R "$app" build/Payload/
(cd build && zip -qry "ipa/$name" Payload)
./Scripts/validate-ipa.sh "build/ipa/$name" "$version"
(cd build/ipa && shasum -a 256 "$name" | tee "$name.sha256")
ls -l build/ipa
