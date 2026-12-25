# 0002. Three-transport failover uses Direct QUIC on LAN and Tailscale and Dual-WSS on tunnels

Status: Accepted
Date: 2026-11-30
Supersedes: none
Amends: none

## Context

Users need sub-25ms latency on Wi-Fi, seamless remote access on Tailscale, and zero-VPN fallback through Cloudflare Tunnel. Standard `cloudflared` ingress proxies HTTP and WebSockets over TCP rather than raw UDP, which stalls input behind video frames on a single socket.

## Decisions

### D1. Ordered failover probes LAN, then Tailscale, then Cloudflare Tunnel

`FailoverPlanner` probes paired routes in priority order (`LAN -> Tailscale -> Cloudflare Named -> Quick`) with capped exponential backoff and immediate reset on network transitions.

> Amended 2026-12-25: `#291` gives a better route only 400 ms before the others. After that time, the best route that has answered wins, so a silent local address no longer blocks Tailscale. A first connection, a quick Lock and a quick Sleep use the same rule. A probe opens no Session, and the Client opens one connection at a time. The contract is `docs/reference/first-answer-contract.md`.

### D2. Tunnels split control and media across Dual-WSS with origin access checks

Loopback Dual-WSS exposes `/v1/ws/control` for control and input and `/v1/ws/media` for video and audio behind a single-frame drop queue. Configured hosts validate `Cf-Access-Jwt-Assertion` against Cloudflare JWKS and pin Tailscale peers with `/whois`.

## Domain and effects

Terms. Transport Route, Dual-WSS, Host, Client

```domain
context Transport
agg  Failover @ Sources/TransportCore/FailoverPlanner.swift: FailoverPlanner
inv  TRN1 Failover: routes always attempt LAN before Tailscale before Cloudflare Tunnel
step nextAttempt : FailoverPlanner -> TransportRoute
law  L1 TRN1 failover orders LAN before Tailscale before Cloudflare   check: tsc
rung R2
```

## Consequences

- Mouse clicks and keystrokes never wait behind stalled video frames on TCP tunnels.
- Quick Tunnels stay off by default with idle expiry and optional Host approval.
- The Host never opens inbound router ports.

## Alternatives considered

- Single WebSocket for both input and video on Cloudflare Tunnel. Rejected because TCP head-of-line blocking freezes pointer clicks during video congestion.
