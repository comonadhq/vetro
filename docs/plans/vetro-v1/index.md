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
reviewed: 2026-12-06
terms: [Host, Client, Pairing, Session, Transport Route, Dual-WSS, Predicted Cursor, Vetro Display, Focus Window, Device Group, Entitlement Mode, Tailnet Node, Remote Setup]
---

# Vetro ships as a secure open-source Mac remote control suite

Vetro spans four milestones across macOS 26, iOS 26, three encrypted transports, App Store distribution, and a later E2EE relay plus WebCodecs Client. Pure Swift 6 packages, official Noise vectors, and parser fuzzing back each milestone.

## Goal

Goal. Ship Vetro as an open-source, end-to-end encrypted app to control macOS over LAN, Tailscale, and Cloudflare Tunnel.
Decision. Is Vetro ready to ship as a public App Store and GitHub release with fast native control and strong security?
Done when. iPhone and iPad Clients control the macOS Host over all 3 transports at 60 fps on LAN (false today, M3 remains).

## Scope

- In. Native macOS 26 Host (`ScreenCaptureKit`, `VideoToolbox`, `CGEvent`, `Vetro Display`, menu bar HUD) and iOS/iPadOS 26 Client with trackpad, Mac keyboard, and `Predicted Cursor`.
- In. Drag haptics, physical keyboard and mouse, on-device dictation, iOS 27.1+ foldable poses, Device Groups, and StoreKit 2 plus `VETRO_DISABLE_BILLING`.
- In. Noise across LAN, Tailscale, and BYO Cloudflare Named or Quick Tunnel (`Dual-WSS` + JWKS), notarized DMG, Homebrew Cask, and M4 relay plus WebCodecs PWA.
- In. Gate health, Mac keep-awake, lock, sleep and care, Mac trackpad gestures, VoiceOver, nine languages, app rename, 1.0 manifest/notices and lower battery use (B13 to B16, B19, D21).
- Out. Gamified achievements in v1.0, third-party analytics or purchase SDKs, Comonad-paid Cloudflare Tunnel hosting, and bypassing macOS Lock Screen or FileVault.
- Out. Wake, the Lock Screen probe and the #63 unlock in v1.0. B18 in M4 holds them (D21).

## Lanes

- a. Core and build configuration. Files. `Package.swift`, `project.yml`, `Config/`, `Sources/CoreProtocol/`, `Sources/CryptoNoise/`, `Sources/RateControl/`, `Sources/TransportCore/`, `.github/`, `Packages/VetroTailnet/`, `formal/`.
- b. macOS Host and adapters. Files. `Sources/NetworkAdapters/`, `Sources/CapturePipeline/`, `Sources/InputEngine/`, `Sources/VirtualDisplaySPI/`, `Sources/VirtualDisplayRuntime/`, `apps/HostMac/`.
- c. iOS and iPadOS Client. Files. `apps/ClientApple/`.
- d. Release and documentation. Files. `docs/`, `scripts/`, `apps/website/`.
- e. Tunnels relay and Web Client. Files. `services/relay/`, `apps/ClientWeb/`.

## Decisions

| # | Kind | Decision | Rejected | Door | Settled | Record |
|---|---|---|---|---|---|---|
| D1 | goal | Project brand is `Vetro` under `comonadhq/vetro` with MIT license and clean-room docs | Apache-2.0 or copyleft | two-way | user R1 | plan |
| D2 | | Graduated to ADR 0001 D1 | | | | |
| D3 | | Graduated to ADR 0002 D2 | | | | |
| D4 | | Graduated to ADR 0003 D1 | | | | |
| D5 | | Graduated to ADR 0005 D3 | | | | |
| D6 | | Superseded by D21 | | | | |
| D7 | | Superseded by D16 | | | | |
| D8 | | Graduated to ADR 0005 D2 | | | | |
| D9 | | Graduated to ADR 0004 D2 | | | | |
| D10 | tech | Generate `apps/Vetro.xcodeproj` with XcodeGen (`project.yml`) next to SwiftPM core packages | Hand-edited `.xcodeproj` | two-way | user R1 | plan |
| D11 | rule | Ship manual Pairing, Connection Check, Input Check, Predicted Cursor, no-Return dictation, and `releaseAllInputs()` on disconnect | QR-only Pairing and host-only pointer | two-way | user R2 | plan |
| D12 | rule | Reject a second distinct Client with `.hostBusy` (same-key reconnect preempts stale stream); missing Accessibility falls back to forced view-only; record M3 App Review video | Silent hijacking or killing view-only stream | two-way | user R2 | plan |
| D13 | | Graduated to ADR 0006 D1 | | | | |
| D14 | | Graduated to ADR 0007 D1 | | | | |
| D15 | | Graduated to ADR 0007 D2 | | | | |
| D16 | | Graduated to ADR 0010 D1 | | | | |
| D17 | | Graduated to ADR 0010 D2 | | | | |
| D18 | | Graduated to ADR 0010 D3 | | | | |
| D19 | | Graduated to ADR 0010 D4 | | | | |
| D20 | rule | Before v1.0, each wire change raises `currentProtocolVersion` by 1 at merge. ADR 0011 of B15/S1 holds the reserved tags and values, and each later wire session adds a dated amend block. 1 wire PR merges at a time, and the second rebases. Codec bodies and handlers go in new files | A version picked at branch time, or a capability field | two-way | delegated | plan |
| D21 | goal | v1.0 (M1 to M3) ships the control loop, 3 BYO transports, B13, B15, B16, B14/S1, B14/S2 and B19 (#81, #82). Widgets, Siri, Relay, PWA, wake, the Lock Screen probe and #63 ship in M4 (B07, B08, B17, B18) | Pull wake or the probe into M3, or drop B13 to B16 | two-way | user R3 | plan |
| D22 | rule | Keep `home: repo` with no GitHub mirror export, and run an open-issue coverage audit on each resume | Export 45 mirror issues and duplicate M3/M4 milestones to GitHub | two-way | user R3 | plan |

## Milestones

### M1 Local Network Native MVP

State. exited
Demo. An iPhone or iPad pairs with the macOS Host on Wi-Fi and controls macOS at 60 fps under 25 ms with a Predicted Cursor.

### M2 Tailscale and BYO Cloudflare Tunnel Engine

State. exited
Demo. An iPhone switches from Wi-Fi to cellular and reconnects over Tailscale QUIC or BYO Cloudflare Tunnel Dual-WSS without stalling clicks.

### M3 Power Features, Headless Mode, and v1.0 Public Release

State. now
Demo. A user controls a headless Mac mini over cellular with Vetro Display, audio, dictation, clipboard, file drop, gestures and Mac care. Signed App Store and DMG builds ship (D21).
Proof. `swift test -Xswiftc -warnings-as-errors && xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroHost -destination 'platform=macOS' -parallel-testing-enabled NO && xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroClient -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -parallel-testing-enabled NO`
Depends on. M2.
Blocks.
- B05 Add Vetro Display, monitor switcher, Focus Window, audio, dictation, clipboard, file drop, and app shortcut bar (#14, #15). Lane. b. Brief. B05.md.
- B10 Sign in to Tailscale on the Host with a Tailnet Node and pair remote Clients from one QR (#24, #27, #31, #39). Lane. b. Brief. B10.md.
- B11 Give Free one Mac over Tailscale, set the new Personal prices, and name the Tunnels plan. Lane. c. Depends on. B10. Brief. B11.md.
- B12 Give each Client and Host screen the approved look, deck, Settings, biometry lock labels and media keys. Lane. c. Brief. B12.md.
- B13 Make each gate pass on a busy Mac, and fix B10 and iOS 27 bugs (#34, #35, #66, #67, #68, #70, #77, #78, #85). Lane. b. Brief. B13.md.
- B14 Keep a paired Mac awake, lock and sleep it, read its load and free its disk (#45, #46, #47, #48, #49). Lane. b. Depends on. B12. Brief. B14.md.
- B15 Give the Client touch gestures that act like a Mac trackpad (#53, #54, #56, #57, #58, #60). Lane. c. Depends on. B12. Brief. B15.md.
- B16 Cut frame work for a hidden picture, and add VoiceOver and nine languages (#61, #62). Lane. c. Depends on. B05, B12, B14, B15. Brief. B16.md.
- B19 Rename apps to Vetro and Vetro for Mac, and add Client 1.0 version, privacy manifest and notices (#81, #82). Lane. d. Brief. stub.
- B06 Audit the final protocol, fix critical or high findings, and ship v1.0.0 Host and v1.0 Client (#10, #16, #17, #76). Lane. d. Depends on. B05, B10, B11, B12, B13, B14, B15, B16, B19. Brief. stub.

### M4 Tunnels Plan E2EE Relay, OS Surfaces, and WebCodecs Client

State. later
Demo. A user connects over a Comonad E2EE relay (Tunnels plan) from Widgets, Control Center, Siri, or a Safari 26+ WebCodecs Client. The user wakes a Mac on the same network.
Depends on. M3.
Blocks.
- B07 Build the open-source Comonad E2EE relay and sell the Tunnels plan of ADR 0010 D3 (#18). Lane. e. Brief. stub.
- B08 Add Widgets, Control Center controls and Siri Shortcuts that start a Session (#19). Lane. c. Brief. stub.
- B17 Add a Safari 26 WebCodecs browser Client over the own Cloudflare Tunnel of the user (#20). Lane. e. Depends on. B10. Brief. stub.
- B18 Wake a Mac on the same network, and decide unlock after a Lock Screen probe (#63). Lane. b. Depends on. B14. Brief. stub.
Fog. Multi-region VPS relay topology, App Intents widget refresh budget, and Android Chrome WebCodecs HEVC fallback matrix.

## Not yet specified

- Launch-week early-bird Lifetime price window and promo codes.
- M4 multi-region VPS provider, idle relay slot timeout, App Intents and Control Center toggles.
- B19 stub notes. B19/S1 renames apps (#81) before B16/S2 localization. The iOS App Store name is Vetro: Mac Remote Control. The subtitle is Trackpad & keyboard, encrypted. Keywords: iphone,ipad,desktop,screen,sharing,mouse,secure,headless,mini,display,open,source,anywhere,wifi. The home-screen name stays Vetro. B19/S2 adds Client 1.0 version, privacy manifest and notices (#82).
- B06 stub notes:
  - B06/S1 audits the final protocol and cites REVOKE-1, after each M3 wire session, B10/S3 and B13/S2 (B16 D12). Under question 3, it starts with hello/welcome features (draft).
  - B06/S2 merges 1 fix PR per critical or high finding. B06/S3 waits on B06/S2, B10/S4, B11/S2, B12/S4, B16/S2 and B19.
  - B06/S3 runs the release walk, final #10 and App Review video. For #76 it adds tested links, a sitemap policy page and the App Store URL after owner text approval (draft, question 12).
- B07 stub notes. B07/S1 relay ADR and service, B07/S2 relay route, B07/S3 Tunnels product (B16 D14).
- B08 stub notes. B08/S1 waits on M3 only. Its Lock Screen widget shows a generic label (B16 D18).
- B17 stub notes. B17/S1 waits on B06/S3 and B10/S3 (draft, question 11). Browser cipher passes Noise vectors.
- B18 stub notes. B18/S1 adds Wake-on-LAN after the multicast entitlement (draft, question 10). B18/S2 probes Lock Screen on macOS 26 and 27 with no stored password. B18/S3 holds #63 after an owner grant (draft, question 9).

## Premises

- P1. `Network.framework` QUIC (`NWProtocolQUIC`) works reliably across local Wi-Fi and Tailscale WireGuard (`100.x.y.z`) on macOS 26 and iOS 26. Falsifier. QUIC handshake fails or stalls over Tailscale DERP in B03 testing, requiring Dual-WSS fallback on Tailscale.
- P2. Dual-WSS (`/v1/ws/control` and `/v1/ws/media`) with a single-frame drop queue keeps click latency under 80 ms over `cloudflared`. Falsifier. p95 click-to-ack latency exceeds 120 ms under 2 percent simulated loss in B04 testing or in the live `cloudflared` walkthrough tracked in `#27`.
- P4. App Store Review approves the iOS Client under Guideline 4.2.7 and Guideline 3.1.1 when LAN pairing leads onboarding and self-build links stay outside the binary. Falsifier. App Review rejects the binary on 4.2.7 or 3.1.1 despite the two-device demo video.
- P5. A real-hardware LAN walk shows a p95 frame interval of 17.5 ms or less over 5 minutes and p95 input latency under 25 ms (draft, question 5). Falsifier. Recorded two-device LAN trace shows p95 input-to-photon latency above 25 ms.

## Gates

- exhaust the design space. n/a. Transport, crypto, billing, virtual display and Tailnet Node architectures settled across ADRs 0001 to 0008.

## Unresolved questions

1. Should v1.0 launch with a dated 7-day early-bird Lifetime price, such as $19.99 for launch week before $39.99? A. A dated early-bird price that keeps each early unlock. B. A static $39.99 from day one. Recommended. A, because launch-week buys come mostly from early users (principle experience-first). Rejected. B, which lowers launch-week urgency. Binds. B06/S3. Decide by. M3.
2. Should the M4 Comonad E2EE relay use Go? A. Go, which reuses the Go toolchain, CI gates and UDP relay code of `Packages/VetroTailnet/go`. B. Rust, for steady memory with no GC pauses. Recommended. A, because CI already builds and tests Go (principle subtract before you add). Rejected. B, which adds a toolchain. Binds. B07/S1. Decide by. M4.
3. Should the last M3 wire change add a one-time feature set to hello and welcome, before the B06/S1 audit? A. Yes. B. Keep the exact match, and hold each Host release until its Client clears App Review. C. Decide in M4, with one more break. Recommended. A, because Sparkle updates the Host in hours, but the Client waits on App Review. An exact match breaks each Session in that gap. Rejected. B holds Host fixes for days. C breaks Sessions at the first M4 release. Binds. B06/S1. Decide by. M3.
4. Should the owner walks run as 4 batched walks on shared builds? A. Walk A runs on the first TestFlight build after PR #75 merges. It holds B10/S4 step 1, B11/S2 step 2, #24, #39, a #69 expiry run, 3 #70 bursts and a #10 LAN baseline. B15/S2 holds walk B, B14/S2 walk C and B06/S3 the release walk. The #62 battery runs and the B16/S2 VoiceOver walk stay separate. Each wire walk needs 1 beta Host tag. B. One walk for each session, approximately 12 walks. C. Unit tests only for B14 and B15. Recommended. A, because each feature still gets a device run within 2 waves. Rejected. B costs 8 more walks. C ships gestures that no device ran. Binds. B13/S2, B14/S2, B15/S2. Decide by. M3.
5. Should #10 and P5 read as a p95 frame interval of 17.5 ms or less over 5 minutes, and p95 input-to-photon under 25 ms? A. Yes, and edit #10. B. Keep 60 fps with zero drops. Recommended. A, because `AdaptiveRateController` drops frames under loss by design. Rejected. B, which each lossy minute fails. Binds. B06/S3. Decide by. M3.
6. Should an internal audit gate v1.0.0, with a paid external audit after v1.0? A. An internal audit with a threat model, the sol loop and a ticket for each finding, then a paid external audit. B. A paid external audit before v1.0.0. C. An internal audit only. Recommended. A, because it keeps the date and adds an outside view (principle attack the premise). Rejected. B waits on a vendor. C has no outside view. Binds. B06/S1. Decide by. M3.
7. Should the Client set `ITSAppUsesNonExemptEncryption` to true after a check with counsel? A. Set it, add the compliance code to Info.plist, and file the yearly self-classification report. B. Keep false. C. Remove the Tailnet Node from the App Store build. Recommended. A, because the Go Tailnet library brings crypto that is not Apple OS crypto. Rejected. B can be a false declaration. C removes a feature. Binds. B06/S3. Decide by. M3.
8. Should the v1.0 App Store listing ship in the same nine languages, with British English screenshots? A. Yes. B. British English only. Recommended. A, because the listing then matches the app (principle experience-first). Rejected. B, which shows an English page for a translated app. Binds. B06/S3. Decide by. M3.
9. Should v1.0 keep the Lock Screen rule, with the #63 probe and its safe form before any stored-password exception in M4? A. Yes. B. Grant the exception in M3 with an ADR and 7 text edits. C. Keep the rule and close #63. Recommended. A, because the bot text of #63 is no owner grant, and no probe shows Lock Screen frames yet. Rejected. B adds an unproven unlock before the audit. C drops the #63 need. Binds. B18. Decide by. M4.
10. Should wake send Wake-on-LAN from a Client on the same network, after the owner asks Apple for the multicast entitlement? A. Yes. B. Network wake through a sleep proxy only. C. Both. Recommended. A, because it needs no second device and gives a clear failure. Rejected. B needs a proxy device. C doubles the walks. Binds. B18. Decide by. M4.
11. Should the Host serve the browser Client through the own Cloudflare Tunnel of the user, at no cost and with no B07 dependency? A. Yes. B. Comonad hosts it for Tunnels plan users only. C. A first, then B after B07. Recommended. A, because B needs an account, and the website says "No Vetro account". Rejected. B needs a plan proof with no account. C builds two paths. Binds. B17. Decide by. M4.
12. Should the #76 Terms of Use entry open the standard Apple EULA? A. Yes. B. A Vetro terms page. Recommended. A, because it needs no new legal text. Rejected. B, which needs counsel. Binds. B06/S3. Decide by. M3.
