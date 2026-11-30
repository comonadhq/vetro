# Vetro

Vetro is an open-source, security-first remote control suite for macOS.

You control your Mac from iPhone, iPad, or a modern browser across three transports: Local Network, Tailscale, and Cloudflare Tunnel. Every byte of video, audio, clipboard data, and input uses application-layer `Noise_IKpsk2` encryption on Apple `CryptoKit`.

## Core Principles

- **Zero relay servers**: Connect directly on LAN, over your own Tailscale mesh, or through your own Cloudflare Tunnel.
- **End-to-end encryption everywhere**: Even when traffic crosses a Cloudflare Tunnel, Cloudflare edge servers see only opaque ciphertext.
- **Anti-stalkerware transparency**: Active sessions always display a visible macOS sharing indicator and an instant view-only kill switch.
- **Open-source and auditable**: Pure Swift 6 core packages with zero third-party crypto dependencies, official Noise test vectors, law tests, and parser fuzzing.
- **MIT licensed with transparent distribution**: The macOS host is free. Official App Store builds fund maintenance through an optional subscription, and you can build the complete app from source with billing disabled. See [docs/self-building.md](docs/self-building.md).

## Architecture Overview

See [docs/architecture.md](docs/architecture.md) and the ADRs under [docs/adr/](docs/adr/).

| Module | Role |
|---|---|
| `CryptoNoise` | Pure `Noise_IK` and `Noise_IKpsk2` on Apple `CryptoKit`, QR pairing payloads, and SAS codes |
| `CoreProtocol` | Bounded binary framing, control/input/media codecs, and deterministic session state machine |
| `RateControl` | Pure AIMD bitrate/FPS estimator and single-frame congestion drop policy |
| `TransportCore` | Ordered `LAN -> Tailscale -> Cloudflare Tunnel` failover and Cloudflare Access / Tailscale peer policies |
| `VetroFuzz` | Deterministic fuzz runner for binary framing, pairing parsers, and Noise decryption |

## Quick Verification

```sh
swift build -Xswiftc -warnings-as-errors
swift test -Xswiftc -warnings-as-errors
swift run -c release VetroFuzz --iterations 25000
swiftlint lint --strict
swiftformat --lint .
```

## Documentation

- [Architecture](docs/architecture.md)
- [Self-Building Guide (Billing Disabled)](docs/self-building.md)
- [Security Model](SECURITY.md)
- [Programme Plan](docs/plans/vetro-v1/index.md)
- [Contributing](CONTRIBUTING.md)

## License

MIT. Copyright (c) 2026 Comonad Limited. See [LICENSE](LICENSE).
