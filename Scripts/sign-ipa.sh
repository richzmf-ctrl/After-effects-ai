#!/bin/bash
# Signs a built .app with your certificate and provisioning profile and packages an IPA.
# Usage: Scripts/sign-ipa.sh path/to/App.app output.ipa
# Needs: SIGNING_CERTIFICATE_P12_BASE64, SIGNING_CERTIFICATE_PASSWORD, PROVISIONING_PROFILE_BASE64
set -euo pipefail
app="${1:?path to .app}"; out="${2:?output .ipa}"
missing=()
for v in SIGNING_CERTIFICATE_P12_BASE64 SIGNING_CERTIFICATE_PASSWORD PROVISIONING_PROFILE_BASE64; do [ -n "${!v:-}" ] || missing+=("$v"); done
if [ ${#missing[@]} -gt 0 ]; then echo "::error::Can't sign. Missing: ${missing[*]}. See Documentation/SIGNING.md"; exit 1; fi

umask 077
work="$(mktemp -d)"; keychain="$work/signing.keychain-db"; kpass="$(uuidgen)"
saved=(); while IFS= read -r k; do saved+=("$(echo "$k" | sed -E 's/^ *"(.*)"$/\1/')"); done < <(security list-keychains -d user)
cleanup() { security list-keychains -d user -s "${saved[@]}" || true; security delete-keychain "$keychain" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

printf %s "$SIGNING_CERTIFICATE_P12_BASE64" | base64 -D > "$work/cert.p12" || { echo "::error::SIGNING_CERTIFICATE_P12_BASE64 is not valid base64"; exit 1; }
printf %s "$PROVISIONING_PROFILE_BASE64" | base64 -D > "$work/app.mobileprovision" || { echo "::error::PROVISIONING_PROFILE_BASE64 is not valid base64"; exit 1; }
security cms -D -i "$work/app.mobileprovision" > "$work/profile.plist" 2>/dev/null || { echo "::error::The provisioning profile can't be read"; exit 1; }

security create-keychain -p "$kpass" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$kpass" "$keychain"
security import "$work/cert.p12" -k "$keychain" -P "$SIGNING_CERTIFICATE_PASSWORD" -T /usr/bin/codesign >/dev/null || { echo "::error::The certificate can't be opened. Check the password, and that the .p12 includes the private key"; exit 1; }
security set-key-partition-list -S apple-tool:,apple: -s -k "$kpass" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "${saved[@]}"

# Checks the profile, then works out the bundle ID, matching certificate and entitlements.
bundle="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
security find-identity -p codesigning "$keychain" | grep -oE '\b[0-9A-F]{40}\b' | sort -u > "$work/identities" || true
python3 - "$work" "$bundle" <<'PY'
import datetime, hashlib, plistlib, sys
work, bundle = sys.argv[1:]
def fail(m): print("::error::" + m); sys.exit(1)
p = plistlib.load(open(work + "/profile.plist", "rb"))
if p["ExpirationDate"] < datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None): fail("The provisioning profile has expired")
ent = p["Entitlements"]
prefix, pattern = ent["application-identifier"].split(".", 1)
if pattern.endswith("*"):
    if not bundle.startswith(pattern[:-1]): fail(f"The profile covers {pattern}, not {bundle}")
elif pattern != bundle:
    print(f"::notice::The profile is for {pattern}, so the app is signed with that bundle ID instead of {bundle}")
    bundle = pattern
mine = set(open(work + "/identities").read().split())
match = [h for h in (hashlib.sha1(c).hexdigest().upper() for c in p.get("DeveloperCertificates", [])) if h in mine]
if not match: fail("The certificate and the provisioning profile don't belong together")
out = {k: v for k, v in ent.items() if k in ("get-task-allow", "com.apple.developer.team-identifier", "beta-reports-active")}
out["application-identifier"] = f"{prefix}.{bundle}"
plistlib.dump(out, open(work + "/entitlements.plist", "wb"))
open(work + "/bundle", "w").write(bundle); open(work + "/identity", "w").write(match[0])
kind = "App Store" if not p.get("ProvisionedDevices") and not p.get("ProvisionsAllDevices") else "development" if ent.get("get-task-allow") else "ad hoc"
print(f"Profile type: {kind}. Registered devices: {len(p.get('ProvisionedDevices', []))}. Expires {p['ExpirationDate']:%Y-%m-%d}")
PY

mkdir "$work/Payload"; cp -R "$app" "$work/Payload/"; signed="$work/Payload/$(basename "$app")"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $(cat "$work/bundle")" "$signed/Info.plist"
cp "$work/app.mobileprovision" "$signed/embedded.mobileprovision"
chmod -R u+rwX,go+rX "$signed"
id="$(cat "$work/identity")"
if [ -d "$signed/Frameworks" ]; then find "$signed/Frameworks" -depth 1 -exec codesign --force --keychain "$keychain" --sign "$id" {} \; ; fi
codesign --force --keychain "$keychain" --sign "$id" --generate-entitlement-der --entitlements "$work/entitlements.plist" "$signed"
codesign --verify --deep --strict --verbose=2 "$signed"
codesign -d --entitlements - --xml "$signed" 2>/dev/null | plutil -p - >/dev/null

mkdir -p "$(dirname "$out")"; out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"; rm -f "$out"
(cd "$work" && zip -qry "$out" Payload)
ls -l "$out"
