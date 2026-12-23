# 0010. Pricing v2 gives Free one Mac over Tailscale and replaces Cloud Pro with a Tunnels plan

Status: Superseded by 0014
Date: 2026-12-05
Supersedes: none
Amends: 0005 D1, 0005 D2, 0008 D1

## Context

ADR 0005 D1 gives Free 1 Host on the local network. Personal costs $24.99 a year or $49.99 once. The price of Cloud Pro is $7.99 a month for 2 managed Hosts or $14.99 a month for 5 managed Hosts.

ADR 0008 D1 runs the Client Tailnet Node only on Personal. The law `FreeNeverRunsNode` in `formal/TailscaleTransportSafety.tla` holds that rule. The law `FreeTierNeverDialsOrHoldsTailscale` keeps each Free Client off the tailnet.

In the Client, `ClientEntitlementSnapshot.canUseBYORemote` gates the Tailscale and Cloudflare Tunnel routes as one. `TailnetClientTier` stops the Client node on Free. `canUseManagedRelay` always returns false.

A Tailnet Node runs on the tailnet of the user, and an own Cloudflare Tunnel runs on the Cloudflare account of the user. Comonad pays nothing for either route (ADR 0005 D2). Comonad pays for each user of the M4 relay only.

v1.0 is not public. The only purchases are sandbox purchases in TestFlight, so no customer pays a price today.

## Decisions

### D1. Free gives one Host over the local network or Tailscale

A Free Client controls one paired Host, its included Host, over the local network or over its Tailnet Node. On Free, the Client Tailnet Node runs in the foreground for that one Host. Each other paired Host stays read-only, and the Client dials it over no remote route. An own Cloudflare Tunnel stays in Personal.

A lapse from Personal to Free keeps each Pairing and applies the Free rule at once. The Client still has full control of the included Host. Each other paired Host becomes read-only, and a remote Session to it ends.

### D2. Personal costs $15.99 a year or $39.99 once

Personal unlocks unlimited Hosts on the local network and Tailscale, Device Groups, and the own Cloudflare Tunnel of the user, Named or Quick. The yearly subscription changes from $24.99 to $15.99. The one-time purchase changes from $49.99 to $39.99.

### D3. A Tunnels plan at $9.99 a month replaces both Cloud Pro prices

The Tunnels plan holds all of Personal, plus one-click tunnels that Comonad runs through its open-source E2EE relay, for unlimited Hosts. It replaces Cloud Pro at $7.99 a month for 2 Hosts and at $14.99 a month for 5 Hosts. It is a monthly subscription only, and the one-time purchase never includes it. Block B07 in M4 builds the relay and sells the plan.

### D4. The Tunnels plan is one higher tier that holds all of Personal

A Tunnels subscriber needs no Personal purchase. A Personal yearly subscriber who moves to Tunnels moves up one tier. The product of the Tunnels plan sits above Personal yearly in one App Store subscription group. So a user pays for one of the two at a time.

## Domain and effects

Terms. Host, Client, Tailnet Node, Transport Route, Device Group, Entitlement Mode

```domain
context Transport
agg  TailnetNode @ Sources/TransportCore/TailnetNodeState.swift: TailnetNodeState
inv  TN8 TailnetNode: a Client node runs only in the foreground with Remote access on, on each tier
inv  TN9 TailnetNode: a Free Client holds a tailnet Session only to its included Host
step clientNodeCommand : TailnetClientContext -> TailnetNodeCommand
step routeAccess : (TransportRoute, HostAllowance) -> RouteAccess
law  L10 TN8 the Client node never runs in the background  check: tla TailscaleTransportSafety.NodeRunsOnlyInForeground
law  L11 TN9 a Free tailnet Session reaches only the included Host  check: tla TailscaleTransportSafety.FreeTailnetReachesOnlyIncludedHost
rung R4
```

## Consequences

- A Free user controls one Mac from anywhere with no purchase. That route costs Comonad nothing.
- The Free gate moves from a tier check on the node to one check for each Host and route. `TailnetClientTier` and `canUseBYORemote` go away.
- `NodeRunsOnlyInForeground` and `FreeTailnetReachesOnlyIncludedHost` replace `FreeNeverRunsNode` and `FreeTierNeverDialsOrHoldsTailscale`. TN8 and L10 replace TN1 and L1 of ADR 0008.
- The IDs of the yearly and one-time products stay. Only their prices change, and the owner sets them in App Store Connect.
- Each Personal sale earns $9.00 less a year, or $10.00 less once. Personal and Free still use no Comonad infrastructure.
- Before B07 sells the Tunnels plan, the Client apps show the new Free limit and the Personal prices. They show no Tunnels name, price or purchase path.
- Before B07, the upgrade sheet shows Personal at $15.99 a year and $39.99 once. It shows no Tunnels string and no self-build link.
- Before B07, the website shows the new Free limit and the Personal prices. It shows no Tunnels name or price, and it keeps the line that a hosted relay from Comonad comes later.
- Before B07, only the docs in the repo name the Tunnels plan and give its price.

## Alternatives considered

- Keep Free on the local network only, as ADR 0005 D1 and ADR 0008 D1 say. Rejected by the owner in round R1 of B11. A tailnet route uses the tailnet of the user and costs Comonad nothing.
- Keep Personal at $24.99 a year or $49.99 once. Rejected by the owner in round R1 of B11.
- Keep Cloud Pro at $7.99 a month for 2 Hosts or $14.99 a month for 5 Hosts. Rejected by the owner in round R1 of B11 for one price with unlimited Hosts.
- Sell tunnels as an add-on to Personal. Rejected by the owner in D4. A user then needs two purchases for one set of features.
- Put the Tunnels plan in the one-time purchase. Rejected because Comonad pays each month for each user of the relay, as ADR 0005 says for Cloud Pro.
