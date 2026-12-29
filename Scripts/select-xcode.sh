#!/bin/bash
# Picks the preferred Xcode, or the newest installed one that has the iOS 18 SDK or later.
set -euo pipefail
pick="/Applications/Xcode_${1:-26.3}.app"
if [ ! -d "$pick" ]; then
  pick="$(ls -d /Applications/Xcode_[0-9]*.app | grep -viE 'beta|rc|candidate' | sort -t_ -k2 -V | tail -1)"
  echo "::notice::Xcode ${1:-26.3} is not on this runner, using $(basename "$pick")"
fi
export DEVELOPER_DIR="$pick/Contents/Developer"
xcodebuild -version
sdk="$(xcrun --sdk iphoneos --show-sdk-version)"
[ "${sdk%%.*}" -ge 18 ] || { echo "::error::iOS SDK $sdk is too old; 18.0 or later is needed"; exit 1; }
echo "iOS SDK $sdk"
[ -z "${GITHUB_ENV:-}" ] || echo "DEVELOPER_DIR=$DEVELOPER_DIR" >> "$GITHUB_ENV"
