#!/bin/bash
# Fails unless the archive really is an installable-once-signed device app.
# Usage: Scripts/validate-ipa.sh file.ipa expected-version
set -euo pipefail
ipa="${1:?path to .ipa}"; version="${2:?expected version}"
fail() { echo "::error::IPA validation: $1"; exit 1; }
ok() { echo "ok: $1"; }
unzip -tq "$ipa" >/dev/null || fail "the archive is damaged"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
unzip -q "$ipa" -d "$work"
[ "$(ls -A "$work")" = "Payload" ] || fail "the archive must contain only Payload/"
[ "$(ls -A "$work/Payload" | wc -l | tr -d ' ')" = 1 ] || fail "Payload must hold exactly one app"
app="$work/Payload/ZMFAfterFXStudio.app"
[ -d "$app" ] || fail "Payload/ZMFAfterFXStudio.app is missing"
ok "archive structure"

plist="$app/Info.plist"; plutil -lint -s "$plist" || fail "Info.plist is invalid"
get() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null || true; }
expect() { [ "$(get "$1")" = "$2" ] || fail "$1 is '$(get "$1")', expected '$2'"; }
expect CFBundleIdentifier com.zmfstudios.afterfx
expect CFBundleShortVersionString "$version"
expect CFBundlePackageType APPL
expect MinimumOSVersion 18.0
expect CFBundleSupportedPlatforms:0 iPhoneOS
expect DTPlatformName iphoneos
for k in NSMicrophoneUsageDescription NSPhotoLibraryAddUsageDescription NSSpeechRecognitionUsageDescription; do [ -n "$(get $k)" ] || fail "$k is missing"; done
ok "Info.plist ($(get CFBundleShortVersionString) build $(get CFBundleVersion))"

exe="$app/$(get CFBundleExecutable)"
[ -x "$exe" ] || fail "the executable is missing or not executable"
[ "$(lipo -archs "$exe")" = arm64 ] || fail "architectures are '$(lipo -archs "$exe")', expected arm64"
platform="$(vtool -show-build "$exe" | awk '/platform/{print $2; exit}')"
[ "$platform" = IOS ] || [ "$platform" = 2 ] || fail "the executable targets '$platform', not a real device"
ok "executable: arm64, platform $platform, $(du -h "$exe" | cut -f1 | tr -d ' ')"

[ -s "$app/default.metallib" ] || fail "compiled Metal shaders are missing"
xcrun metal-nm "$app/default.metallib" 2>/dev/null | grep -q compositeLayer || strings -a "$app/default.metallib" | grep -q compositeLayer || fail "the compositor kernel is not in default.metallib"
[ -s "$app/Assets.car" ] || fail "the asset catalogue is missing"
[ -s "$app/PrivacyInfo.xcprivacy" ] || fail "the privacy manifest is missing"
ok "resources: Metal library, assets, privacy manifest"

if [ -d "$app/Frameworks" ]; then
  while IFS= read -r f; do
    file -b "$f" | grep -q Mach-O || continue
    [[ "$(lipo -archs "$f")" == *arm64* && "$(vtool -show-build "$f")" != *SIMULATOR* ]] || fail "$(basename "$f") is not a device binary"
  done < <(find "$app/Frameworks" -type f)
fi
[ ! -e "$app/embedded.mobileprovision" ] || fail "an unsigned build must not contain a provisioning profile"
! find "$app" -name '*.xctest' | grep -q . || fail "test bundles must not ship"
ok "no simulator binaries, profiles or test bundles"
echo "VALID $(basename "$ipa") $(du -h "$ipa" | cut -f1 | tr -d ' ')"
