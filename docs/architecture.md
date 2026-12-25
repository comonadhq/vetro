# Vetro Architecture

## Design Goals

1. **Transport-agnostic security**: Application-layer Noise (`Noise_IKpsk2` for Pairing, `Noise_IK` for each later connection) protects every frame across Local Network, Tailscale, and Cloudflare Tunnel.
2. **Low latency everywhere**: Use Direct QUIC on Local Network and Tailscale. Use Dual-WSS (`/v1/ws/control` and `/v1/ws/media`) with single-frame drop queues over Cloudflare Tunnel.
3. **Pure core, effects at the edges**: Keep cryptography, binary framing, state machines, rate control, and failover logic in platform-independent Swift 6 packages.
4. **Visible, revocable access**: Never run stealth capture. Show a persistent macOS sharing indicator, a view-only kill switch, and per-device revocation.

## System Topology

```mermaid
flowchart LR
    subgraph Host["macOS Host"]
        CAP["CapturePipeline (ScreenCaptureKit + VideoToolbox)"] --> RC["RateControl"]
        RC --> NOISE_H["CryptoNoise (Noise_IK, Noise_IKpsk2)"]
        INP["InputEngine (CGEvent)"] <-- NOISE_H
        NOISE_H <--> QUIC_H["QUIC Server (LAN / Tailscale)"]
        NOISE_H <--> WSS_H["Loopback Dual-WSS (127.0.0.1)"]
        TS["Tailscale LocalAPI (/status, /whois)"] -.-> QUIC_H
        CF["cloudflared Supervisor + CF Access JWKS"] <--> WSS_H
    end

    subgraph Client["iOS / iPadOS Client"]
        QUIC_C["QUIC Client"] <--> NOISE_C["CryptoNoise (Noise_IK, Noise_IKpsk2)"]
        WSS_C["Dual-WSS Client"] <--> NOISE_C
        NOISE_C --> DEC["VideoToolbox + AVSampleBufferDisplayLayer"]
        TOUCH["Trackpad / Touch / Keyboard / Dictation"] --> NOISE_C
    end

    QUIC_H <== "Direct QUIC" ==> QUIC_C
    CF <== "Dual-WSS (E2EE)" ==> WSS_C
```

## Module Dependency Graph

```text
CoreProtocol   <-- no internal dependencies
CryptoNoise    <-- no internal dependencies (Apple CryptoKit only)
RateControl    <-- no internal dependencies
TransportCore  <-- depends on CoreProtocol
VetroFuzz      <-- depends on CryptoNoise, CoreProtocol, RateControl, TransportCore
```

Future OS-adapter packages in M1 to M3 (`NetworkAdapters`, `CapturePipeline`, `InputEngine`, `HostMac`, `ClientApple`) depend inward on these pure packages and never leak framework types into the core.

## Wire Protocol Summary

- **Envelope**: `[1 byte channel][1 byte flags][4 bytes big-endian payload length][payload bytes]`.
- **Hard limits**: Control/Input frames max 64 KiB. Media frames max 4 MiB. Bulk chunks max 1 MiB. Frames above the limit fail decoding before memory allocation.
- **Session invariant**: `SessionStateMachine` drops and rejects every `InputEvent` and `MediaFrame` until the Noise handshake succeeds and the peer static key passes allowlist verification.
- **View-only kill switch**: When `inputEnabled == false`, `SessionStateMachine` rejects every `InputEvent` cleanly while keeping display streaming active.
