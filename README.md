<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/assets/vetro-mark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="./docs/assets/vetro-mark-ink.svg" />
    <img src="./docs/assets/vetro-mark-ink.svg" alt="Vetro" width="180" height="180" />
  </picture>
</p>

<h1 align="center"><b>Vetro</b></h1>

<p align="center">
  End-to-end encrypted remote control for macOS.
  <br />
  From iPhone and iPad, over LAN, Tailscale, and a Cloudflare Tunnel you run.
  <br />
  <br />
  <a href="https://vetro.comonad.co.uk">Website</a>
  ·
  <a href="https://github.com/comonadhq/vetro/releases/tag/v1.0.0-rc.16">v1.0.0-rc.16</a>
  ·
  <a href="https://github.com/comonadhq/vetro/issues">Issues</a>
  ·
  <a href="./docs/architecture.md">Architecture</a>
  ·
  <a href="./SECURITY.md">Security</a>
  ·
  <a href="./LICENSE">Licence</a>
</p>

<p align="center">
  <a href="./LICENSE"><img src="https://img.shields.io/badge/Licence-MIT-111111?style=for-the-badge" alt="MIT Licence" /></a>
  <a href="https://www.swift.org"><img src="https://img.shields.io/badge/Swift-6.2-111111?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 6.2" /></a>
  <a href="https://developer.apple.com/macos"><img src="https://img.shields.io/badge/macOS-27-111111?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 27" /></a>
  <a href="https://github.com/sparkle-project/Sparkle/releases/tag/2.10.1"><img src="https://img.shields.io/badge/Sparkle-2.10.1-111111?style=for-the-badge" alt="Sparkle 2.10.1" /></a>
</p>

## About Vetro

Vetro is open-source remote control for a Mac you own. **Vetro for Mac** (`VetroHost`) is a menu bar app on macOS 27 for Macs with Apple silicon. **Vetro** (`VetroClient`) runs on iPhone and iPad (iOS 27 and iPadOS 27). Pairing handshakes use `Noise_IKpsk2_25519_ChaChaPoly_SHA256`. Later connections to a paired Host use `Noise_IK_25519_ChaChaPoly_SHA256` with the pinned static keys. Both run on Apple `CryptoKit`, including loopback and tunnels. Frame payloads are ChaChaPoly ciphertext.

> **Status:** Pre-release. The current Host pre-release is [`v1.0.0-rc.16`](https://github.com/comonadhq/vetro/releases/tag/v1.0.0-rc.16). Install it from the Homebrew cask `vetro-host@beta` or the notarized DMG on that release. The iPhone and iPad Client is in this repository. A browser Client (`apps/ClientWeb`, Safari 26+ WebCodecs) is a later milestone and is not in this tree.

The macOS app (**Vetro for Mac**) is free in every build. The App Store build of **Vetro** for iPhone and iPad has one plan with every function for all your Macs. The yearly plan has 3 free days for new subscribers and then costs $24.99 a year. The one-time purchase costs $49.99. Prices shown in US dollars; the App Store shows the price in your local currency. It includes any applicable taxes, except in the United States and Canada, where any tax is added to the price. The app checks the plan on device with StoreKit 2 and no third-party billing SDK. Billing-disabled builds are documented only in [docs/self-building.md](./docs/self-building.md).

## Features

- **Three routes**: Direct QUIC on the local network and on Tailscale. Dual WebSocket lanes (`/v1/ws/control` and `/v1/ws/media`) through a Cloudflare Named Tunnel, or through a Quick Tunnel that stays off until the Host approves it. Failover tries local network, then Tailscale, then the Named Tunnel, then the Quick Tunnel.
- **Noise on CryptoKit**: `CryptoNoise` has no third-party cryptographic dependencies. Pairing exchanges static X25519 keys and a one-time 256-bit pre-shared key. Manual pairing waits until the Host approves a matching 6-digit SAS. Tests check the Cacophony `Noise_IK` and `Noise_IKpsk2` vectors in `Tests/CryptoNoiseTests/Resources/cacophony-ik-vectors.json`.
- **Menu bar Host (Vetro for Mac)**: `VetroHost` captures with ScreenCaptureKit, encodes with VideoToolbox, and injects input with `CGEvent`. A sharing indicator is visible during a session. View-only mode drops input and keeps the picture. Missing Accessibility permission forces view-only. Each paired device can be revoked.
- **Displays**: Vetro Display creates a virtual display on the Host. The Client can switch monitors, fill the display with one window or show two windows together. The moved windows go back when the Session ends.
- **iPhone and iPad Client (Vetro)**: Predicted Cursor, trackpad, Mac keyboard, physical keyboard and pointer, pinch zoom, Face ID lock, Device Groups, Connection Check, and Input Check. Fold-aware layouts run on iOS 27.1 and later.
- **Widgets, Control Center, and Siri**: Home Screen widgets, Control Center controls, and Siri Shortcuts launch a Session. They also lock or sleep a reachable Mac over a short Noise connection that opens no Session.
- **Wake Mac (off in each build)**: The code can wake a sleeping Mac with a magic packet on the local network. It waits for a permission of Apple, so no build shows it. [docs/roadmap.md](./docs/roadmap.md) has the state.
- **Signed Host updates**: Sparkle 2 (`2.10.1`) reads the `beta` channel of an HTTPS appcast. It installs only an archive with a correct Ed25519 signature. The tag workflow [`.github/workflows/release-host-dmg.yml`](./.github/workflows/release-host-dmg.yml) (`Release VetroHost`) signs and notarizes the DMG, publishes the GitHub Release, requests SLSA provenance with `actions/attest`, and updates the Homebrew cask.

## How It Works

| Route | Transport | Order |
|---|---|---|
| Local network | Direct QUIC | 1 |
| Tailscale | Direct QUIC | 2 |
| Cloudflare Named Tunnel | Dual-WSS on loopback, fronted by `cloudflared` | 3 |
| Cloudflare Quick Tunnel | Dual-WSS on loopback, after Host approval | 4 |

`TransportRoute.priorityRank` sorts those four cases in that order. Local network and Tailscale do not use the WebSocket lanes. A Cloudflare Tunnel terminates outer TLS at the edge, so the Host accepts Dual-WSS on `127.0.0.1` and still requires a finished Noise handshake. A configured tunnel can require `Cf-Access-Jwt-Assertion`, checked against Cloudflare JWKS, before the WebSocket upgrade. A Tailscale session can pin the peer with LocalAPI `GET /localapi/v0/whois`.

The wire envelope is one channel byte, one flags byte, a 4-byte big-endian length, then the payload. Size caps, enforced before allocation: control 64 KiB, input 16 KiB, video 4 MiB, audio 128 KiB, bulk 1 MiB. `SessionStateMachine` rejects input and media until the handshake succeeds and the peer static key is allowed.

`CryptoNoise`, `CoreProtocol`, `RateControl`, and `TransportCore` are pure Swift 6 packages with no UI or capture imports. `RateControl` is AIMD bitrate and frame-rate control. When the media queue is full it drops a delta frame and waits for a keyframe.

LAN discovery uses Bonjour service `_vetro._udp`.

## Security Model

Vetro treats local Wi-Fi, routers, and tunnel providers as untrusted. Details and the reporting policy are in [SECURITY.md](./SECURITY.md).

1. Pairing uses `Noise_IKpsk2_25519_ChaChaPoly_SHA256`. Reconnects use `Noise_IK_25519_ChaChaPoly_SHA256`. Outer TLS and WireGuard sit outside that handshake.
2. An unknown client static key fails handshake message 1. That attempt does not add a paired device.
3. A monotonic 64-bit nonce accepts only the next counter value. Encryption stops before the counter wraps (`UInt64.max`).
4. Loopback on `127.0.0.1` still requires a completed handshake with a paired client key.
5. The Host asks for Screen Recording and Accessibility. App Management is optional, to remove a Mac app remotely. Full Disk Access is optional, to clean the Trash, old installers and large files. It never bypasses FileVault at cold boot, Secure Input in normal apps, or an un-opted-in Lock Screen. When a Mac owner opts in, the Mac stores its login password only in the local Mac Keychain. Each unlock requires an approval on a paired iPhone, after Face ID or Touch ID in the same visit. On that iPhone, the choice Never in Settings, Privacy, Customize turns this check off. One tap then approves an unlock while Vetro is open. Faces or fingers that changed since the Pairing still stop it.
6. An active session shows a sharing indicator and a view-only switch, and the menu bar can revoke a paired device.

## Install

The Host requires macOS 27 or later on Apple silicon. The published cask today is the beta cask `vetro-host@beta`. `Casks/vetro-host.rb` is written when a stable `v*` tag is released. It is not in [`comonadhq/homebrew-tap`](https://github.com/comonadhq/homebrew-tap) yet.

A local Xcode build uses `MARKETING_VERSION` `0.2.0` from `Config/Base.xcconfig`. The release script replaces that with the git tag, which is why the published Host is `1.0.0-rc.16`.

### Homebrew

```sh
brew install --cask "comonadhq/tap/vetro-host@beta"
```

That installs `Vetro for Mac.app` from [`Casks/vetro-host@beta.rb`](https://github.com/comonadhq/homebrew-tap/blob/main/Casks/vetro-host@beta.rb) (version `1.0.0-rc.16`, macOS 27 or later). The cask sets `auto_updates true` because Sparkle updates the app.

### DMG

Download [VetroHost-1.0.0-rc.16.dmg](https://github.com/comonadhq/vetro/releases/download/v1.0.0-rc.16/VetroHost-1.0.0-rc.16.dmg) from the [v1.0.0-rc.16 release](https://github.com/comonadhq/vetro/releases/tag/v1.0.0-rc.16). The image contains `Vetro for Mac.app` and a link to `/Applications`.

Vetro for Mac (`Vetro for Mac.app`) has no Dock icon. After the first launch, grant Screen Recording, Accessibility, and Local Network in System Settings, and optional App Management if you remove apps remotely. Full Disk Access is also optional, for all groups of Free Up Space. New signed builds check [the Sparkle appcast](https://vetro.comonad.co.uk/appcast.xml) with `minimumSystemVersion` `27.0`. Builds through `v1.0.0-rc.1` (including `0.2.0-beta.2` and `1.0.0-beta.5`) still check the frozen GitHub release feed. Install the first build that uses `https://vetro.comonad.co.uk/appcast.xml` once through Homebrew or the DMG to resume Sparkle updates.

The iPhone and iPad Client is not in the cask or the DMG. Build it from source. TestFlight and Xcode Cloud setup for `uk.co.comonad.vetro.client` is the owner checklist in [docs/reference/testflight-xcode-cloud.md](./docs/reference/testflight-xcode-cloud.md). This README has no public TestFlight or App Store URL.

## Build from Source

The apps need macOS 27, Xcode 27, and XcodeGen (`brew install xcodegen`). The iPhone and iPad Client also needs iOS 27 or iPadOS 27.

```sh
git clone https://github.com/comonadhq/vetro.git
cd vetro
swift test -Xswiftc -warnings-as-errors
xcodegen generate --project apps
```

Open `apps/Vetro.xcodeproj`. `xcodegen` reads [`project.yml`](./project.yml). Schemes `VetroHost` and `VetroClient` build the macOS Host and the iPhone and iPad Client. The generated project is gitignored.

Billing-disabled builds stay in [docs/self-building.md](./docs/self-building.md). This README does not repeat that procedure.

### Verification

These commands are the package gates in [AGENTS.md](./AGENTS.md) and in [`.github/workflows/ci.yml`](./.github/workflows/ci.yml) (`CI`, job `mac`, `runs-on: xcode-27`):

```sh
swift build -Xswiftc -warnings-as-errors
swift test -Xswiftc -warnings-as-errors
swift test -Xswiftc -warnings-as-errors -Xswiftc -DVETRO_DISABLE_BILLING --filter SessionStateMachineTests
swift run -c release -Xswiftc -warnings-as-errors VetroFuzz --iterations 25000 --seed 20261130
swiftlint lint --strict
swiftformat --lint .
```

`VetroFuzz` fuzzes binary framing, pairing parsers, and Noise decryption. The same workflow also runs `xcodebuild test` for `VetroHost`, `VetroHostSelfHosted`, `VetroClient`, and `VetroClientSelfHosted`.

## Project Structure

| Path | Role |
|---|---|
| `apps/HostMac` | `VetroHost` menu bar app (`uk.co.comonad.vetro.host`) |
| `apps/ClientApple` | `VetroClient` for iPhone and iPad (`uk.co.comonad.vetro.client`) |
| `Sources/CryptoNoise` | `Noise_IK` and `Noise_IKpsk2` on CryptoKit, pairing payloads, SAS |
| `Sources/CoreProtocol` | Framing, codecs, `SessionStateMachine`, `EntitlementMode` |
| `Sources/RateControl` | AIMD bitrate and frame-rate control |
| `Sources/TransportCore` | Route order, Cloudflare Access and Tailscale peer policy |
| `Sources/NetworkAdapters` | QUIC, Dual-WSS, Bonjour, handshake I/O |
| `Sources/CapturePipeline` | ScreenCaptureKit capture and VideoToolbox encode (macOS) |
| `Sources/InputEngine` | `CGEvent` injection (macOS) |
| `Sources/AccessibilityReader` | Menu commands of the front app through Accessibility (macOS) |
| `Sources/VirtualDisplaySPI` | `CGVirtualDisplay` shim (macOS) |
| `Sources/VirtualDisplayRuntime` | Vetro Display lifecycle (macOS) |
| `Sources/VetroFuzz` | Deterministic fuzz executable |
| `formal/` | TLA+ models |
| `scripts/` | DMG packaging, appcast, Homebrew cask generation, tag parse |
| `docs/` | Architecture, ADRs, the v1 plan, self-build and release contracts |

| Need | Read |
|---|---|
| Commands and engineering rules | [AGENTS.md](./AGENTS.md). [CLAUDE.md](./CLAUDE.md) references it. |
| Domain terms | [CONTEXT.md](./CONTEXT.md) |
| Architecture | [docs/architecture.md](./docs/architecture.md) |
| Decision records | [docs/adr/README.md](./docs/adr/README.md) (ADR 0001 to 0017) |
| Programme plan | [docs/plans/vetro-v1/index.md](./docs/plans/vetro-v1/index.md) |
| Functions that come after version 1.0 | [docs/roadmap.md](./docs/roadmap.md) |
| Self-build | [docs/self-building.md](./docs/self-building.md) |
| Contribution rules | [CONTRIBUTING.md](./CONTRIBUTING.md) |
| Vulnerability reports | [SECURITY.md](./SECURITY.md) |

## Contributing

Read [CONTRIBUTING.md](./CONTRIBUTING.md) and [AGENTS.md](./AGENTS.md) before a pull request. Swift 6 language mode, strict concurrency, and `-warnings-as-errors` are required. Do not use `!`, `as!`, `try!`, or implicitly unwrapped optionals. Keep `CryptoNoise`, `CoreProtocol`, `RateControl`, and `TransportCore` free of UI and capture imports. Run the verification commands above. Contributions are under the MIT License in [LICENSE](./LICENSE).

## Security

Do not open a public GitHub issue for a vulnerability.

Report it through [GitHub Security Advisories](https://github.com/comonadhq/vetro/security/advisories/new) on `comonadhq/vetro`, or email [security@comonad.co.uk](mailto:security@comonad.co.uk). Include reproduction steps, the affected commit or release, and the impact. Reports are acknowledged within 48 hours. Disclosure is coordinated after a fix is available.

## Licence

Vetro is licensed under the [MIT License](./LICENSE). Copyright (c) 2026 Comonad Limited.
