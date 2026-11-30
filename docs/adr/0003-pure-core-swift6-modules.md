# 0003. Pure Swift 6 core packages isolate parsing and state from OS adapters

Status: Accepted
Date: 2026-11-30
Supersedes: none
Amends: none

## Context

A macOS Host holds Screen Recording and Accessibility privileges. A parser crash, data race, or state bypass in network-facing code creates a direct security risk.

## Decisions

### D1. Cryptography, wire framing, session invariants, rate control, and failover live in pure Swift 6 packages

`CryptoNoise`, `CoreProtocol`, `RateControl`, and `TransportCore` forbid UI and OS capture imports, compile under Swift 6 strict concurrency with `-warnings-as-errors`, ban `!`, `as!`, and `try!`, and enforce per-channel frame size caps before allocation.

## Domain and effects

Terms. Session, Host

```domain
context Protocol
agg  Session @ Sources/CoreProtocol/SessionStateMachine.swift: SessionStateMachine
inv  SES1 Session: unauthenticated sessions reject input and view-only sessions block input while allowing video
step handleIncomingFrame : (SessionStateMachine, string) -> string
law  L1 SES1 session state machine blocks unauthenticated and view-only input   check: tsc
rung R2
```

## Consequences

- Security-critical code compiles and passes tests in seconds without displays, permissions, or simulators.
- Fuzz runs (`VetroFuzz`) catch parser defects before code reaches privileged macOS APIs.

## Alternatives considered

- Put networking, framing, and UI inside one Xcode app target. Rejected because mixing framework state with parsers blocks headless law testing and fuzzing.
