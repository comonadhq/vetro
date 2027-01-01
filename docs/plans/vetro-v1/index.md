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
reviewed: 2027-01-01
terms: [Host, Client, Pairing, Session, Transport Route, Dual-WSS, Predicted Cursor, Vetro Display, Focus Window, Device Group, Entitlement Mode, Tailnet Node, Remote Setup]
---

# Vetro ships as a secure open-source Mac remote control suite

Vetro spans four milestones across macOS 27, iOS 27, four encrypted transports, OS shortcuts, wake and unlock, and App Store distribution. Pure Swift 6 packages, official Noise vectors, and parser fuzzing back each milestone.

## Goal

Goal. Ship Vetro as an open-source, end-to-end encrypted app to control macOS over LAN, Tailscale, and Cloudflare Tunnel in v1.0. Add the Comonad E2EE relay after v1.0.
Decision. Is Vetro ready to ship as a public App Store and GitHub release with fast native control, OS shortcuts, wake and unlock, and strong security?
Done when. iPhone and iPad Clients control the macOS Host across LAN, Tailscale, Cloudflare Tunnel, OS surfaces, and unlock. Open critical or high audit findings stay at 0 (false today, M3 remains).

## Scope

- In. Native macOS 27 Host (`ScreenCaptureKit`, `VideoToolbox`, `CGEvent`, `Vetro Display`, menu bar HUD) and iOS/iPadOS 27 Client with trackpad, Mac keyboard, and `Predicted Cursor`.
- In. Drag haptics, physical keyboard and mouse, on-device dictation, iOS 27.1+ foldable poses, Device Groups, and StoreKit 2 plus `VETRO_DISABLE_BILLING`.
- In. Ask on the Mac without a phone. Use Apple Speech or download Whisper Base for local voice control. Each action needs approval on the device where the request starts.
- In. Noise across LAN, Tailscale, and BYO Cloudflare Named or Quick Tunnel (`Dual-WSS` + JWKS) in `v1.0`, with notarized DMG and Homebrew Cask. The open-source Go Comonad E2EE relay (`B07`, `#18`) moves to `M4` after `v1.0` (`D34`).
- In. Gate health, Mac keep-awake, lock, sleep and care, Mac trackpad gestures, VoiceOver, nine languages, app rename, and 1.0 manifest/notices (B13 to B16, B19, D21, D30).
- In. iOS Widgets, Control Center, and Siri Shortcuts for Session launch (`#19`) and no-Session Mac power actions (`#169`) in `B08` (D32, `B08 D1`).
- In. User-space opt-in biometric Lock Screen unlock (`#63`, with threat-model ADR) and the Apple virtual HID grant (`#106`) in `B18` (`B18 D13`, `B18 D22`).
- In. Targeted delta security audit (`B06/S4`) of `B08` and `B18`, plus CI flake fixes (`#151`, `#175`, `#181`). Also fix Medium audit tickets (`#130` to `#137`) and update the website (`#196`) before `B06/S3` (`D34`).
- Out. Go Comonad E2EE relay (`B07`, `#18`), and Safari 26 WebCodecs Client (`B17`, `#20`). Also out are the Apple Watch, own VPN routes, wake from outside, separate iPad windows and large text (`#170` to `#173`, `#256`, `#263`). `docs/roadmap.md` lists each later function.
- Out. Wake Mac on the local network (`#103`). The code is in `B18` and off in each build until Apple permits it (`B18 D22`).
- Out. Gamified achievements in v1.0, third-party analytics or purchase SDKs, Comonad-paid Cloudflare Tunnel hosting, and bypassing FileVault or non-Lock-Screen Secure Input.
- Out. Client energy measurement and hidden-picture video pause (#62, B16/S1) in v1.0, because a live iPhone Session works cleanly (D30).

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
| D20 | | Graduated to ADR 0011 D2 | | | | |
| D21 | | Superseded by D32 | | | | |
| D22 | rule | Keep `home: repo` with no GitHub mirror export, and run an open-issue coverage audit on each resume | Export 45 mirror issues and duplicate M3/M4 milestones to GitHub | two-way | user R3 | plan |
| D23 | | Graduated to ADR 0014 D1 | | | | |
| D24 | | Graduated to ADR 0011 D2 | | | | |
| D25 | rule | Define #10 and P5 as p95 frame interval of 17.5 ms or less over 5 minutes and p95 input-to-photon latency under 25 ms (B06/S3) | Keep 60 fps with zero drops | two-way | user R4 | plan |
| D26 | rule | Gate v1.0.0 on an internal audit with a threat model, the Sol loop, and a ticket for each finding, followed by a paid external audit after v1.0 (B06/S1) | Hold v1.0.0 for a paid external audit, or skip the external audit | two-way | user R4 | plan |
| D27 | rule | Keep `ITSAppUsesNonExemptEncryption` false in version 1.0, and do not sell it in France or in China mainland. France comes after Apple accepts the French encryption declaration, and then the key becomes true with the compliance code. Counsel says if the yearly self-classification report applies (B06/S3) | Hold v1.0 for the French declaration, or remove the Tailnet Node from App Store builds | two-way | user R4 | plan |
| D28 | rule | Ship the v1.0 App Store listing in the same nine languages as the Client, with British English screenshots (B06/S3) | Ship the App Store listing in British English only | two-way | user R4 | plan |
| D29 | | Superseded by D37 | | | | |
| D30 | goal | Defer #62 (B16/S1 energy measurement and hidden-picture video pause) out of M3 and v1.0 because a live iPhone Session works cleanly for the owner (B16 D20). Keep `docs/reference/b16-s1-energy-method.md` ready if battery issues appear later | Block v1.0 and B16/S2 on #62 battery runs | two-way | user R5 | plan |
| D31 | | Superseded by D36 | | | | |
| D32 | | Superseded by D34 | | | | |
| D33 | tech | Keep `ControlMessage.currentProtocolVersion` at 11 and allocate `ProtocolFeatureSet` bits 10 and up and `ControlMessage` tags 45 and up in ADR 0011 amend blocks across `B08`, `B18`, and `B07` | Bump `currentProtocolVersion` for each new block | two-way | user R6 | plan |
| D34 | goal | Defer `B07` (`#18` Go Comonad E2EE relay and `$9.99` Tunnels tier) from `M3` to `M4`, keep all Comonad relay UI hidden in `v1.0`, and focus `M3` on CI flakes (`#151`, `#175`, `#181`), `B06/S4` (`B08` and `B18` audit), Medium audit fixes (`#130` to `#137`), `#196`, and `v1.0` polish | Block `v1.0` on building and hosting the Comonad relay | two-way | user R10 | plan |
| D35 | goal | Ship each planned function in `v1.0`, Ask included, with one public launch. `v1.0` holds `B20` to `B23` | A quiet `v1.0` first, with alerts and Ask in later versions | two-way | user R11 | plan |
| D36 | rule | One page holds each look on real devices before `v1.0`, `docs/reference/first-day-device-walk.md`. Each row has its place, its limit, its issues and a word that says if it stops the release. 43 rows stop it. A person does the other rows while Apple reviews the app. A failed row gets a new issue | 4 walks with a letter each, a script in each contract, or an open issue for each look | two-way | delegated | plan |
| D37 | rule | Open the Vetro Terms of Use at `/terms` from the #76 Terms of Use entry. The standard Apple EULA stays the licence in App Store Connect, and each listing links both (B06/S3) | Open only the standard Apple EULA, or give the Vetro terms to Apple as a custom EULA | two-way | user R12 | plan |

## Milestones

### M1 Local Network Native MVP

State. exited
Demo. An iPhone or iPad pairs with the macOS Host on Wi-Fi and controls macOS at 60 fps under 25 ms with a Predicted Cursor.

### M2 Tailscale and BYO Cloudflare Tunnel Engine

State. exited
Demo. An iPhone switches from Wi-Fi to cellular and reconnects over Tailscale QUIC or BYO Cloudflare Tunnel Dual-WSS without stalling clicks.

### M3 Power Features, OS Surfaces, and v1.0 Public Release

State. now
Demo. A user launches, unlocks, locks, sleeps, and controls a headless Mac over LAN, Tailscale, or Cloudflare Tunnel. Entry points include the Client, Widgets, Control Center, and Siri, with signed App Store and DMG builds (D34). The Mac calls the phone when it waits, and the user asks for a Mac step in own words (D35).
Proof. `swift test -Xswiftc -warnings-as-errors && xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroHost -destination 'platform=macOS' -parallel-testing-enabled NO && xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroClient -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.2' -parallel-testing-enabled NO`
Depends on. M2.
Blocks.
- B05 Add Vetro Display, monitor switcher, Focus Window, audio, dictation, clipboard, file drop, and app shortcut bar (#14, #15). Lane. b. Brief. B05.md.
- B10 Sign in to Tailscale on the Host with a Tailnet Node and pair remote Clients from one QR (#24, #27, #31, #39). Lane. b. Brief. B10.md.
- B11 Sell one plan with a 3-day trial and no Free version (#267, ADR 0014). Lane. c. Depends on. B10. Brief. B11.md.
- B12 Give each Client and Host screen the approved look, deck, Settings, biometry lock labels and media keys. Lane. c. Brief. B12.md.
- B13 Make each gate pass on a busy Mac, and fix B10 and iOS 27 bugs (#34, #35, #66, #67, #68, #70, #77, #78, #85). Lane. b. Brief. B13.md.
- B14 Keep a paired Mac awake, lock and sleep it, read its load and free its disk (#45, #46, #47, #48, #49). Lane. b. Depends on. B12. Brief. B14.md.
- B15 Give the Client touch gestures that act like a Mac trackpad (#53, #54, #56, #57, #58, #60). Lane. c. Depends on. B12. Brief. B15.md.
- B16 Add VoiceOver and nine languages (#61), with #62 battery work deferred out of M3 (D30). Lane. c. Depends on. B05, B12, B14, B15. Brief. B16.md.
- B19 Rename apps to Vetro and Vetro for Mac, and add Client 1.0 version, privacy manifest and notices (#81, #82). Lane. d. Brief. B19.md.
- B08 Add Widgets, Control Center controls, and Siri Shortcuts for Session launch and no-Session Mac power actions (#19, #169). Lane. c. Depends on. B14. Brief. B08.md.
- B18 Add opt-in biometric Lock Screen unlock and adopt virtual HID. Wake Mac waits for Apple, and the Data Protection Keychain comes after `v1.0` (#63, #103, #106). Lane. b. Depends on. B08, B14. Brief. B18.md.
- B20 Give the Client two screen models from edge to edge, input reasons and a clean first run (#159 to #161, #237 to #242, #250, #252 to #254, #260, #262, #264, #265). Lane. c. Depends on. B12. Brief. B20.md.
- B21 Alert the phone when the Mac waits, follow jobs, approve agents and passwords, show health and clean junk (#199, #200, #243 to #246, #257). Lane. b. Depends on. B18, B20. Brief. B21.md.
- B22 Add gamepad, microphone, photos, images, large text, a closed lid, a dark screen and an action after a Session (#162, #167, #168, #247 to #249, #255, #256). The code for `v1.0` is on `main`, and rows `L17` to `L19`, `P1` to `P4`, `Q4` to `Q7` and `X3` of `docs/reference/first-day-device-walk.md` are open. Lane. b. Depends on. B18, B20. Brief. stub.
- B23 Search the menus of the front app. Ask by voice or text on the Mac or phone and approve each step (#251, #266). Lane. b. Depends on. B20, B21. Brief. B23.md.
- B06 Audit v1.0, fix security findings, and ship v1.0 (#10, #16, #17, #76, #122, #130 to #137, #196, #204 to #208). Lane. d. Depends on. B05, B08, B10, B11, B12, B13, B14, B15, B16, B18, B19, B20, B21, B22, B23. Brief. B06.md.

### M4 Comonad Relay, WebCodecs Browser Client, and Post-v1.0 Features

State. later
Demo. A user reaches paired Macs through the Go Comonad E2EE relay (`B07`, `#18`) or a Safari 26+ WebCodecs browser Client (`B17`, `#20`). This milestone also adds post-v1.0 workflows (`#170` to `#173`, `#256`, `#263`).
Depends on. M3.
Blocks.
- B07 Build the open-source Go Comonad E2EE relay and set its price from measured traffic (ADR 0014 D4, #18). Lane. e. Depends on. B06, B11, B18. Brief. B07.md.
- B17 Add a Safari 26 WebCodecs browser Client over the own Cloudflare Tunnel of the user (#20). Lane. e. Depends on. B10. Brief. stub.
Fog. Android Chrome WebCodecs HEVC fallback matrix and multi-region geo-routed relay scaling. Also post-v1.0 issues (`#170` to `#173`, `#256`, `#263`).

## Not yet specified

- `B17` stub notes. `B17/S1` waits on `B06/S3` and `B10/S3` (question 1). Browser cipher passes Noise vectors.

## Premises

- P1. `Network.framework` QUIC (`NWProtocolQUIC`) works reliably across local Wi-Fi and Tailscale WireGuard (`100.x.y.z`) on macOS 26 and iOS 26. Falsifier. QUIC handshake fails or stalls over Tailscale DERP in B03 testing, requiring Dual-WSS fallback on Tailscale.
- P2. Dual-WSS (`/v1/ws/control` and `/v1/ws/media`) with a single-frame drop queue keeps click latency under 80 ms over `cloudflared`. Falsifier. p95 click-to-ack latency exceeds 120 ms under 2 percent simulated loss in B04 testing or in the live `cloudflared` walkthrough tracked in `#27`.
- P4. App Store Review approves the iOS Client under Guideline 4.2.7 and Guideline 3.1.1 when LAN pairing leads onboarding and self-build links stay outside the binary. Falsifier. App Review rejects the binary on 4.2.7 or 3.1.1 despite the two-device demo video.
- P5. A real-hardware LAN walk shows a p95 frame interval of 17.5 ms or less over 5 minutes and p95 input-to-photon latency under 25 ms (D25). Falsifier. Recorded two-device LAN trace shows p95 frame interval above 17.5 ms or p95 input-to-photon latency above 25 ms.

## Gates

- exhaust the design space. n/a. Transport, crypto, billing, virtual display, Tailnet Node, and expanded v1.0 scope are settled in ADRs 0001 to 0011 and D32 to D33.

## Unresolved questions

1. Should the Host serve the browser Client through the own Cloudflare Tunnel of the user, at no cost and with no B07 dependency? A. Yes. B. Comonad hosts it for Tunnels plan users only. C. A first, then B after B07. Recommended. A, because B needs an account, and the website says "No Vetro account". Rejected. B needs a plan proof with no account. C builds two paths. Binds. B17. Decide by. M4.
