# ADR 0001: Use Noise_IKpsk2 on Apple CryptoKit for Application-Layer E2EE

## Status

Accepted

## Context

Vetro runs over three transports: Local Network, Tailscale, and Cloudflare Tunnel. Standard Cloudflare Tunnel ingress terminates outer TLS at Cloudflare edge servers. Relying on transport TLS alone exposes screen frames, audio, and keystrokes to the tunnel provider, and forces self-signed certificate trust workarounds on local Wi-Fi.

## Decision

Implement `Noise_IK_25519_ChaChaPoly_SHA256` and `Noise_IKpsk2_25519_ChaChaPoly_SHA256` directly on Apple `CryptoKit` (`Curve25519`, `ChaChaPoly`, `SHA256`, `HMAC`) inside the `CryptoNoise` package.

- Use `Noise_IKpsk2` with a short-lived 256-bit pre-shared key during QR pairing.
- Use `Noise_IK` or `Noise_IKpsk2` with the paired static X25519 keys for subsequent sessions.
- Derive a 6-digit Short Authentication String (SAS) from the final handshake hash `h` for remote pairing verification.
- Validate the implementation against official Cacophony/Snow JSON test vectors in CI.

## Consequences

- Zero third-party Swift cryptographic dependencies.
- Cloudflare edge servers and local Wi-Fi observers see only authenticated ciphertext.
- Future web clients (M4) can interoperate byte-for-byte using `@noble/curves` and `@noble/ciphers` against the same test vectors.
