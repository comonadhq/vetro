# 0012. Short authenticated Noise connections run Lock and Sleep without opening a Session

Status: Accepted
Date: 2026-12-18
Ticket: #169
Supersedes: none
Amends: 0011
Amended by: 0037

## Context

Users trigger Lock and Sleep from Siri, Shortcuts, Control Center, and Widgets (`#169`).
Opening a full remote desktop Session to lock or sleep a Mac starts screen capture and allocates media lanes.
It also preempts an active Session and risks rendering frames on a locked Client.

`HandshakeWireMode.probe` (`0x03`) already proves mutual `Noise_IK` authentication across QUIC and Dual-WSS without preempting an active Session (`Sources/NetworkAdapters/HandshakeWireCodec.swift`).
`B06` invariant `FN4` requires every full `ControlSession` (`0x01` pairing and `0x02` reconnect) to complete protocol 11 `hello` and `welcome` before application frames.

## Decisions

### D1. Add `HandshakeWireMode.powerAction` (`0x04`) and `ProtocolFeatureSet` bit 10 at protocol version 11

`ControlMessage.currentProtocolVersion` stays at 11 (`index D33`).
`ProtocolFeatureSet` allocates bit 10 (`shortNoisePowerAction = 1 << 10`) inside `v1Baseline`.
Older protocol 11 peers stay interoperable on full Sessions without bit 10, and reject mode `0x04` cleanly with `invalidHandshakeHeader`.

`HandshakeWireMode` adds `powerAction = 0x04` with wire framing `[0x04][2-byte BE length][Noise_IK message 1]`.
After mutual `Noise_IK` authentication, the Client encrypts the domain-separated tag `vetro-power-confirm-v1`, and the Host replies with `vetro-power-ready-v11`.
This mode runs on QUIC or the Dual-WSS control socket only.
It opens 0 media sockets, starts 0 capture streams, and never preempts an active Session or consumes a handshake slot.

### D2. Reconcile `HandshakeWireMode.powerAction` with `B06 FN4` through strict single-frame allowlisting

`B06 FN4` continues to govern every full `ControlSession` (`0x01` and `0x02`).
`HandshakeWireMode.powerAction` (`0x04`) is a separate single-shot RPC mode that never creates a `SessionStateMachine` and never enters `runActiveSessionLoop`.

Before accepting a power frame, the Host verifies peer authorization, revoke marks, listener epoch, update lock, and Tailscale peer policy.
The Host reads at most one encrypted `.control` `WireFrame` up to 1024 plaintext bytes within `handshakeTimeoutSeconds`.
Only `ControlMessage.lockMac(requestID:)` and `ControlMessage.sleepMac(requestID:)` are allowed.
Any other message, channel, or oversized payload closes the connection immediately with 0 power calls.

Before invoking `lockScreen()` or `sleepSystem()`, the Host checks live hosting state, view-only policy, Accessibility trust, and current peer revocation state.
View-only or untrusted Accessibility returns `PowerActionStatus.refusedViewOnly` with 0 OS power calls.
Lock never disconnects an active Session and releases only an active display hold.
Sleep serializes with in-Session sleep, returns `PowerActionResult(.done)` over the short Noise channel, and ends any active Session with `RevokeSessionReason.hostSleeping`.

> Amended 2026-12-24: `#210` and `#218` put the check of the Client and the call to macOS in one step on the arbiter. A revoke, a closed listener or a changed Tailscale policy can no longer come between the two. The Host releases the holds of an active Session only in that step, so a refused Client does not touch them. One quick Lock runs at a time. A second quick Lock waits for the first one and gives the same answer. The contract is `docs/reference/power-request-contract.md`.

> Amended 2026-12-24: `#209` gives each handshake answer of the Host the handshake limit. At the limit the Host closes the connection.

> Amended 2026-12-24: `B21/S3` (`#243`) adds `HandshakeWireMode.status` (`0x05`), a second mode of the short connection for one reading of the Mac.
>
> A widget needs the free disk space and the memory of the Mac, and it must not start a Session.
> Mode `0x04` stays for Lock and Sleep only. Mode `0x05` has the same framing, and its own tags `vetro-status-confirm-v1` and `vetro-status-ready-v11`.
> It takes only `ControlMessage.hostStatus(.ask)` (tag 62) and gives one `reading` or `notReady`. A Session never takes tag 62.
>
> A Host with an older Vetro rejects mode `0x05` with `invalidHandshakeHeader`. The present probe then proves the key of the Mac, but not the reason of the rejection. So this answer never deletes a reading.
> A new message in mode `0x04` closes the connection of an older Host, which looks the same as a lost network.
>
> The Host makes the checks of D2 for the phone before it reads and before it answers.
> View-Only, a missing Accessibility permission and a locked screen do not stop an answer, because the request only reads.
> At most 4 status requests of paired phones run at the same time, apart from the limit for Lock and Sleep.
>
> The Client does not ask for the App Lock before a status request. iOS already asks for an unlocked phone, and the answer holds no name, file or app.
> It finds the address as Lock and Sleep do: the first address that answers a question gets the request (`docs/reference/first-answer-contract.md`).

> Amended 2026-12-25: `#168` makes each Sleep from the Client lock the Mac first, because macOS can wake with no password. The Host sleeps only after macOS reports the lock. With no lock in time, it stays awake and returns `PowerActionStatus.failed`.

> Amended 2026-12-25: `#243` changes when a request in mode `0x04` or `0x05` takes its place. The Host takes it only after the confirmation of the Client, as the reconnect does since `#131`.
>
> The first Noise message has no proof of time. So a copy of it passed the check of the Pairing and held a place until the handshake limit of 5 seconds.
> A copy cannot give the confirmation, so it takes no place now. When no place is free, the Host sends `hostBusy` as an authenticated final rejection.

> Amended 2026-12-31: ADR 0037 adds `HandshakeWireMode.wordLine` (`0x06`). It has the framing and the checks of the short modes, but it is not a single request. It stays open and has its own allowlist: the closed messages of `PhoneWords` and `MacEar`. It never takes a `ControlMessage`, and a tunnel gets no line.

## Domain and effects

Terms. Host, Client, Session, Transport Route

```domain
context Protocol
agg  ShortPowerRPC @ Sources/NetworkAdapters/HostSessionArbiter+PowerAction.swift: HostSessionArbiter
inv  SP1 ShortPowerRPC: mode 0x04 accepts only lockMac or sleepMac from authorized non-revoked peers and closes after one reply
inv  SP2 ShortPowerRPC: view-only, untrusted Accessibility, revoked peers, and non-power frames run 0 Host power calls
inv  SP3 ShortPowerRPC: mode 0x04 never preempts an active Session on Lock and never opens media lanes or capture streams
step sendPowerAction : PowerActionKind -> Eff<never, NetworkAdapterError, PowerActionResult>
law  L1 SP1 mode 0x04 rejects unauthorized peers, revoked peers, and non-power frames with 0 power calls  check: prop short-noise-power-action
law  L2 SP2 view-only mode and untrusted Accessibility return refusedViewOnly with 0 OS calls  check: prop short-noise-power-action
law  L3 SP3 Lock preserves an active Session while Sleep ends it cleanly with hostSleeping  check: tla ShortNoisePowerAction.NoPowerCallWhenBlocked
rung R4
```

## Consequences

- Siri, Shortcuts, Control Center, and Widgets lock or sleep a reachable Mac over LAN, Tailscale, or Cloudflare Tunnel.
- The flow renders 0 video frames and causes 0 Session preemption on Lock.
- `B06 FN4` remains intact for every full `ControlSession`, while `0x04` stays tightly bounded to one authenticated request and one typed reply.
- Clients talking to an older protocol 11 Host receive a typed `hostDoesNotSupportQuickPower` error instead of hanging or opening an unwanted video Session.

## Alternatives considered

- Open a full `ControlSession` (`0x02`), exchange `hello` and `welcome`, send `lockMac` or `sleepMac`, and disconnect. Rejected because it preempts any active Session, initializes media lanes on Dual-WSS, and starts video capture setup.
- Bump `ControlMessage.currentProtocolVersion` to 12. Rejected by `index D33`, which keeps protocol 11 across `B08`, `B18`, and `B07`.
- Allow an unauthenticated or widget-extension-direct power call without Keychain Noise keys. Rejected by `B08 D2` and the Vetro security model, which require mutual Noise authentication for every Host action.
