# 0001. Noise_IKpsk2 on Apple CryptoKit encrypts all application frames

Status: Accepted
Date: 2026-11-30
Supersedes: none
Amends: none

## Context

Vetro runs over Local Network, Tailscale, and Cloudflare Tunnel. Standard Cloudflare Tunnel ingress terminates outer TLS at Cloudflare edge servers. Relying on transport TLS alone exposes display frames and input to the tunnel provider and forces self-signed certificate trust workarounds on local Wi-Fi.

## Decisions

### D1. Every transport wraps application frames in Noise_IK or Noise_IKpsk2 on CryptoKit

`CryptoNoise` implements `Noise_IK_25519_ChaChaPoly_SHA256` and `Noise_IKpsk2_25519_ChaChaPoly_SHA256` directly on Apple `CryptoKit`. Pairing uses a short-lived 256-bit pre-shared key, derives a 6-digit SAS from the handshake hash, and validates against official Cacophony/Snow JSON vectors.

> Amended 2026-12-24: `#140` gives each transport its own prologue. QUIC keeps `vetro-quic-v1`, and Dual-WSS uses `vetro-dual-wss-v1`. For a QR code, the Host asks no question on the local network. So a device between the two sides cannot move a tunnel message of a new app there. It can still move a message of an earlier phone app, until the person updates that app. An earlier build still works on the local network and over Tailscale. Over a tunnel it gets the answer for a wrong key, until the person updates both apps. The public pre-releases up to 1.0.0-rc.5 have the earlier text. The Host still refuses it on a tunnel, because an accepted earlier text keeps the attack open. People with a beta update both apps together (ADR 0011). The contract is `docs/reference/encryption-core-contract.md`.

> Amended 2026-12-24: `#141` keeps the secrets of a handshake inside its steps, and a finished handshake holds none. A cipher always has a full key, so no code path returns a message without encryption.

## Domain and effects

Terms. Pairing, Session, Transport Route

```domain
context Crypto
agg  NoiseSession @ Sources/CryptoNoise/TransportSession.swift: TransportSession
inv  CRY1 NoiseSession: tampered or replayed ciphertext fails authentication without advancing receiveNonce
step decryptFrame : (TransportSession, string) -> string
law  L1 CRY1 official vectors and tamper replay checks pass   check: tsc
rung R2
```

## Consequences

- Zero third-party Swift cryptographic dependencies.
- Tunnel providers and local Wi-Fi observers see only authenticated ciphertext.
- Web clients in M4 can interoperate using `@noble/curves` and `@noble/ciphers` against the same vectors.

## Alternatives considered

- Rely on outer TLS or WireGuard alone. Rejected because Cloudflare Tunnel terminates outer TLS at edge servers and LAN TLS requires self-signed trust hacks.
