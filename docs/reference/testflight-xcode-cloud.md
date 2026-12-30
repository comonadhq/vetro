# TestFlight and Xcode Cloud Release Contract

This contract defines the iOS and iPadOS TestFlight build and Xcode Cloud setup for `VetroClient` (`uk.co.comonad.vetro.client`).

## Requirements

- [criterion:REL-TF-1] `VetroClient` bundles `AppIcon`, declares all four `UISupportedInterfaceOrientations~ipad` values, sets `ITSAppUsesNonExemptEncryption` to `false`, and uses team `2NXKTJVY86` in `Release`.
- [criterion:REL-XC-1] Executable `apps/ci_scripts/ci_post_clone.sh` installs `xcodegen`, writes numeric `CI_BUILD_NUMBER` to gitignored `Config/XcodeCloud.xcconfig`, generates `apps/Vetro.xcodeproj`, and copies `Config/Package.resolved` into the generated workspace.

## One-time Xcode Cloud Setup

Complete these owner account steps once after this change merges to `main`:

1. Open App Store Connect under team `Comonad Limited (2NXKTJVY86)`. Make sure the iOS app record for `uk.co.comonad.vetro.client` exists.
2. Run `xcodegen generate --project apps` locally. Open `apps/Vetro.xcodeproj` in Xcode.
3. Select `Integrate > Create Workflow…`. Grant GitHub access to `comonadhq/vetro`, then select the `VetroClient` product and scheme.
4. Set the branch or tag trigger. Add an `Archive - iOS` action with `App Store Connect` deployment preparation.
5. Future builds skip the missing-compliance prompt in App Store Connect because `ITSAppUsesNonExemptEncryption` is `false`. If you change `ITSAppUsesNonExemptEncryption` to `true`, add Apple's `ITSEncryptionExportComplianceCode` to `project.yml` and `apps/ClientApple/Info.plist` before you archive.
