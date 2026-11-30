# Vetro Delivery Roadmap

## M0: Foundation, Security Spec, and Core Packages (Current)

- Clean-room MIT repo under `comonadhq/vetro`.
- `CryptoNoise`: `Noise_IK` and `Noise_IKpsk2` on Apple `CryptoKit`, verified against official Cacophony/Snow JSON vectors, plus QR pairing payloads and 6-digit SAS codes.
- `CoreProtocol`: Bounded binary wire framing, typed `ControlMessage`, `InputEvent`, `MediaFrame` codecs, and deterministic `SessionStateMachine`.
- `RateControl`: Pure AIMD congestion controller and single-frame drop policy for QUIC and Dual-WSS.
- `TransportCore`: Ordered `LAN -> Tailscale -> Cloudflare Tunnel` failover planner and Cloudflare Access / Tailscale peer policies.
- `VetroFuzz`: Deterministic fuzz harness plus strict SwiftLint, SwiftFormat, and GitHub Actions CI.
- Self-building guide documenting `VETRO_DISABLE_BILLING`.

## M1: Local Network MVP (Native macOS Host + iOS/iPadOS Client)

- `CapturePipeline`: `ScreenCaptureKit` capture and low-latency `VideoToolbox` HEVC/H.264 encoder.
- `InputEngine`: `CGEvent` pointer, scroll, drag, and keyboard injection with TCC permission status UI.
- `NetworkAdapters`: Bonjour discovery and `Network.framework` Direct QUIC wrapped in `CryptoNoise`.
- `HostMac`: Menu bar app with QR pairing, device revocation, persistent sharing badge, and view-only kill switch.
- `ClientApple`: SwiftUI client with `AVSampleBufferDisplayLayer`, one-hand trackpad, modifier strip, Face ID lock, and `EntitlementMode` seam (`VETRO_DISABLE_BILLING` support).

## M2: Tailscale and Cloudflare Tunnel Engine

- Tailscale LocalAPI `/status` auto-discovery, Direct QUIC over `100.x.y.z`, and `/whois` peer pinning.
- Loopback Dual-WSS server (`/v1/ws/control` and `/v1/ws/media`) with bounded single-frame video drop queue and 20-second keepalive.
- `cloudflared` supervisor for Named Tunnels and opt-in ephemeral Quick Tunnels (auto-expiry and on-Mac approval prompt).
- Origin-side `Cf-Access-Jwt-Assertion` JWKS signature and claim verifier.
- Automatic failover across `LAN -> Tailscale -> Cloudflare Tunnel`.

## M3: Power Features, Headless Mode, and Release Hardening

- Multi-display switching, single-window focus (`SCContentFilter`), and system audio streaming.
- On-device Apple Speech dictation, external keyboard and mouse support, opt-in clipboard sync, file drop, and Mac app shortcut bar.
- Headless Mac support (`IOPMAssertion` keep-awake and optional `CGVirtualDisplay` in Developer ID builds) and iOS 26/27 foldable layouts.
- Notarized macOS DMG, Homebrew Cask, SLSA provenance, StoreKit 2 subscription for App Store builds, and TestFlight release.

## M4: Optional Secure Web / PWA Client

- Static TypeScript PWA served strictly on loopback for Tailscale Serve and Cloudflare Tunnel.
- `@noble/curves` and `@noble/ciphers` `Noise_IKpsk2` verified against the same JSON test vectors as Swift `CryptoNoise`.
- Dual-WSS transport and WebCodecs `VideoDecoder` for Safari 26+, Chrome, and Android browsers.
