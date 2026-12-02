# B03/S2 Cloudflare Dual-WSS, Access JWKS, and Quick Tunnel Contract

This document maps the criteria of B03/S2 to automated Swift Testing controls.

## Acceptance criteria

- Host supervises `cloudflared` and serves Noise-encrypted `/v1/ws/control` and `/v1/ws/media` with HKDF media keys and shared arbitration [criterion:CF-WSS-1].
- Host keeps Quick Tunnel disabled by default, requires approval on new Pairing, allows pinned reconnect, and enforces idle expiry [criterion:CF-QUICK-1].
- Host validates `Cf-Access-Jwt-Assertion` and `CF_Authorization` tokens against Cloudflare Access JWKS before any Noise handshake [criterion:CF-JWKS-1].
- Dual-WSS separates control from video behind a single-frame pre-encryption drop queue with zero control delay under media stall [criterion:CF-HOL-1].
- Connection Check probes Dual-WSS control and media lanes, checks Service Token and browser auth states, and enforces remote tier rules [criterion:CF-DIAG-1].
