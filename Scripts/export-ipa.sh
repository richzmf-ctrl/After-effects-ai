#!/bin/bash
# Exports a signed IPA from the archive. Usage: DEVELOPMENT_TEAM=XXXXXXXXXX [METHOD=debugging] Scripts/export-ipa.sh
# METHOD: debugging (your own devices), release-testing (ad hoc), app-store-connect
set -euo pipefail
source "$(dirname "$0")/common.sh"
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your 10-character Apple team ID}"
[ -d build/ZMFAfterFXStudio.xcarchive ] || { echo "Run Scripts/archive.sh first"; exit 1; }
sed -e "s/__TEAM__/$DEVELOPMENT_TEAM/" -e "s/__METHOD__/${METHOD:-debugging}/" Scripts/ExportOptions.plist > build/ExportOptions.plist
xcb export -exportArchive -archivePath build/ZMFAfterFXStudio.xcarchive -exportPath build/ipa -exportOptionsPlist build/ExportOptions.plist -allowProvisioningUpdates
codesign -dv build/ZMFAfterFXStudio.xcarchive/Products/Applications/ZMFAfterFXStudio.app
ls -l build/ipa/*.ipa
