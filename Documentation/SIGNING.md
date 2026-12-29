# Signing and exporting an IPA

No signed IPA is included. Signing needs your Apple account, which only you can supply.

## Run it on your own iPhone (free Apple ID)

1. On a Mac: `./Scripts/bootstrap.sh && open ZMFAfterFXStudio.xcodeproj`
2. Xcode > Settings > Accounts: add your Apple ID.
3. Target **ZMFAfterFXStudio** > Signing & Capabilities: choose your team. If the bundle ID is taken, change it.
4. Connect the iPhone, turn on Settings > Privacy & Security > Developer Mode, and press Run.

Apps signed with a free account stop opening after 7 days and must be installed again.

## Export a signed IPA (Apple Developer Program, paid)

```sh
export DEVELOPMENT_TEAM=XXXXXXXXXX            # developer.apple.com > Membership
./Scripts/archive.sh                          # build/ZMFAfterFXStudio.xcarchive
METHOD=debugging ./Scripts/export-ipa.sh      # build/ipa/*.ipa
```

`METHOD` is `debugging` (your registered devices), `release-testing` (ad hoc) or `app-store-connect`.

You need the `com.zmfstudios.afterfx` identifier registered to your team, a certificate, and for the first two methods the device registered. Xcode creates these when it is signed in.

## Signed IPA from GitHub Actions

The **Signed IPA (optional)** workflow builds the app, signs it with your certificate and uploads the IPA. It needs three repository secrets (Settings > Secrets and variables > Actions > New repository secret). Never commit these files or paste them into a chat.

| Secret | Value |
| --- | --- |
| `SIGNING_CERTIFICATE_P12_BASE64` | Your certificate **with its private key**, exported as `.p12`, then base64 |
| `SIGNING_CERTIFICATE_PASSWORD` | The password you chose for the `.p12` (must not be empty) |
| `PROVISIONING_PROFILE_BASE64` | The `.mobileprovision` file, base64 |

1. **Certificate.** On a Mac: Xcode > Settings > Accounts > Manage Certificates > + > Apple Development, then right-click it > Export. Without a Mac, create a key and request, upload `request.csr` at developer.apple.com > Certificates, and download `cert.cer`:
   ```sh
   openssl req -new -newkey rsa:2048 -nodes -keyout key.pem -out request.csr -subj "/CN=iOS signing"
   openssl x509 -inform der -in cert.cer -out cert.pem
   openssl pkcs12 -export -legacy -inkey key.pem -in cert.pem -out cert.p12   # omit -legacy on OpenSSL 1.x and macOS
   ```
2. **Profile.** At developer.apple.com > Profiles, create an iOS App Development or Ad Hoc profile for `com.zmfstudios.afterfx` with that certificate and your iPhone's UDID registered.
3. **Base64.** macOS: `base64 -i cert.p12 | pbcopy`. Linux: `base64 -w0 cert.p12`. Do the same for the profile.
4. **Run it.** Actions > Signed IPA (optional) > Run workflow (shown once the workflow is on the default branch), or `git tag signed-1 && git push origin signed-1`.
5. Download `ZMF-AfterFX-Studio-signed-ipa` from the run, unzip it, and install with Apple Configurator or Xcode > Devices and Simulators.

The profile page needs the paid Apple Developer Program. If a profile is for a different exact bundle ID, the app is signed with that ID.

While the repository is public, anyone signed in to GitHub can download the artifact, and the profile inside lists your team name and device IDs. The artifact is deleted after one day. Make the repository private to avoid this.

## The unsigned IPA from CI

Each build uploads `ZMF-AfterFX-Studio-unsigned-ipa`. It is a real device build, but iOS refuses to install it until it is signed. [INSTALL.md](INSTALL.md) shows how to do that with a free Apple ID.
