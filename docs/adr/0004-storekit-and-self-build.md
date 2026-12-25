# 0004. App Store builds use StoreKit 2 while self-builds disable billing with one compile flag

Status: Accepted
Date: 2026-11-30
Supersedes: none
Amends: none
Amended by: 0014

## Context

Vetro is MIT-licensed open-source software. Apple Developer signing, notarization, and App Store maintenance carry real costs. At the same time, technical users want the freedom to audit and compile the app from source without paywalls or external license servers.

## Decisions

### D1. StoreKit 2 gates paid App Store features and VETRO_DISABLE_BILLING unlocks self-builds

The macOS Host stays free in every distribution. Official iOS and iPadOS App Store builds verify entitlements on-device with StoreKit 2 and zero third-party billing SDKs. Setting `-DVETRO_DISABLE_BILLING` compiles `EntitlementMode.buildDefault` as `.selfBuilt` with all features unlocked.

### D2. App Store binaries omit external self-build links

Self-build documentation lives in `docs/self-building.md` in the GitHub repository. App Store binary UI and metadata contain no links or text pointing to free external builds to comply with Apple Guideline 3.1.1 and Guideline 4.2.7.

> Amended 2026-12-24: The Client names one address, `vetro.comonad.co.uk/mac`, and sends it to a Mac through the share sheet. It downloads the free Mac app, and no self-build. The page behind it and the privacy page link no guide and no source. The Client still names and links no self-build.

## Domain and effects

Terms. Entitlement Mode, Host, Client

```domain
context Protocol
agg  Entitlement @ Sources/CoreProtocol/EntitlementMode.swift: EntitlementMode
inv  ENT1 Entitlement: VETRO_DISABLE_BILLING compiles to selfBuilt with zero subscription gate
step checkEntitlement : EntitlementMode -> boolean
law  L1 ENT1 self-build flag disables subscription check   check: tsc
rung R2
```

## Consequences

- App Store buyers fund ongoing maintenance with automatic updates.
- Open-source users compile unlocked personal binaries with one documented flag and zero telemetry.
- App Store Review stays clean under Guideline 3.1.1.

## Alternatives considered

- Use RevenueCat or a custom license server. Rejected because third-party purchase SDKs and license check-ins break Vetro's zero-tracking privacy model.
