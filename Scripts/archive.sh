#!/bin/bash
# Signed archive. Usage: DEVELOPMENT_TEAM=XXXXXXXXXX Scripts/archive.sh
set -euo pipefail
source "$(dirname "$0")/common.sh"
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your 10-character Apple team ID}"
xcb archive archive -project ZMFAfterFXStudio.xcodeproj -scheme ZMFAfterFXStudio -configuration Release -destination "generic/platform=iOS" -archivePath build/ZMFAfterFXStudio.xcarchive -allowProvisioningUpdates DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM"
