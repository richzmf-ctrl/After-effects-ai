#!/bin/bash
# Exercises sign-ipa.sh with a throwaway self-signed certificate and a made-up profile.
# This proves the script's steps work. The result is NOT installable: Apple did not issue the certificate.
set -euo pipefail
cd "$(dirname "$0")/.."
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
ssl=/usr/bin/openssl
printf '[req]\ndistinguished_name=d\nx509_extensions=e\nprompt=no\n[d]\nCN=Signing Self Test\n[e]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > "$t/c.cnf"
cert() { $ssl req -x509 -newkey rsa:2048 -nodes -days 2 -config "$t/c.cnf" -keyout "$t/$1.key" -out "$t/$1.pem" 2>/dev/null; $ssl pkcs12 -export -inkey "$t/$1.key" -in "$t/$1.pem" -out "$t/$1.p12" -passout pass:test; $ssl x509 -in "$t/$1.pem" -outform der -out "$t/$1.der"; }
cert good; cert other
profile() { # name, app id pattern, days until expiry
  python3 - "$t" "$2" "$3" <<'PY' > "$t/$1.plist"
import plistlib, sys, datetime
t, app, days = sys.argv[1:]
sys.stdout.buffer.write(plistlib.dumps({"ExpirationDate": datetime.datetime.now() + datetime.timedelta(days=int(days)), "ProvisionedDevices": ["TEST"], "DeveloperCertificates": [open(t + "/good.der", "rb").read()],
  "Entitlements": {"application-identifier": "TESTTEAM01." + app, "com.apple.developer.team-identifier": "TESTTEAM01", "get-task-allow": True, "keychain-access-groups": ["TESTTEAM01.*"]}}))
PY
  $ssl smime -sign -nodetach -binary -in "$t/$1.plist" -signer "$t/good.pem" -inkey "$t/good.key" -outform der -out "$t/$1.mobileprovision"
}
profile wild 'com.zmfstudios.*' 2; profile exact com.example.renamed 2; profile old 'com.zmfstudios.*' -2; profile wrong 'com.other.*' 2

app="$t/Demo.app"; mkdir "$app"
echo 'int main(){return 0;}' > "$t/m.c"
xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=17.0 "$t/m.c" -o "$app/Demo"
plutil -create xml1 "$app/Info.plist"
plutil -insert CFBundleIdentifier -string com.zmfstudios.motionstudioai "$app/Info.plist"; plutil -insert CFBundleExecutable -string Demo "$app/Info.plist"; plutil -insert CFBundlePackageType -string APPL "$app/Info.plist"

run() { SIGNING_CERTIFICATE_P12_BASE64="$(base64 -i "$t/$1.p12")" SIGNING_CERTIFICATE_PASSWORD="$2" PROVISIONING_PROFILE_BASE64="$(base64 -i "$t/$3.mobileprovision")" ./scripts/sign-ipa.sh "$app" "$t/$3.ipa"; }
rejects() { local want="$1"; shift; if o="$("$@" 2>&1)"; then echo "FAIL: accepted, expected: $want"; exit 1; fi; grep -q "$want" <<<"$o" || { echo "FAIL: expected '$want', got: $o"; exit 1; }; echo "ok: rejects ($want)"; }
check() { rm -rf "$t/x"; mkdir "$t/x"; unzip -q "$t/$1.ipa" -d "$t/x"; codesign --verify --strict "$t/x/Payload/Demo.app"; codesign -d --entitlements - --xml "$t/x/Payload/Demo.app" 2>/dev/null > "$t/e.plist"; [ "$(/usr/libexec/PlistBuddy -c 'Print :application-identifier' "$t/e.plist")" = "$2" ]; [ -f "$t/x/Payload/Demo.app/embedded.mobileprovision" ]; echo "ok: signed as $2"; }
before="$(security list-keychains -d user)"
run good test wild; check wild TESTTEAM01.com.zmfstudios.motionstudioai
run good test exact; check exact TESTTEAM01.com.example.renamed
rejects "Check the password" run good nope wild
rejects "belong together" run other test wild
rejects "has expired" run good test old
rejects "not com.zmfstudios" run good test wrong
rejects "Missing" ./scripts/sign-ipa.sh "$app" "$t/none.ipa"
[ "$before" = "$(security list-keychains -d user)" ] && echo "ok: keychains restored"
