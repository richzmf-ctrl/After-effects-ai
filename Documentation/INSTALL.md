# Installing on an iPhone or iPad

The IPA from GitHub is **unsigned**. iOS only runs apps signed for your device, so a sideloading tool signs it with your own Apple ID. This is Apple's normal route for personal builds and needs no paid account.

You need iOS or iPadOS 18 or later.

## 1. Download the IPA

**From a build** (sign in to GitHub first; the GitHub mobile app can't download artifacts, so use a browser):

1. Open the repository's [Actions tab](https://github.com/richzmf-ctrl/After-effects-ai/actions/workflows/build-ios.yml).
2. Choose the newest run with a green tick.
3. Under **Artifacts**, download **ZMF-AfterFX-Studio-unsigned-ipa**. Builds are kept for 30 days.
4. Unzip it (in the Files app, tap it). Inside are `ZMF-AfterFX-Studio-v0.1.0-unsigned.ipa` and its `.sha256` checksum.

**From a release:** once a version is tagged, the same files are on the [Releases page](https://github.com/richzmf-ctrl/After-effects-ai/releases), and no sign-in is needed.

To check the download on a computer, run `shasum -a 256 -c *.sha256` (Mac) or `sha256sum -c *.sha256` (Linux) in that folder.

## 2. Sign and install

Pick one tool. Download it only from its official site and follow the site's current setup steps.

| Tool | You need | Best if |
| --- | --- | --- |
| [Sideloadly](https://sideloadly.io) | A Mac or Windows PC and a USB cable | You want the shortest route |
| [AltStore Classic](https://altstore.io) | A Mac or Windows PC running AltServer | You want renewal over Wi-Fi |
| [SideStore](https://sidestore.io) | A computer once, for setup | You want to renew without a computer |

**Sideloadly:** connect the iPhone, drag the IPA in, enter your Apple ID and press Start.

**AltStore Classic:** install AltServer on the computer and AltStore on the iPhone. Move the IPA to the iPhone, then in AltStore open **My Apps**, tap **+** and choose it.

**SideStore:** finish its setup, then open **My Apps**, tap **+** and choose the IPA.

These tools send your Apple ID to Apple to create the signing certificate. If that worries you, use a second Apple ID made for this.

## 3. Allow it to run

1. **Settings > General > VPN & Device Management**: tap your Apple ID and trust it.
2. **Settings > Privacy & Security > Developer Mode**: turn it on. The iPhone restarts. The switch only appears after a sideloaded app is installed.

## Renewing

With a free Apple ID the app stops opening after **7 days**. Install the IPA again or let the tool refresh it before then; your projects stay as long as you don't delete the app. Apple also limits free accounts to three sideloaded apps at a time. A paid Apple Developer account signs for a year.

Before deleting the app, export your projects from the project menu. Deleting it deletes everything stored in it.

## If something goes wrong

| Message | Do this |
| --- | --- |
| "Unable to verify app" or "Untrusted Developer" | Trust your Apple ID (step 3) and check the internet connection |
| "Developer Mode Required" | Turn on Developer Mode |
| "This app is no longer available" | The 7 days are over: refresh or install again |
| "Maximum number of apps" | Remove another sideloaded app |
| "Unable to install" when opening the IPA directly | It is unsigned. Use one of the tools |

To sign with your own certificate instead, see [SIGNING.md](SIGNING.md).
