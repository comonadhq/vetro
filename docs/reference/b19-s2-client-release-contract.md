# B19/S2 Client 1.0 Version, Privacy Manifest, and Third-Party Notices Contract

This document records the facts of B19/S2 (`#82`), each with its file.
It maps the acceptance criteria of B19/S2 to automated controls and the Xcode Cloud model.
The plan in `docs/plans/vetro-v1/B19.md` records the decisions of this change.

## Client marketing version 1.0

- `project.yml` sets `MARKETING_VERSION` to `1.0` on target `VetroClient` in all four build configurations.
- `Config/Base.xcconfig` keeps `MARKETING_VERSION = 0.2.0` for `VetroHost`.
- `scripts/verify-xcode-cloud-setup.sh` checks that `VetroClient` Release settings report `MARKETING_VERSION` `1.0` and that `PrivacyInfo.xcprivacy` passes `plutil -lint`.
- `VetroClientSmokeTests.swift` and `ClientReleaseComplianceTests.swift` assert `1.0` on `VetroClient`. `VetroHostSmokeTests.swift` keeps `0.2.0` on `VetroHost`.

## Privacy manifest

- `project.yml` copies `apps/ClientApple/PrivacyInfo.xcprivacy` into `VetroClient.app`.
- The manifest sets `NSPrivacyTracking` to `false` and `NSPrivacyTrackingDomains` to an empty array.
- It declares `NSPrivacyCollectedDataTypeDeviceID` and `NSPrivacyCollectedDataTypeUserID` as linked, not tracking, and used for `NSPrivacyCollectedDataTypePurposeAppFunctionality` during optional Tailscale sign-in.
- It declares `NSPrivacyAccessedAPICategoryUserDefaults` with reasons `CA92.1` and `1C8F.1` for app-local and App Group preferences.
- It declares `NSPrivacyAccessedAPICategoryFileTimestamp` with reasons `C617.1` and `3B52.1` for `VetroTailnetGo` container checks and File Drop transfers.
- It declares `NSPrivacyAccessedAPICategorySystemBootTime` with reason `35F9.1` for monotonic timers in `VetroTailnetGo` and client gestures.

## Third-party licence notices

- `project.yml` copies `apps/ClientApple/Resources/ThirdPartyNotices.json` into `VetroClient.app`.
- The catalog stores full licence texts for Vetro, Noise Protocol Framework, the Go `1.27.4` runtime, and all 26 iOS-linked Go modules.
- `Packages/VetroTailnet/go/build-tags` includes `ts_omit_webclient` so the unused React and Inter font web client assets stay out of the binary.
- It also stores the disjoint list of unlinked `go.mod` modules.
- `AboutSettingsView.swift`, `SettingsSheetView.swift`, `ThirdPartyNotices.swift`, and `ThirdPartyNoticesView.swift` show each linked library, its version, and its verbatim licence text with `Text(verbatim:)`.
- Zero clickable links and zero Vetro self-build or external purchase links exist in About or third-party notices (ADR 0004 D2).
- `ClientReleaseComplianceTests.swift` and `apps/ClientAppleTests/ThirdPartyNoticeAudit*.swift` audit `Package.swift`, `Packages/VetroTailnet/Package.swift`, and `project.yml` against the bundled notices. `Packages/VetroTailnet/go/capi/notices_test.go` audits `go.mod`.
- `ThirdPartyNoticeAudit` compiles only inside `VetroClientTests`. `VetroClient` production builds exclude all notice audit types and self-build audit tokens (`#148`).
- `ClientAppBootstrap.isRunningUnderTests` and test-only store helpers compile only under `#if DEBUG` in `apps/ClientApple/VetroClientApp.swift`. `SelfHostedDebug` sets `DEBUG` alongside `VETRO_DISABLE_BILLING` in `project.yml` so test hosts stay isolated while Release and SelfHostedRelease omit `DEBUG`.
- `Packages/VetroTailnet/go/capi/notices_test.go` runs `go list` for iOS `arm64` with `build-tags` and fails on any missing or mismatched module.

## Acceptance criteria

- `VetroClient` builds with `CFBundleShortVersionString` `1.0` while `VetroHost` keeps `0.2.0`. The Xcode Cloud setup check and smoke tests pass [criterion:CLIENT-VER-1].
- `apps/ClientApple/PrivacyInfo.xcprivacy` bundles into `VetroClient.app` and declares `CA92.1`, `1C8F.1`, `C617.1`, `3B52.1`, `35F9.1`, `DeviceID`, `UserID`, and zero tracking [criterion:CLIENT-PRIVACY-1].
- Third-Party Licenses lists every linked library with verbatim licence text and zero self-build links. Automated Go and Swift tests fail on any missing dependency [criterion:CLIENT-NOTICES-1].
- Release `VetroClient` archives exclude `ThirdPartyNoticeAudit` symbols, test bootstrap paths (`isRunningUnderTests` and `makeInMemoryStore`), and `VETRO_DISABLE_BILLING` tokens. `DEBUG` builds keep test store isolation [criterion:CLIENT-ISOLATION-1].
- The App Store listing has all 9 languages and stays inside the limits of Apple. It links the Terms of Use and the Privacy Policy of the app. The notes for App Review have 4,000 bytes or fewer [criterion:CLIENT-LISTING-1].

- `scripts/verify-client-release-archive.sh` runs in CI and archives `VetroClient` unsigned. It inspects version `1.0`, exact `PrivacyInfo.xcprivacy`, `ThirdPartyNotices.json`, `nm` symbols, Objective-C selectors, archived `dSYM` symbols, and zero web client, notice-audit, test-bootstrap, self-build, or `DEBUG` test assets.
- The owner runs App Store Connect upload validation after merge. That step requires Apple Developer credentials and App Store Connect access.

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| CLIENT-VER-1 | `client-version-1-0` | `apps/ClientAppleTests/VetroClientSmokeTests.swift` | "VetroClient declares its Bonjour service and version 1.0" |
| CLIENT-VER-1 | `client-release-archive` | `scripts/verify-client-release-archive.sh` | "VetroClient Release archive verified" |
| CLIENT-PRIVACY-1 | `client-privacy-manifest` | `apps/ClientAppleTests/ClientReleaseComplianceTests.swift` | "PrivacyInfo.xcprivacy declares required-reason APIs and zero tracking" |
| CLIENT-PRIVACY-1 | `client-release-archive` | `scripts/verify-client-release-archive.sh` | "VetroClient Release archive verified" |
| CLIENT-NOTICES-1 | `client-third-party-notices` | `apps/ClientAppleTests/ClientReleaseComplianceTests.swift` | "Notices cover SwiftPM dependencies with zero self-build links" |
| CLIENT-NOTICES-1 | `client-notice-audit` | `apps/ClientAppleTests/ClientReleaseComplianceTests.swift` | "The audit of the licenses finds each planted link" |
| CLIENT-NOTICES-1 | `client-go-notices-coverage` | `Packages/VetroTailnet/go/capi/notices_test.go` | "TestThirdPartyNoticesCoverAllLinkedIOSGoModulesAndGoMod" |
| CLIENT-NOTICES-1 | `client-release-archive` | `scripts/verify-client-release-archive.sh` | "VetroClient Release archive verified" |
| CLIENT-ISOLATION-1 | `client-release-audit-isolation` | `scripts/verify-client-release-archive.sh` | "VetroClient Release archive verified" |
| CLIENT-ISOLATION-1 | `client-debug-test-bootstrap` | `apps/ClientAppleTests/ClientReleaseComplianceTests.swift` | "ClientAppBootstrap isolates test stores under DEBUG" |
| CLIENT-LISTING-1 | `store-listing` | `scripts/check-store-listing.py` | "planted_faults" |

## Formal model

- `formal/XcodeCloudReleaseConfig.tla` and `formal/XcodeCloudReleaseConfig.cfg` model Release settings, build numbers, frozen SwiftPM resolution, TestFlight metadata, version `1.0`, privacy manifest, and notices. They also model Release exclusion of `ThirdPartyNoticeAudit` and test bootstrap paths.
- The manifest negative controls set `noticeAuditExcluded' = FALSE` or `testBootstrapExcluded' = FALSE` in `ArchiveRelease`, which violate `ClientReleaseIsolationComplete`.
