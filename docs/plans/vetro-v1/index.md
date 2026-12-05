---
plan: vetro-v1
tier: programme
status: active
home: repo
tracker: none
delegate: on
checkpoints: report
owner-gates: [production merge, hosted migration, money, legal, accounts, secrets, client messages, destructive resets]
execute: none
reviewed: 2026-12-05
terms: [Host, Client, Pairing, Session, Transport Route, Dual-WSS, Predicted Cursor, Vetro Display, Focus Window, Device Group, Entitlement Mode, Tailnet Node, Remote Setup]
---

# Vetro ships as a secure open-source Mac remote control suite

Vetro spans four milestones across macOS 26, iOS 26, three encrypted transports, App Store distribution, and a later E2EE relay plus WebCodecs Client. Each milestone delivers an observable user capability backed by pure Swift 6 packages, official Noise vectors, and parser fuzzing.

## Goal

Goal. Ship Vetro as an open-source, end-to-end encrypted app to control macOS over LAN, Tailscale, and Cloudflare Tunnel.
Decision. Is Vetro ready to ship as a public App Store and GitHub release with fast native control and strong security?
Done when. iPhone and iPad Clients control the macOS Host over all 3 transports at 60 fps on LAN (false today, M3 remains).

## Scope

- In. Native macOS 26 Host (`ScreenCaptureKit`, `VideoToolbox`, `CGEvent`, `Vetro Display`, menu bar HUD) and iOS/iPadOS 26 Client with trackpad, Mac keyboard, and `Predicted Cursor`.
- In. Drag haptics, physical keyboard and mouse, on-device dictation, iOS 27.1+ foldable poses, Device Groups, and StoreKit 2 plus `VETRO_DISABLE_BILLING`.
- In. Noise across LAN, Tailscale, and BYO Cloudflare Named or Quick Tunnel (`Dual-WSS` + JWKS), notarized DMG, Homebrew Cask, and M4 relay plus WebCodecs PWA.
- Out. Gamified achievements in v1.0, third-party analytics or purchase SDKs, Comonad-paid Cloudflare Tunnel hosting, and bypassing macOS Lock Screen or FileVault.

## Lanes

- a. Core and build configuration. Files. `Package.swift`, `project.yml`, `Config/`, `Sources/CoreProtocol/`, `Sources/CryptoNoise/`, `Sources/RateControl/`, `Sources/TransportCore/`, `.github/`.
- b. macOS Host and adapters. Files. `Sources/NetworkAdapters/`, `Sources/CapturePipeline/`, `Sources/InputEngine/`, `Sources/VirtualDisplaySPI/`, `Sources/VirtualDisplayRuntime/`, `apps/HostMac/`.
- c. iOS and iPadOS Client. Files. `apps/ClientApple/`.
- d. Release and documentation. Files. `docs/`, `scripts/`.
- e. Tunnels relay and Web Client. Files. `services/relay/`, `apps/ClientWeb/`.

## Decisions

| # | Kind | Decision | Rejected | Door | Settled | Record |
|---|---|---|---|---|---|---|
| D1 | goal | Project brand is `Vetro` under `comonadhq/vetro` with MIT license and clean-room docs | Apache-2.0 or copyleft | two-way | user R1 | plan |
| D2 | tech | Pairing uses single-use 2-min `Noise_IKpsk2` (SAS required on manual Pairing only); reconnects use pinned `Noise_IK` | Persisting PSKs and forcing SAS on QR | one-way | user R2 | ADR 0001 D1 |
| D3 | tech | LAN and Tailscale use Direct QUIC; Cloudflare Named and opt-in Quick Tunnels use Dual-WSS with JWKS check | Single WebSocket over tunnel | one-way | user R1 | ADR 0002 D2 |
| D4 | | Graduated to ADR 0003 D1 | | | | |
| D5 | rule | Native apps require macOS 26+ and iOS/iPadOS 26+, with foldable poses on iOS 27.1+ via an iOS 26 adapter | macOS 15 and iOS 18 baseline | one-way | user R1 | ADR 0005 D3 |
| D6 | goal | v1.0 (M1 to M3) ships full control loop and 3 BYO transports; Widgets, Siri, Relay, and PWA ship in M4 | Widgets or Cloud Pro in v1.0 | two-way | user R1 | plan |
| D7 | | Superseded by D16 | | | | |
| D8 | | Graduated to ADR 0005 D2 | | | | |
| D9 | rule | `VETRO_DISABLE_BILLING` unlocks local, BYO, and self-hosted relay features only; Comonad relay nodes require Cloud Pro; App Store binaries omit self-build links | Free Comonad relay quota for self-builds | one-way | user R2 | ADR 0004 D2 |
| D10 | tech | Generate `apps/Vetro.xcodeproj` with XcodeGen (`project.yml`) next to SwiftPM core packages | Hand-edited `.xcodeproj` | two-way | user R1 | plan |
| D11 | rule | Ship manual Pairing, Connection Check, Input Check, Predicted Cursor, no-Return dictation, and `releaseAllInputs()` on disconnect | QR-only Pairing and host-only pointer | two-way | user R2 | plan |
| D12 | rule | Reject a second distinct Client with `.hostBusy` (same-key reconnect preempts stale stream); missing Accessibility falls back to forced view-only; record M3 App Review video | Silent hijacking or killing view-only stream | two-way | user R2 | plan |
| D13 | tech | Ship `VetroHost` via SemVer tag GitHub Releases with `Sparkle` 2 EdDSA `appcast.xml`, SLSA provenance, `comonadhq/homebrew-tap` Cask, version footer, and `SMAppService` startup toggle | Manual DMG checks, in-repo Cask, or canary-on-main | one-way | user R1 | ADR 0006 D1 |
| D14 | tech | Create `Vetro Display` via runtime-checked `CGVirtualDisplay` shim behind physical fallback, matching Client viewport aspect by default with 16:10 Retina override | Fixed 16:10 only or hard-linked private symbols | one-way | user R1 | ADR 0007 D1 |
| D15 | | Graduated to ADR 0007 D2 | | | | |
| D16 | rule | Free gives 1 Host over the local network or Tailscale, and the Client Tailnet Node runs on Free for that Host. A lapse keeps each Pairing, and each extra Host stays read-only | Free on the local network only | one-way | user R1 | ADR 0010 D1 |
| D17 | rule | Personal costs $15.99 a year or $39.99 once, for unlimited Hosts on the local network and Tailscale, Device Groups and the own Cloudflare Tunnel of the user | $24.99 a year or $49.99 once | one-way | user R1 | ADR 0010 D2 |
| D18 | rule | A Tunnels plan costs $9.99 a month for all of Personal, plus one-click tunnels through the Comonad E2EE relay, for unlimited Hosts. It ships in M4, never in the one-time purchase, and replaces Cloud Pro in D6, D9 and ADR 0005 D2 | Cloud Pro at $7.99 for 2 Macs or $14.99 for 5 Macs | one-way | user R1 | ADR 0010 D3 |
| D19 | rule | The Tunnels plan is one higher tier that holds all of Personal, not an add-on | An add-on that needs Personal first | one-way | user R1 | ADR 0010 D4 |

## Milestones

### M1 Local Network Native MVP

State. exited
Demo. An iPhone or iPad pairs with the macOS Host on Wi-Fi and controls macOS at 60 fps under 25 ms with a Predicted Cursor.

### M2 Tailscale and BYO Cloudflare Tunnel Engine

State. exited
Demo. An iPhone switches from Wi-Fi to cellular and reconnects over Tailscale QUIC or BYO Cloudflare Tunnel Dual-WSS without stalling clicks.

### M3 Power Features, Headless Mode, and v1.0 Public Release

State. now
Demo. A user controls a headless Mac mini over cellular with Vetro Display, audio, dictation, clipboard/file drop, and signed App Store and DMG builds.
Proof. `swift test -Xswiftc -warnings-as-errors && xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroHost -destination 'platform=macOS' -parallel-testing-enabled NO && xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroClient -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -parallel-testing-enabled NO`
Depends on. M2.
Blocks.
- B05 Add Vetro Display (`CGVirtualDisplay`), multi-monitor switcher, Focus Window, system audio, on-device Speech dictation, clipboard, file drop, and Mac app shortcut bar. Lane. b. Brief. B05.md.
- B10 Sign in to Tailscale on the Host with a Tailnet Node and pair remote Clients from one QR. Lane. b. Brief. B10.md.
- B11 Give Free one Mac over Tailscale, set the new Personal prices, and name the Tunnels plan. Lane. c. Depends on. B10. Brief. B11.md.
- B12 Give each Client and Host screen the approved look, with a workspace deck, a Client Settings sheet and a Host Settings window. Lane. c. Brief. B12.md.
- B06 Complete pre-release security audit, tagged v1.0.0 notarization run with owner secrets, StoreKit 2 verification, and two-device App Review video. Lane. d. Depends on. B05, B10, B11, B12. Brief. stub.

### M4 Tunnels Plan E2EE Relay, OS Surfaces, and WebCodecs Client

State. later
Demo. A user connects over a Comonad E2EE relay (Tunnels plan) from Widgets, Control Center, Siri, or a Safari 26+ WebCodecs Client.
Depends on. M3.
Blocks.
- B07 Build the open-source Comonad E2EE relay (QUIC + Dual-WSS, idle slot reclamation) and sell the Tunnels plan at $9.99 a month. Lane. e. Brief. stub.
- B08 Add Widgets, Control Center controls, Siri Shortcuts, and Safari 26+ WebCodecs browser Client. Lane. e. Depends on. B07. Brief. stub.
Fog. Multi-region VPS relay topology, App Intents widget refresh budget, and Android Chrome WebCodecs HEVC fallback matrix.

## Not yet specified

- Launch-week early-bird Lifetime price window and promotional code mechanics.
- M4 multi-region VPS provider, Go versus Rust implementation, and idle relay slot timeout.
- M4 App Intents, Control Center toggle set, and Wake-on-LAN versus signed-in Mac boundaries.

## Premises

- P1. `Network.framework` QUIC (`NWProtocolQUIC`) works reliably across local Wi-Fi and Tailscale WireGuard (`100.x.y.z`) on macOS 26 and iOS 26. Falsifier. QUIC handshake fails or stalls over Tailscale DERP in B03 testing, requiring Dual-WSS fallback on Tailscale.
- P2. Dual-WSS (`/v1/ws/control` and `/v1/ws/media`) with a single-frame drop queue keeps click latency under 80 ms over `cloudflared`. Falsifier. p95 click-to-ack latency exceeds 120 ms under 2 percent simulated loss in B04 testing or in the live `cloudflared` walkthrough tracked in `#27`.
- P3. GitHub Actions provides a macOS 26 runner image before `HostMac` and `ClientApple` app tests run in CI. Falsifier. `runs-on: macos-26` fails on GitHub Actions, requiring a self-hosted Apple Silicon runner for app builds.
- P4. App Store Review approves the iOS Client under Guideline 4.2.7 and Guideline 3.1.1 when LAN pairing leads onboarding and self-build links stay outside the binary. Falsifier. App Review rejects the binary on 4.2.7 or 3.1.1 despite the two-device demo video.
- P5. Real-hardware LAN verification (Xcode 27.2, macOS 27.2.1, iOS 27.2) confirms 60 fps and sub-25ms p95 input latency for M1 exit. Falsifier. Recorded two-device LAN trace shows p95 input-to-photon latency above 25 ms.

## Gates

- exhaust the design space. n/a. Transport, crypto, billing, virtual display and Tailnet Node architectures settled across ADRs 0001 to 0008.

## Unresolved questions

1. Should v1.0 launch include a timed early-bird Lifetime offer (such as $19.99 for launch week before $39.99)? Recommended. Offer a dated 7-day early-bird Lifetime price to reward early supporters while honoring their unlock permanently, because launch-week conversion concentrates on early adopters (principle experience-first). Rejected. Static $39.99 from day one, which lowers launch-week urgency. Binds. B06. Decide by. M3.
2. Should the M4 Comonad E2EE relay use Rust (`quinn` + `tokio-tungstenite`) instead of Go? Recommended. Use Rust for predictable memory ceilings and zero GC tail latency on high-throughput video relays (principle foundational-thinking). Rejected. Go, which builds faster but adds GC pause variance at high concurrency. Binds. B07. Decide by. M4.
