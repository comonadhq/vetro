# 0005. Tier limits scale by Device Groups and managed relay instead of locking controls

Status: Accepted
Date: 2026-11-30
Supersedes: none
Amends: none
Amended by: 0010, 0014, 0015

## Context

Cloudflare includes 1,000 tunnels per account at $0, then charges $4.50 per tunnel per month under Tunnels for Platforms. Dormant tunnels count toward that cap, and Cloudflare self-serve Terms restrict heavy continuous video over public proxy hostnames at SaaS scale. Bundling a Comonad-paid tunnel into a one-time Lifetime unlock would lose money on active users, while locking core input features behind add-ons hurts product trust.

## Decisions

### D1. Every tier unlocks all core control features and scales by Host count, Device Groups, and managed tunnels

Free includes 1 Host on Local Network with full controls. Personal ($24.99/yr or $49.99 once) unlocks unlimited Hosts, Device Groups, Tailscale, and BYO Cloudflare Tunnel at $0 infrastructure cost to Comonad. Cloud Pro (M4 subscription only, never Lifetime) adds $7.99/mo for 2 managed Hosts or $14.99/mo for 5 managed Hosts.

### D2. Comonad-managed tunnels run on an open-source E2EE relay instead of Comonad Cloudflare accounts

Users bring their own Cloudflare Tunnel (`cloudflared`) at $0 in M2. In M4, Cloud Pro routes managed one-click tunnels through a Comonad E2EE relay (QUIC + Dual-WSS with idle slot reclamation). Relay nodes see ciphertext only and avoid the $4.50 per tunnel fee.

### D3. Native Apple targets require macOS 26 and iOS or iPadOS 26

The Host and Client target macOS 26+ and iOS/iPadOS 26+ directly, with fold-aware tabletop, compact, and vertical layouts enabled on iOS 27.1+.

## Domain and effects

Terms. Host, Client, Device Group, Transport Route, Entitlement Mode

```domain
context Protocol
agg  EntitlementPolicy @ Sources/CoreProtocol/EntitlementMode.swift: EntitlementMode
inv  ENT2 EntitlementPolicy: one-time Lifetime unlocks and VETRO_DISABLE_BILLING never grant Comonad-paid managed relay slots
step evaluateTierAccess : (EntitlementMode, TransportRoute) -> boolean
law  L1 ENT2 Lifetime and self-built flags never authorize Comonad-paid relay slots without Cloud Pro   check: tsc
rung R2
```

## Consequences

- Lifetime unlocks stay profitable because zero Comonad infrastructure runs for Personal or Free users.
- Pricing stays clear in one glance. Free tests everything on LAN, Personal adds remote BYO transports and Device Groups, and Cloud Pro covers managed relay costs.
- Targeting OS 26+ removes legacy SwiftUI and ScreenCaptureKit fallback branches, while requiring a macOS 26 CI runner when app targets land.

## Alternatives considered

- Provision Comonad-managed Cloudflare Tunnels for paying users. Rejected because slots past 1,000 cost $4.50/mo per Host and public-proxy video traffic risks Cloudflare self-serve Terms enforcement.
- Target macOS 15 and iOS 18 baseline. Rejected by owner decision Q3 b to keep Apple UI and capture APIs focused on OS 26+ and foldable poses.
