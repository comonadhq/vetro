# ADR 0002: Unified Three-Transport Engine and Dual-WSS for Tunnels

## Status

Accepted

## Context

Users want sub-25ms latency on home Wi-Fi, seamless remote access over Tailscale, and zero-VPN fallback through Cloudflare Tunnel from managed devices or restrictive networks. Standard `cloudflared` ingress proxies HTTP and WebSockets over TCP rather than raw UDP, which creates head-of-line blocking when video and mouse input share one socket.

## Decision

1. Support ordered reachability failover per host: `LAN -> Tailscale -> Cloudflare Tunnel`.
2. Use Direct QUIC (`Network.framework`) for both Local Network and Tailscale (`100.x.y.z`), keeping control, input, video, and audio on separate streams.
3. For Cloudflare Tunnel and Tailscale Serve, expose a loopback-only Dual-WSS server on `127.0.0.1`:
   - `/v1/ws/control` carries control, clipboard, and input frames.
   - `/v1/ws/media` carries video and audio frames behind a bounded single-frame drop queue.
4. Send keepalive pings every 20 seconds to stay under Cloudflare edge idle timeouts.
5. Validate `Cf-Access-Jwt-Assertion` against Cloudflare JWKS at the Mac host when Cloudflare Access is enabled. Check Tailscale `/whois` identity when peer pinning is enabled.

## Consequences

- Mouse clicks and keystrokes never wait behind stalled video frames on a tunnel.
- Quick Tunnels stay off by default, auto-expire on idle, and require explicit pairing plus optional Mac approval.
- The Mac host never opens inbound router ports.
