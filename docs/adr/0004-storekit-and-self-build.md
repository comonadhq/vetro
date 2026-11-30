# ADR 0004: Paid App Store Subscription with Transparent Self-Build Flag

## Status

Accepted

## Context

Vetro is MIT-licensed open-source software. Apple Developer signing, notarization, and App Store maintenance carry real costs. At the same time, technical users want the freedom to audit and compile the app from source without paywalls.

## Decision

1. Keep the macOS host app free in all distributions (notarized DMG, Homebrew Cask, and source).
2. Offer the official iOS and iPadOS App Store build as a paid app using on-device StoreKit 2 subscriptions, with zero third-party billing or analytics SDKs.
3. Gate StoreKit checks behind a single compile-time Swift condition, `VETRO_DISABLE_BILLING`. When set, the app compiles without StoreKit gating and runs fully unlocked for self-builders.
4. Document the exact self-build steps in `docs/self-building.md` in the GitHub repository.
5. Keep self-build links and external-bypass text out of the App Store binary UI and metadata. This preserves compliance with Apple Guideline 3.1.1 and Guideline 4.2.7.

## Consequences

- App Store buyers get automatic updates and fund maintenance cleanly.
- Open-source users can inspect, compile, and run Vetro on their own devices with one documented flag and zero telemetry.
- App Store Review stays clean with no external payment steering inside the shipped binary.
