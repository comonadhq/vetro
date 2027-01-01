# VetroHost macOS DMG, Sparkle 2, and Homebrew Release Contract

This contract defines signing, notarization, `Sparkle` 2 updates, SLSA provenance, and Homebrew Cask publication for `VetroHost` (`uk.co.comonad.vetro.host`).

## Requirements

- [criterion:REL-HOST-1] `VetroHost` `Release` enables Hardened Runtime, `Developer ID Application` for team `2NXKTJVY86`, `--timestamp`, `AppIcon`, and embedded `Sparkle` 2 (`2.10.1`). `VetroHostSelfHosted` clears Sparkle feed and key settings, and signed releases reject an unset or invalid `SUPublicEDKey`.
- [criterion:REL-HOST-2] `HostAppLifecycleStore` isolates `Sparkle` and `SMAppService` under tests and keeps `Sparkle` inactive unless `SUFeedURL` uses HTTPS and `SUPublicEDKey` decodes to 32 bytes. `GeneralPane` displays the app version and manages `Start With the Mac` approval and error rollback.
- [criterion:REL-HOST-3] `scripts/parse-release-version.sh`, `scripts/package-host-dmg.sh`, and `scripts/generate-host-appcast.sh` enforce SemVer bounds and inside-out `Sparkle.framework` signing. They staple `Vetro for Mac.app` before final `.zip` and `.dmg` hashing, verify Ed25519 keys, and keep stable appcast entries intact when beta releases publish.
- [criterion:REL-HOST-4] `.github/workflows/release-host-dmg.yml` serializes tagged builds, checks out the tag commit, validates secrets upfront, and attests SLSA provenance (`actions/attest@v4`) before release publication. `scripts/generate-homebrew-cask.sh` generates Ruby-checked `vetro-host.rb` for stable tags and `vetro-host@beta.rb` for beta tags.
- [criterion:REL-HOST-5] `VetroHost` reads its Sparkle 2 feed from `https://vetro.comonad.co.uk/appcast.xml`, served by `apps/website/src/app/appcast.xml/route.ts` from `refs/heads/sparkle-appcast/appcast.xml`. `scripts/publish-host-appcast-branch.sh` validates and commits `dist/appcast.xml` to the orphan `sparkle-appcast` branch with zero mutation of immutable GitHub Releases.

## Voice control in 1.0

The Host includes Apple Speech support and the Whisper runtime. The person can download the optional speech model in Ask. The package contains no model weights.

Run `scripts/verify-host-profile.sh` to check the signature with and without a profile. The package needs a nonempty `NSMicrophoneUsageDescription`, the executable inside `whisper.framework` and microphone access in the signed app. Test dictation and a numbered choice without a phone. Check that a spoken approval leaves the step on screen.

## Window of the disk image

`scripts/dmg/verify-layout.sh` checks the window of the disk image (`host-dmg-layout`). `scripts/dmg/check_layout.py` reads the layout file from its start, through its index, to each record. A record with no way to it does not count, and the place of an icon is a `blob` of 16 bytes. The script also breaks each pointer in a copy and stores the places as text in one more copy, and each broken copy must fail.

## Local Signed Build

1. Generate a Sparkle Ed25519 key pair once on a maintainer Mac with Sparkle `generate_keys` and export the private key with `generate_keys -x <keyfile>`.
2. Run `./scripts/package-host-dmg.sh --version 0.2.0-beta.1 --build-number 200201 --sparkle-public-key <base64> --output-dir dist` on a Mac holding `Developer ID Application: Comonad Limited (2NXKTJVY86)`.
3. Copy `dist/Vetro for Mac.app` into `/Applications` and open it.
4. Grant Screen Recording, Accessibility, and Local Network access in macOS System Settings.

## Owner Setup Checklist for Automated GitHub Releases

Complete these owner-gate actions once before you push the first `v*` tag:

1. Add these repository secrets in `comonadhq/vetro`:
   - `DEVELOPER_ID_CERTIFICATE_BASE64`: base64 text of the `.p12` certificate for `Developer ID Application`.
   - `DEVELOPER_ID_CERTIFICATE_PASSWORD`: password for the `.p12` certificate.
   - `APPLE_NOTARY_KEY_BASE64`: base64 text of the App Store Connect `.p8` key.
   - `APPLE_NOTARY_KEY_ID` and `APPLE_NOTARY_ISSUER_ID`: App Store Connect notary key ID and issuer ID.
   - `SPARKLE_EDDSA_PRIVATE_KEY`: private key exported by Sparkle `generate_keys -x`.
   - `SPARKLE_PUBLIC_ED_KEY`: matching 32-byte base64 Ed25519 public key from `generate_keys -p`.
   - `HOMEBREW_TAP_TOKEN`: fine-grained token with `Contents: Write` on `comonadhq/homebrew-tap`.
   - `DEVELOPER_ID_PROVISIONING_PROFILE_BASE64`: base64 text of the Developer ID profile for the production CloudKit container and virtual HID.
2. Create public repository `comonadhq/homebrew-tap` with a `main` branch.
3. Push a SemVer tag such as `git tag v0.2.0-beta.1 && git push origin v0.2.0-beta.1` to publish a beta release, or `v1.0.0` for a stable release.

## Order of the Releases With a Profile

1. Release a Host with the Keychain rule of `docs/reference/host-keychain-contract.md`. The tag `v1.0.0-rc.9` uses only the microphone entitlement. It has no profile. Approval notifications require an open session.
2. Build the signed test image and verify the paired upgrade on a test Mac (HID-UPDATE-1).
3. After it passes, set the repository variable `HID_UPDATE_1_PASSED` to `true`. Each later tag requires that result and the profile. Resuming an immutable release uses the published assets.

`docs/reference/host-profile-contract.md` holds the checks of the profile. `.github/workflows/build-host-dmg.yml` makes a Host with the profile for a test Mac and makes no release.

An earlier Host chooses its Keychain from its entitlements. With a profile it makes a new key, and each paired device is lost.
Never sign a Host without this rule with a profile. The package script refuses it.

## Verifying Published Artifacts

Run these commands on a clean Mac after a release publishes:

```sh
spctl --assess -vv --type open --context context:primary-signature VetroHost-<version>.dmg
xcrun stapler validate VetroHost-<version>.dmg
gh attestation verify VetroHost-<version>.dmg --repo comonadhq/vetro
brew install --cask comonadhq/tap/vetro-host
```
