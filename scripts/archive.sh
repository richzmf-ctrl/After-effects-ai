#!/bin/bash
# Signed archive. Usage: DEVELOPMENT_TEAM=XXXXXXXXXX scripts/archive.sh
set -euo pipefail
source "$(dirname "$0")/common.sh"
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your 10-character Apple team ID}"
xcb archive archive -project ZMFMotionStudio.xcodeproj -scheme ZMFMotionStudio -configuration Release -destination "generic/platform=iOS" -archivePath build/ZMFMotionStudio.xcarchive -allowProvisioningUpdates DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM"
