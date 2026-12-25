# B03/S2 Cloudflare Dual-WSS, Access JWKS, and Quick Tunnel Contract

This document maps the criteria of B03/S2 to automated Swift Testing controls.

## Acceptance criteria

- Host supervises `cloudflared` and serves Noise-encrypted `/v1/ws/control` and `/v1/ws/media` with HKDF media keys and shared arbitration [criterion:CF-WSS-1].
- Host keeps Quick Tunnel disabled by default, requires approval on new Pairing, allows pinned reconnect, and enforces idle expiry [criterion:CF-QUICK-1].
- Given digits on the phone, then the Client waits for the owner of the Mac as long as the code lives. It sends a ping each 20 seconds, because Cloudflare and QUIC close a quiet connection [criterion:CF-WAIT-1].
- Given a pairing that ends after the digits, then the Client asks for a new code and keeps none for Tailscale [criterion:CF-WAIT-2].
- Given a phone that leaves while the Mac asks its owner, then the question ends at once and the Mac saves nothing [criterion:CF-WAIT-3].
- Given a pairing that runs, then the screen of the phone stays on [criterion:CF-WAIT-4].
- Given an open question on the Mac, then the idle limit does not stop the temporary tunnel [criterion:CF-WAIT-5].
- Host validates `Cf-Access-Jwt-Assertion` and `CF_Authorization` tokens against Cloudflare Access JWKS before any Noise handshake [criterion:CF-JWKS-1].
- Dual-WSS separates control from video behind a single-frame pre-encryption drop queue with zero control delay under media stall [criterion:CF-HOL-1].
- Connection Check probes Dual-WSS control and media lanes, checks Service Token and browser auth states, and needs no plan [criterion:CF-DIAG-1].

## Limits of a pairing

- The Client has 30 seconds to reach the Mac and to show the digits (`ConnectDeadlines` in `Sources/NetworkAdapters/ClientDualWebSocketTransport+Deadlines.swift`).
- After the digits, it waits 130 seconds for the answer (`PairingApprovalWait`). A code lives 120 seconds, so the answer of the Mac always comes first.
- After the answer, the phone gives the second connection its own 30 seconds. The Mac waits only 10 seconds for it (`mediaBindTimeoutSeconds` in `Sources/NetworkAdapters/HostDualWebSocketServer.swift`). So an approval near the end of the code works when the second connection opens in 10 seconds.
- The side button of the phone ends the pairing, because iOS stops an app behind the lock screen.
- A Cloudflare route with no question for the owner keeps the one limit of 30 seconds.
- Typed details ask the owner on each route. QUIC closes a connection after 30 quiet seconds, so the phone sends a keep-alive there (`setKeepAlive` in `Sources/NetworkAdapters/ClientQuicTransport+Handshake.swift`).
- Cloudflare gives no number for the time after which it closes a quiet connection. It advises a ping from the client.
- Nobody ran a pairing with a late approval over a real Cloudflare address yet.
