# Security Policy

## Security Model

Vetro assumes that local Wi-Fi networks, intermediate routers, and tunnel providers are untrusted.

1. **Application-layer encryption**: Pairing runs `Noise_IKpsk2_25519_ChaChaPoly_SHA256` with a one-time key. Each later connection runs `Noise_IK_25519_ChaChaPoly_SHA256` between the two saved keys. Both use Apple `CryptoKit`. Outer TLS and WireGuard add defense in depth, never a single point of trust.
2. **Mutual authentication**: Pairing exchanges static X25519 public keys and a one-time 256-bit pre-shared key. A device that is not paired, or that lost its Pairing, gets a rejection inside the encrypted channel. The Mac stores nothing for it. Each listener holds at most 32 connections that did not finish the handshake, and each step has a time limit.
3. **Replay and nonce safety**: Monotonic 64-bit counters reject replayed frames and refuse encryption before nonce wrap.
4. **Origin-side access checks**: Cloudflare Tunnel sessions can require `Cf-Access-Jwt-Assertion` validation against Cloudflare JWKS before WebSocket upgrade. Tailscale sessions can pin peers with LocalAPI `/whois`.
5. **Loopback isolation**: Even local connections on `127.0.0.1` require a completed Noise handshake with a paired client key.
6. **macOS privacy boundaries**: Vetro respects Screen Recording, Accessibility, optional App Management and optional Full Disk Access TCC permissions. It never bypasses FileVault at cold boot, logged-out LoginWindow, or an un-opted-in Lock Screen. Automated actions, Watch-and-Learn Skill recording, and Host-to-Client clipboard polling stay blocked or paused during Secure Input. Opt-in Mac password storage uses only the local Mac Keychain (`docs/adr/0013-opt-in-biometric-lock-screen-unlock.md` and `docs/adr/0023-a-password-prompt-of-macos.md`). Lock Screen unlock stays iPhone-only, and Mac password prompt fill uses a separate Host switch on iPhone or iPad. Both actions and remote macOS dialog approvals (`docs/adr/0020-one-approval-on-the-phone.md`) need a match in the same visit with the biometrics of the Pairing (`docs/adr/0017-unlock-uses-the-biometrics-of-the-pairing.md`). The Strict level asks for a match each time. The choice Never in Customize asks for none, but biometrics that changed since the Pairing still stop each action (`docs/adr/0034-a-privacy-level-decides-what-vetro-hides.md`). Disabling opt-in or revoking any paired device erases the stored Mac password immediately, and audit logs hold 0 password bytes.
7. **Visible sessions**: The macOS host shows a persistent sharing indicator and provides an immediate view-only kill switch and per-device revocation.

## Reporting a Vulnerability

Do not open a public GitHub issue for a security vulnerability.

Send a private report through GitHub Security Advisories on `comonadhq/vetro`, or email `security@comonad.co.uk`. Include reproduction steps, affected commit or release version, and impact. We acknowledge reports within 48 hours and coordinate disclosure after a fix is available.
