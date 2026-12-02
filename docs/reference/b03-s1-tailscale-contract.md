# B03/S1 Tailscale Direct QUIC, Connection Check, and Remote Gate Contract

This document maps the criteria of B03/S1 to automated Swift Testing controls.

## Acceptance criteria

- Host discovers the `ts://` Transport Route, checks Tailscale peers with `/whois` before Noise, and skips `/whois` on LAN [criterion:TS-HOST-1].
- Client completes `Noise_IKpsk2` Pairing and `Noise_IK` Session reconnect over `ts://` Direct QUIC with route fallback [criterion:TS-QUIC-1].
- Connection Check probes saved Transport Routes without interruption to an active Session and reports each route status [criterion:TS-DIAG-1].
- Client blocks Free Tailscale dials before opening sockets, keeps paired Hosts on lapse, and closes active Tailscale Sessions on expiry [criterion:TS-TIER-1].
