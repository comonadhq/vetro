# Security Policy

## Security Model

Vetro assumes that local Wi-Fi networks, intermediate routers, and tunnel providers are untrusted.

1. **Application-layer encryption**: Every session runs `Noise_IKpsk2_25519_ChaChaPoly_SHA256` on Apple `CryptoKit`. Outer TLS and WireGuard add defense in depth, never a single point of trust.
2. **Mutual authentication**: Pairing exchanges static X25519 public keys and a one-time 256-bit pre-shared key. Unknown client keys fail handshake message 1 with zero state retention.
3. **Replay and nonce safety**: Monotonic 64-bit counters reject replayed frames and refuse encryption before nonce wrap.
4. **Origin-side access checks**: Cloudflare Tunnel sessions can require `Cf-Access-Jwt-Assertion` validation against Cloudflare JWKS before WebSocket upgrade. Tailscale sessions can pin peers with LocalAPI `/whois`.
5. **Loopback isolation**: Even local connections on `127.0.0.1` require a completed `Noise_IKpsk2` handshake with a paired client key.
6. **macOS privacy boundaries**: Vetro respects Screen Recording, Accessibility, and optional App Management TCC permissions. It never bypasses FileVault at cold boot, Secure Input in normal apps, or an un-opted-in Lock Screen. When a Mac owner opts in (`docs/adr/0013-opt-in-biometric-lock-screen-unlock.md`), the Mac stores its login password only in the local Mac Keychain. Each unlock requires a fresh iPhone Face ID or Touch ID approval, with the same faces and fingers as at the Pairing (`docs/adr/0017-unlock-uses-the-biometrics-of-the-pairing.md`). The approval goes over `Noise_IKpsk2` with a single-use Session nonce. Disabling unlock or revoking any paired iPhone erases the secret immediately. The Host logs every attempt with 0 password bytes.
7. **Visible sessions**: The macOS host shows a persistent sharing indicator and provides an immediate view-only kill switch and per-device revocation.

## Reporting a Vulnerability

Do not open a public GitHub issue for a security vulnerability.

Send a private report through GitHub Security Advisories on `comonadhq/vetro`, or email `security@comonad.co.uk`. Include reproduction steps, affected commit or release version, and impact. We acknowledge reports within 48 hours and coordinate disclosure after a fix is available.
