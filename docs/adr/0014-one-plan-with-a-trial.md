# 0014. One paid plan with a 3-day trial replaces Free and Personal

Status: Accepted
Date: 2026-12-23
Ticket: #267
Supersedes: 0010
Amends: 0004 D1, 0005 D1, 0005 D2, 0008 D1

## Context

ADR 0010 gives a person with one Mac each function for no money. Personal then sells only more Macs, Device Groups and the own Cloudflare Tunnel. A person with one Mac has almost no reason to pay.

New functions made the split harder. Ask, answers to alerts and menu search each needed a rule for Free and Personal. The owner wants one simple offer.

The code is public with the MIT license, and `docs/self-building.md` tells each person how to build both apps with no payment. A free Apple account signs such a build for 7 days, and a paid one for 1 year.

On 2026-12-23, six paid rivals asked $14.99 to $39 a year. The nearest one asks $24.99 a year after 3 free days, or $49.99 once. Nobody bought Vetro yet, so each price can change.

## Decisions

### D1. One plan holds each function for all Macs, at $24.99 a year or $49.99 once

The App Store Client sells one plan with the name Vetro. It holds unlimited Macs, each route on the network of the user, and each function that runs on the devices of the user. Later functions of this kind are included for both buyers. There is no Free plan, no second level and no launch discount.

The yearly subscription starts with 3 free days for a new subscriber. The one-time purchase has no trial, because StoreKit gives a trial only to a subscription. Both product IDs stay.

### D2. A person pairs a Mac and tests the connection before the trial starts

With no plan, the Client opens, pairs a Mac and runs Connection Check. It starts no Session, sends no power action and unlocks no Mac. The trial starts only when the person taps the button, so setup uses none of the 3 days.

When a plan ends, each Pairing stays. The person can still see and remove each paired Mac, and buy again.

> Amended 2026-12-31: with no plan, a person can also open the sample Mac. The Client draws it and keeps it in its own store. It is no Host. It has no Pairing, no key, no Transport Route and no transport, and it starts no Session. It uses none of the 3 free days. Its store refuses each start of a Session.

### D3. The self-build stays the free path, and the Host stays free

The Host is free in each build and holds no payment check. `VETRO_DISABLE_BILLING` still unlocks each function of an own build. The App Store Client and its store text do not name or link the self-build guide, as ADR 0004 D2 says.

### D4. A hosted relay is not a part of the plan and has no price now

Comonad pays for relay traffic each month, so no purchase of D1 includes it. The price of $9.99 a month in ADR 0010 D3 is withdrawn. Block B07 measures real traffic, and a new ADR then sets the price.

## Domain and effects

Terms. Host, Client, Pairing, Session, Transport Route, Entitlement Mode

```domain
context Transport
agg  TailnetNode @ Sources/TransportCore/TailnetNodeState.swift: TailnetNodeState
inv  TN8 TailnetNode: a Client node runs only in the foreground with Remote access on
law  L1 TN8 the Client node never runs in the background  check: tla TailscaleTransportSafety.NodeRunsOnlyInForeground
rung R4
```

## Consequences

- `B11/S3` builds this decision. Its plan block holds the rules of the plan access and their tests.
- The offer fits in one sentence. "Try everything for 3 days, then pay $24.99 a year or $49.99 once."
- `FreeHostRole`, `RouteDenial`, the read-only Mac and the upgrade prompts for each limit go away. `routeAccess` no longer needs a plan.
- The laws TN9 and L11 of ADR 0010 end with the Free plan. TN8 moves to this ADR, and the model keeps `NodeRunsOnlyInForeground`.
- Each text that promises one free Mac changes in the website, the README and the Client before the first sale.
- A purchase that is still valid works with no network, because StoreKit keeps it on the device.
- A person who buys once during a trial keeps a running subscription. The Client must open the page to cancel it at once.
- A sale at 15 percent commission brings $21.24 a year or $42.49 once in the US, before company tax. At 30 percent it brings $17.49 or $34.99.
- The company must keep the promise of included functions to each buyer. A later function that needs a paid service stays outside the plan.

> Amended 2026-12-24: B11/S3 deletes `routeAccess` and `HostAllowance` too. The packages know no plan, and each start path of the Client asks for the plan one time.

## Alternatives considered

- Keep Free with one Mac, as ADR 0010 D1 says. Rejected by the owner, because one offer is simpler and the self-build is free.
- Two levels, with Ask and alerts in the higher one. Rejected by the owner for the same reason.
- A trial of 7 days. The owner chose 3 days. One large study reports that 37 percent of trials of 5 to 9 days pay, against 26 percent of trials of 4 days or less. The length is a store setting, so it can change with no new build of the logic.
- Only a one-time purchase. Rejected, because a yearly plan has a trial, a lower first price and renewals.
