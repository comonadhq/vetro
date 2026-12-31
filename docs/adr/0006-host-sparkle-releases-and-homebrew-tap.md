# 0006. Vetro Host ships signed Sparkle 2 updates, SLSA provenance, and a dedicated Homebrew tap

Status: Accepted
Date: 2026-12-02
Ticket: #16
Supersedes: none
Amends: none

## Context

`VetroHost` injects pointer and keyboard events through `CGEvent`, so macOS App Sandbox blocks distribution in the Mac App Store. `VetroClient` receives automatic upgrades through TestFlight and the App Store. `VetroHost` currently ships only a local Developer ID DMG script with hardcoded version `0.1.0`, no updater, no SLSA provenance, and no Homebrew Cask. Testers and end users need verified one-click updates and reproducible installs outside the App Store.

## Decisions

### D1. Vetro Host embeds Sparkle 2 with an EdDSA-signed multi-channel appcast on GitHub Releases

`VetroHost` embeds `Sparkle` 2 and verifies update archives with an Ed25519 public key (`SUPublicEDKey`). It reads an HTTPS `appcast.xml` from a shared `appcast` GitHub Release. Stable releases omit `<sparkle:channel>`. Prerelease tags publish on the `beta` channel and keep the latest stable item intact. Self-hosted configs clear Sparkle settings. Builds in unit tests or without a valid HTTPS feed URL and 32-byte Ed25519 key keep `Sparkle` inactive.

> Amended 2026-12-14: GitHub Immutable Releases blocks asset overwrites on the shared `appcast` GitHub Release. `VetroHost` now reads its Sparkle 2 feed from `https://vetro.comonad.co.uk/appcast.xml` through `VETRO_SPARKLE_FEED_URL`. The website route `apps/website/src/app/appcast.xml/route.ts` serves signed XML from `https://raw.githubusercontent.com/comonadhq/vetro/refs/heads/sparkle-appcast/appcast.xml`. The release workflow reads the current feed from `refs/heads/sparkle-appcast`, with a one-time fallback to the legacy `appcast` release. It publishes `dist/appcast.xml` to the orphan `sparkle-appcast` branch through `scripts/publish-host-appcast-branch.sh` to avoid colliding with the legacy `appcast` git tag. Versioned `v*` GitHub Releases keep GitHub Immutable Releases active and attach `dist/appcast.xml` as an immutable snapshot asset.

> Amended 2026-12-31: The `appcast.xml` feed served over HTTPS by `apps/website/src/app/appcast.xml/route.ts` is unsigned XML. Sparkle 2 verifies each downloaded update archive (`.zip`) with `SUPublicEDKey` against the archive's `sparkle:edSignature` Ed25519 signature, not a signature over the XML feed itself. Keep docs and website copy aligned with that distinction (`docs/reference/b06-s6-release-security-audit.md` finding 13).

### D2. SemVer tags drive CI signing, notarization, SLSA provenance, and comonadhq/homebrew-tap Cask updates

Pushing a `v*` tag triggers `.github/workflows/release-host-dmg.yml` with serialized concurrency. That workflow derives `MARKETING_VERSION`, a monotonic integer `CURRENT_PROJECT_VERSION`, and prerelease status from the tag. The release script signs nested `Sparkle.framework` XPC services and helpers inside out with Hardened Runtime, preserved entitlements, and secure timestamps. It notarizes and staples `VetroHost.app`, then builds the final `.zip` and `.dmg`. It notarizes and staples the `.dmg`, then computes final signatures and hashes. GitHub Actions attaches SLSA provenance (`actions/attest@v4`) before release publication. It updates `Casks/vetro-host.rb` on stable tags and `Casks/vetro-host@beta.rb` on prerelease tags in `comonadhq/homebrew-tap`.

## Domain and effects

Terms. Host, Client, Entitlement Mode

```domain
context Host
agg  HostReleasePolicy @ apps/HostMac/Updates/HostUpdatePolicy.swift: HostUpdateAvailability
inv  REL1 HostReleasePolicy: Sparkle starts only outside tests with an HTTPS SUFeedURL and 32-byte Ed25519 SUPublicEDKey
inv  REL2 HostReleasePolicy: SemVer tags produce monotonic build numbers and beta appcast publishes keep stable entries intact
cap  SparkleUpdatePort [network] @ apps/HostMac/Updates/HostUpdateController.swift: checkForUpdates(read)
cap  LaunchAtStartupPort [env] @ apps/HostMac/Updates/HostLaunchAtStartupController.swift: setEnabled(write)
step parseUpdateConfiguration : string -> HostUpdateAvailability
step checkForUpdates : HostUpdateAvailability -> Eff<SparkleUpdatePort.checkForUpdates, never, void>
step setLaunchAtStartup : boolean -> Eff<LaunchAtStartupPort.setEnabled, LaunchAtStartupError, HostLaunchAtStartupStatus>
flow configureHostRelease = parseUpdateConfiguration >=> checkForUpdates
law  L1 REL1 invalid or missing Sparkle feed or key keeps updater inactive   check: tsc
law  L2 REL2 SemVer tags yield monotonic builds and beta appcast keeps stable entries   check: tsc
law  L3 LaunchAtStartupPort startup toggle maps approval and registration failures cleanly   check: tsc
rung R2
```

## Consequences

- Mac users receive verified one-click `VetroHost` updates and can install through GitHub Releases or `brew install --cask comonadhq/tap/vetro-host`.
- Self-built and test binaries run with zero network update checks and zero Sparkle configuration prompts when `SUPublicEDKey` is unset.
- Repository owners must add Developer ID, Apple notarization, Sparkle EdDSA, and Homebrew tap secrets in GitHub Actions once before the first tagged release.

## Alternatives considered

- Lightweight manual GitHub Releases version check without `Sparkle` 2. Rejected because users must download and drag `VetroHost.app` manually on every release.
- Store `Casks/vetro-host.rb` inside `comonadhq/vetro`. Rejected because Homebrew taps clone the full source repository on install.
- Publish a canary prerelease on every merge to `main`. Rejected because Apple notarization on every merge adds release churn and queue latency.
