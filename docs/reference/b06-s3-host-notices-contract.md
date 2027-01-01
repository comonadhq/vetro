# B06/S3 Host Third-Party Notices Contract

This document records the facts of `#138` in `B06/S3`.
It maps each Host notice criterion to automated tests, DMG checks, and the formal model.
The plan in `docs/plans/vetro-v1/B06.md` records the decisions of this block.

## Bundled Host notices

- `project.yml` copies `apps/HostMac/Resources/ThirdPartyNotices.json` into `VetroHost.app/Contents/Resources/ThirdPartyNotices.json`.
- The catalog holds verbatim license text for `Vetro for Mac`, Noise Protocol Framework, and the Go `1.27.4` runtime.
- It also holds verbatim text for all 30 `GOOS=darwin` Go modules, `Sparkle` `2.10.1`, and optional `cloudflared` `2026.11.2`. It names the optional model Qwen3-4B with its Apache licence.
- The catalog lists the 66 `go.mod` modules that macOS builds do not link.
- `Packages/VetroTailnet/go/capi/notices_test.go` checks `GOOS=darwin` on `arm64` against `go.mod`, upstream license files, `project.yml`, `Config/Package.resolved`, and `Sources/NetworkAdapters/CloudflaredBinaryProvider.swift`.
- `apps/HostMacTests/HostThirdPartyNoticesTests.swift` checks the bundled JSON against the repo catalog, embedded `Sparkle.framework`, and `CloudflaredBinaryArtifact.pinnedDefault()`.
- StoreKit Client notice checks and App Store Guideline 3.1.1 rules in `apps/ClientApple/` stay unchanged.

## Host Settings display

- `apps/HostMac/UI/Settings/GeneralPane.swift` shows an `Open-Source Licenses` section for `Vetro for Mac`, Noise Protocol Framework, and `Third-Party Licenses`.
- `apps/HostMac/UI/Settings/HostThirdPartyNoticesSheet.swift` shows all bundled notices by category, filters by query, and displays selectable verbatim license text.
- `apps/HostMac/UI/Settings/HostSettingsPane.swift` maps license keywords to `General`.

## DMG and Sparkle ZIP output

- `scripts/package-host-dmg.sh` stages artifacts in a temporary directory and runs `scripts/package-host-notices.py` before code signature creation or output replacement.
- `scripts/package-host-notices.py` validates the Settings JSON schema, exact `GOOS=darwin` Go modules, and full upstream licenses for Go, `Sparkle`, and `cloudflared`, and fails on missing references.
- It writes `THIRD-PARTY-NOTICES.txt` into `VetroHost.app/Contents/Resources/THIRD-PARTY-NOTICES.txt` before archive creation, and `scripts/package-host-dmg.sh` copies that file to the DMG root.
- `scripts/verify-host-dmg-packaging.sh` checks positive DMG and ZIP outputs under Apple Python 3.9.
- It also checks negative controls for missing schema fields, missing references, missing `certstore`, duplicate `hujson`, and edited `Sparkle` or `cloudflared` licenses.

## Acceptance criteria

- Bundled Host notices match the Go runtime, all 30 `GOOS=darwin` Go modules, `Sparkle`, and optional `cloudflared`. Host Settings displays them cleanly [criterion:HOST-NOTICES-1].
- `VetroHost.app`, the Sparkle ZIP, and the DMG include complete third-party notices. The package script stops if notices are absent, duplicated, or truncated [criterion:HOST-NOTICES-DMG-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| HOST-NOTICES-1 | `host-go-notices-coverage` | `Packages/VetroTailnet/go/capi/notices_test.go` | "TestThirdPartyNoticesCoverAllLinkedDarwinGoModulesSparkleAndCloudflared" |
| HOST-NOTICES-1 | `host-third-party-notices` | `apps/HostMacTests/HostThirdPartyNoticesTests.swift` | "Bundled Host notices match repo catalog, Sparkle, and cloudflared" |
| HOST-NOTICES-1 | `host-notices-laws` | `apps/HostMacTests/HostThirdPartyNoticesTests.swift` | "Host notice filtering and loader obey identity and error boundaries" |
| HOST-NOTICES-1 | `host-settings-notices-ui` | `apps/HostMacTests/HostThirdPartyNoticesTests.swift` | "Host Settings General pane and notices sheet display notices" |
| HOST-NOTICES-DMG-1 | `host-dmg-notices` | `scripts/verify-host-dmg-packaging.sh` | "VetroHost Release settings, SemVer DMG/ZIP packaging, Sparkle appcast, Homebrew Cask, and workflow verified." |

## Formal model

- `formal/HostThirdPartyNotices.tla` and `formal/HostThirdPartyNotices.cfg` check bundled Settings JSON reads and fail-closed DMG and ZIP completeness.
- Negative controls drop `Sparkle`, `darwinGoModulesCovered`, or `dmgHasText` in `PackageArtifacts`, or drop `appBundleHasJSON` in `OpenSettingsNotices`.
