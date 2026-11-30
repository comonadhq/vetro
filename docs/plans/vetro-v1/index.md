---
plan: vetro-v1
tier: programme
status: active
home: repo
tracker: none
delegate: off
checkpoints: report
owner-gates: [production merge, hosted migration, money, legal, accounts, secrets, client messages, destructive resets]
execute: none
reviewed: 2026-11-30
terms: [Host, Client, Pairing, Session, Transport Route, Dual-WSS, Predicted Cursor, Vetro Display, Device Group, Entitlement Mode]
---

# Vetro ships as a secure open-source Mac remote control suite

Vetro spans four milestones across macOS 26, iOS 26, three encrypted transports, App Store distribution, and a later E2EE relay plus WebCodecs Client. Each milestone delivers an observable user capability backed by pure Swift 6 packages, official Noise vectors, and parser fuzzing.

## Goal

Goal. Ship Vetro as an open-source, end-to-end encrypted app to control macOS over LAN, Tailscale, and Cloudflare Tunnel.
Decision. Is Vetro ready to ship as a public App Store and GitHub release with fast native control and strong security?
Done when. iPhone and iPad Clients control the macOS Host over all 3 transports at 60 fps on LAN (false today, `apps/` does not exist).

## Scope

- In. Native macOS 26 Host (`ScreenCaptureKit`, `VideoToolbox`, `CGEvent`, `Vetro Display`, menu bar HUD) and iOS/iPadOS 26 Client with trackpad, Mac keyboard, and `Predicted Cursor`.
- In. Drag haptics, physical keyboard and mouse, on-device dictation, iOS 27.1+ foldable poses, Device Groups, and StoreKit 2 plus `VETRO_DISABLE_BILLING`.
- In. Noise across LAN, Tailscale, and BYO Cloudflare Named or Quick Tunnel (`Dual-WSS` + JWKS), notarized DMG, Homebrew Cask, and M4 relay plus WebCodecs PWA.
- Out. Gamified achievements in v1.0, third-party analytics or purchase SDKs, Comonad-paid Cloudflare Tunnel hosting, and bypassing macOS Lock Screen or FileVault.

## Lanes

- a. Core and build configuration. Files. `Package.swift`, `project.yml`, `Config/`, `Sources/CoreProtocol/`, `Sources/CryptoNoise/`, `Sources/RateControl/`, `Sources/TransportCore/`, `.github/`.
- b. macOS Host and adapters. Files. `Sources/NetworkAdapters/`, `Sources/CapturePipeline/`, `Sources/InputEngine/`, `apps/HostMac/`.
- c. iOS and iPadOS Client. Files. `apps/ClientApple/`.
- d. Release and documentation. Files. `docs/`, `scripts/`.
- e. Cloud Pro relay and Web Client. Files. `services/relay/`, `apps/ClientWeb/`.

## Decisions

| # | Kind | Decision | Rejected | Door | Settled | Record |
|---|---|---|---|---|---|---|
| D1 | goal | Project brand is `Vetro` under `comonadhq/vetro` with MIT license and clean-room docs | Apache-2.0 or copyleft | two-way | user R1 | plan |
| D2 | tech | Pairing uses single-use 2-min `Noise_IKpsk2` (SAS required on manual Pairing only); reconnects use pinned `Noise_IK` | Persisting PSKs and forcing SAS on QR | one-way | user R2 | ADR 0001 D1 |
| D3 | tech | LAN and Tailscale use Direct QUIC; Cloudflare Named and opt-in Quick Tunnels use Dual-WSS with JWKS check | Single WebSocket over tunnel | one-way | user R1 | ADR 0002 D2 |
| D4 | tech | Pure Swift 6 core packages stay separate from OS adapters and run strict lint and fuzz gates | Monolithic Xcode target | one-way | user R1 | ADR 0003 D1 |
| D5 | rule | Native apps require macOS 26+ and iOS/iPadOS 26+, with foldable poses on iOS 27.1+ via an iOS 26 adapter | macOS 15 and iOS 18 baseline | one-way | user R1 | ADR 0005 D3 |
| D6 | goal | v1.0 (M1 to M3) ships full control loop and 3 BYO transports; Widgets, Siri, Relay, and PWA ship in M4 | Widgets or Cloud Pro in v1.0 | two-way | user R1 | plan |
| D7 | rule | Free allows 1 LAN Host (downgrades stay read-only); Personal ($24.99/yr or $49.99 once) unlocks BYO remote and Device Groups; Cloud Pro ($7.99/2 or $14.99/5 Macs) ships in M4 | Deleting pairings on lapse or bundling relay in Lifetime | one-way | user R2 | ADR 0005 D1 |
| D8 | tech | Managed Cloud Pro tunnels in M4 use a Comonad open-source E2EE relay instead of Comonad Cloudflare accounts | $4.50/tunnel Cloudflare Tunnels for Platforms | one-way | user R1 | ADR 0005 D2 |
| D9 | rule | `VETRO_DISABLE_BILLING` unlocks local, BYO, and self-hosted relay features only; Comonad relay nodes require Cloud Pro; App Store binaries omit self-build links | Free Comonad relay quota for self-builds | one-way | user R2 | ADR 0004 D2 |
| D10 | tech | Generate `apps/Vetro.xcodeproj` with XcodeGen (`project.yml`) next to SwiftPM core packages | Hand-edited `.xcodeproj` | two-way | user R1 | plan |
| D11 | rule | Ship manual Pairing, Connection Check, Input Check, Predicted Cursor, no-Return dictation, and `releaseAllInputs()` on disconnect | QR-only Pairing and host-only pointer | two-way | user R2 | plan |
| D12 | rule | Reject a second distinct Client with `.hostBusy` (same-key reconnect preempts stale stream); missing Accessibility falls back to forced view-only; record M3 App Review video | Silent hijacking or killing view-only stream | two-way | user R2 | plan |

## Milestones

### M1 Local Network Native MVP

State. now
Demo. An iPhone or iPad pairs with the macOS Host on Wi-Fi and controls macOS at 60 fps under 25 ms with a Predicted Cursor.
Proof. `swift test -Xswiftc -warnings-as-errors && xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroHost -destination 'platform=macOS' && xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroClient -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`
Depends on. None.
Blocks.
- B01 Build macOS 26 Host engine, XcodeGen scaffold, Bonjour QUIC, capture, and input injection. Lane. b. Brief. B01.md.
- B02 Build iOS/iPadOS 26 Client workspace, Predicted Cursor, trackpad/keyboard/mouse, foldable poses, Device Groups, and StoreKit seam. Lane. c. Depends on. B01. Brief. B02.md.

### M2 Tailscale and BYO Cloudflare Tunnel Engine

State. next
Demo. An iPhone switches from Wi-Fi to cellular and reconnects over Tailscale QUIC or BYO Cloudflare Tunnel Dual-WSS without stalling clicks.
Proof. `swift test -Xswiftc -warnings-as-errors --filter TransportIntegration`
Depends on. M1.
Blocks.
- B03 Build Tailscale LocalAPI discovery, loopback Dual-WSS, cloudflared Named and opt-in Quick Tunnel supervisor, Cloudflare Access JWKS check, and Connection Check UI. Lane. b. Brief. stub.
- B04 Wire automatic failover (`LAN -> Tailscale -> Cloudflare`), cancelled-probe safety, Dual-WSS control-drop teardown, and adaptive tunnel congestion recovery. Lane. c. Depends on. B03. Brief. stub.

### M3 Power Features, Headless Mode, and v1.0 Public Release

State. later
Demo. A user controls a headless Mac mini over cellular with Vetro Display, audio, dictation, clipboard/file drop, and signed App Store and DMG builds.
Depends on. M2.
Blocks.
- B05 Add Vetro Display (`CGVirtualDisplay`), multi-monitor switcher, Focus window, system audio, on-device Speech dictation, clipboard, file drop, and Mac app shortcut bar. Lane. b. Brief. stub.
- B06 Complete security audit, Developer ID notarized DMG, Homebrew Cask, SLSA provenance, StoreKit 2 verification, and two-device App Review video. Lane. d. Depends on. B05. Brief. stub.
Fog. Exact `CGVirtualDisplay` HiDPI mode matrix on macOS 26/27 and App Store localized price display copy.

### M4 Cloud Pro E2EE Relay, OS Surfaces, and WebCodecs Client

State. later
Demo. A user connects over a Comonad E2EE relay (Cloud Pro) from Widgets, Control Center, Siri, or a Safari 26+ WebCodecs Client.
Depends on. M3.
Blocks.
- B07 Build open-source Comonad E2EE relay (QUIC + Dual-WSS with idle slot reclamation) and Cloud Pro 2-Mac and 5-Mac subscriptions. Lane. e. Brief. stub.
- B08 Add Widgets, Control Center controls, Siri Shortcuts, and Safari 26+ WebCodecs browser Client. Lane. e. Depends on. B07. Brief. stub.
Fog. Multi-region VPS relay topology, App Intents widget refresh budget, and Android Chrome WebCodecs HEVC fallback matrix.

## Not yet specified

- Exact `CGVirtualDisplay` HiDPI mode presets for headless Mac mini setups on macOS 26/27.
- Launch-week early-bird Lifetime price window and promotional code mechanics.
- M4 multi-region VPS provider, Go versus Rust implementation, and idle relay slot timeout.
- M4 App Intents, Control Center toggle set, and Wake-on-LAN versus signed-in Mac boundaries.

## Premises

- P1. `Network.framework` QUIC (`NWProtocolQUIC`) works reliably across local Wi-Fi and Tailscale WireGuard (`100.x.y.z`) on macOS 26 and iOS 26. Falsifier. QUIC handshake fails or stalls over Tailscale DERP in B03 testing, requiring Dual-WSS fallback on Tailscale.
- P2. Dual-WSS (`/v1/ws/control` and `/v1/ws/media`) with a single-frame drop queue keeps click latency under 80 ms over `cloudflared`. Falsifier. p95 click-to-ack latency exceeds 120 ms under 2 percent simulated loss in B04 testing.
- P3. GitHub Actions provides a macOS 26 runner image before `HostMac` and `ClientApple` app tests run in CI. Falsifier. `runs-on: macos-26` fails on GitHub Actions, requiring a self-hosted Apple Silicon runner for app builds.
- P4. App Store Review approves the iOS Client under Guideline 4.2.7 and Guideline 3.1.1 when LAN pairing leads onboarding and self-build links stay outside the binary. Falsifier. App Review rejects the binary on 4.2.7 or 3.1.1 despite the two-device demo video.
- P5. Real-hardware LAN verification (Xcode 27.2, macOS 27.2.1, iOS 27.2) confirms 60 fps and sub-25ms p95 input latency for M1 exit. Falsifier. Recorded two-device LAN trace shows p95 input-to-photon latency above 25 ms.

## Gates

- migrate callers then delete legacy APIs. n/a. Greenfield repository with no legacy callers to migrate.
- exhaust the design space. n/a. Transport, crypto, and billing architectures settled across ADRs 0001 to 0005.

## Unresolved questions

1. Should `Vetro Display` default to matching the connected phone aspect ratio instead of a fixed 16:10 Retina preset? Recommended. Match the connected Client viewport aspect ratio by default with a 16:10 override, because phone-proportioned desktops stay readable without shrinking 5K text (principle experience-first). Rejected. Fixed 16:10 only, which leaves letterbox bars on phones. Binds. B05. Decide by. M3.
2. Should v1.0 launch include a timed early-bird Lifetime offer (such as $19.99 for launch week before $49.99)? Recommended. Offer a dated 7-day early-bird Lifetime price to reward early supporters while honoring their unlock permanently, because launch-week conversion concentrates on early adopters (principle experience-first). Rejected. Static $49.99 from day one, which lowers launch-week urgency. Binds. B06. Decide by. M3.
3. Should the M4 Comonad E2EE relay use Rust (`quinn` + `tokio-tungstenite`) instead of Go? Recommended. Use Rust for predictable memory ceilings and zero GC tail latency on high-throughput video relays (principle foundational-thinking). Rejected. Go, which builds faster but adds GC pause variance at high concurrency. Binds. B07. Decide by. M4.
