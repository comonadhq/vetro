# The Host with the Developer ID profile

This contract gives the facts of issue #106 for the signature of `VetroHost.app`. `docs/reference/host-dmg-release.md` holds the release itself.

## The entitlements

- `apps/HostMac/VetroHost.entitlements` lists the App ID, the team, virtual HID, the production CloudKit container and service, and microphone access for local dictation.
- Xcode does not know this file. So a Debug build and a self-build have no restricted entitlement, and they need no profile.
- `scripts/package-host-dmg.sh --provisioning-profile <file>` adds the entitlements and the profile at the last signature. Without a profile, the script signs the Host with only the microphone entitlement. macOS still asks the person for microphone access.
- The package script checks the microphone purpose and the offline speech runtime before it creates a disk image. It checks the entitlements again after signing.

## What the script refuses

`scripts/check-host-profile.py` stops the package script in these cases.

- Before the build: the file is not a signed profile, or the profile has a wrong App ID or a wrong team.
- Before the build: the profile does not permit the entitlement, is not for all devices, or is past its expiry date.
- Before the build: the profile does not list the release certificate that expires on 1 January 2028. The script knows it by its SHA-1. An older certificate with the same name does not pass.
- Before the signature: the app does not have the Keychain rule of `docs/reference/host-keychain-contract.md`. With a profile, such an app loses each Pairing.
- After the signature: the app does not hold the profile, has other entitlements, or has the signature of another certificate.

## The start check

- `scripts/check-host-launch.sh <app> 5` starts the final signed app and needs it to run for 5 seconds. It refuses an app in `/Applications`.
- A tagged release starts its app before the publication. An app that stops publishes nothing.

## The build for a test Mac

- `.github/workflows/build-host-dmg.yml` builds, signs and notarizes a Host with the profile. It can only read the repository. It makes no release, no appcast entry and no cask.
- It keeps the disk image as an artifact of the run for 1 day. Use that image for the update of a paired test Mac.
- Only a person starts this workflow. The owner starts it when they are ready to test on that Mac.
- The repository is public, so each person with a GitHub account can download this artifact. The image always has the Keychain rule, so an update to it keeps each Pairing.
- Before the first tag with a profile, update a paired test Mac from a public build with the Keychain rule. Check that its existing device can reconnect. Record a pass in the repository variable `HID_UPDATE_1_PASSED` only after that test.

## Limits

- System Integrity Protection is off on the Mac runners of GitHub. There, macOS possibly also starts an app with a wrong profile. The build prints the state of this protection.
- So the start check on GitHub finds an app that cannot start. Only a Mac with this protection proves that macOS accepts the profile.
- A local signature check does not prove that the update keeps a Pairing. Record the packaging and update results under HID-SIGN-1 and HID-UPDATE-1.

## Formal model

- `formal/HostProfile.tla` has a release, a test build, each kind of profile, an older certificate and an app that stops.

## Acceptance criteria

- Given a bad profile, an app without the Keychain rule or another certificate, when the script runs, then it stops with an error. It never makes a disk image [criterion:HID-SIGN-2].
- Given the final signed app, when the workflow starts it, then the app must run for 5 seconds before publication. The test build makes no release. The tag `v1.0.0-rc.9` uses only the microphone entitlement. Each later tag requires a profile and a verified paired upgrade [criterion:HID-LAUNCH-1].
- Given a Debug build or a self-build, then Xcode gives the Host no entitlement [criterion:HID-SELF-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| HID-SIGN-2 | `host-profile-refused`, `host-profile-signature` | `scripts/verify-host-profile.sh` |
| HID-LAUNCH-1 | `host-launch-check`, `host-profile-build-publishes-nothing` | `scripts/verify-host-profile.sh` |
| HID-SELF-1 | `host-debug-build-no-entitlement` | `scripts/verify-host-profile.sh` |
