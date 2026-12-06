# 0009. CoreProtocol upgrades to version 3 for the Client sign-in request

Status: Accepted
Date: 2026-12-05
Ticket: #31
Supersedes: none
Amends: 0007
Amended by: 0011

## Context

ADR 0007 D2 upgraded `CoreProtocol` to `protocolVersion = 2`. `ControlMessage` has 16 tags at version 2.

A Client that has no tailnet sign-in yet can ask the Host to open the Tailscale sign-in page on the Mac. That needs a new control message at tag 17. A version 2 peer throws `unknownMessageTag` on tag 17 and drops the Session with no reason that the user can act on.

Two Host betas are public, and internal TestFlight Clients read only QR v2. Beta users already update both apps together for QR v2.

## Decisions

### D1. The Client sign-in request at tag 17 raises the protocol version from 2 to 3

The Host and the Client move to `protocolVersion = 3`, and tag 17 carries the Client sign-in request. A version 2 hello fails at once with the update line, as a version 1 hello fails at version 2. Only the Host takes tag 17, and only after hello. The Host opens the URL only after one pure check and one owner click, as plan decisions D18 and D31 of B10 say.

## Domain and effects

Terms. Host, Client, Session, Pairing

```domain
context Transport
agg  TailnetNode @ Sources/TransportCore/TailnetNodeState.swift: TailnetNodeState
inv  TN6 TailnetNode: the Host opens a Client sign-in URL only for https login.tailscale.com /a/<code>, from a LAN Session, after an owner click
step checkSignInApprovalURL : String -> Eff<never, TailnetApprovalURLRejection, TailnetApprovalURL>
law  L7 TN6 the Host opens an approval URL only after an owner click  check: tla TailscaleTransportSafety.ApprovalOpensOnlyAfterClick
rung R4
```

## Consequences

- A version 2 Host or Client cannot start a Session with a version 3 peer. Beta users must update both apps together again.
- An old peer fails at hello with the update line, not with a dropped Session in the middle of use.
- The codec law, the fuzz target and the hello tests cover tag 17 and version 3.

## Alternatives considered

- Keep version 2 and add a capability field to welcome. Rejected because it is also a wire change and adds a second version rule.
- Send the sign-in URL in an existing message. Rejected because no existing message has the owner-click contract, and a shared tag hides the new rule from the codec law.
