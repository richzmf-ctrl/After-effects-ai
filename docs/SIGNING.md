# Signing and exporting an IPA

No signed IPA is included. Signing needs your Apple account, which only you can supply.

## Run it on your own iPhone (free Apple ID)

1. On a Mac: `./scripts/bootstrap.sh && open ZMFMotionStudio.xcodeproj`
2. Xcode > Settings > Accounts: add your Apple ID.
3. Target **ZMFMotionStudio** > Signing & Capabilities: choose your team. If the bundle ID is taken, change it.
4. Connect the iPhone, turn on Settings > Privacy & Security > Developer Mode, and press Run.

Apps signed with a free account stop opening after 7 days and must be installed again.

## Export a signed IPA (Apple Developer Program, paid)

```sh
export DEVELOPMENT_TEAM=XXXXXXXXXX            # developer.apple.com > Membership
./scripts/archive.sh                          # build/ZMFMotionStudio.xcarchive
METHOD=debugging ./scripts/export-ipa.sh      # build/ipa/*.ipa
```

`METHOD` is `debugging` (your registered devices), `release-testing` (ad hoc) or `app-store-connect`.

You need the `com.zmfstudios.motionstudioai` identifier registered to your team, a certificate, and for the first two methods the device registered. Xcode creates these when it is signed in.

## The unsigned IPA from CI

Each CI run uploads `UNSIGNED-ipa-needs-signing`. It is a real device build, but iOS refuses to install it until it is signed with your certificate and provisioning profile.
