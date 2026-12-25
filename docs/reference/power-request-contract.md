# Power requests to the Mac

This contract gives the facts of issues #146, #209, #210 and #218.
A Client locks the Mac or puts it to sleep from an open Session, or with a quick action and no Session.
A quick action comes from Siri, Shortcuts, Control Center or a widget.
ADR 0012 defines the short connection that a quick action uses.

## One step for the check and the call

- The Host checks the permission of the caller and calls macOS in one step (`Sources/NetworkAdapters/HostSessionArbiter+Termination.swift`, `Sources/NetworkAdapters/HostSessionArbiter+PowerAction.swift`). No revoke, disconnect or new Session can come between the two.
- For a Session, the step needs the open Session with input on. For a quick action, it needs a live Pairing, an open listener and the Tailscale policy.
- `HostPowerCallGate` holds each caller that can still act (`apps/HostMac/Power/HostPowerControl.swift`). View-only, Stop Sharing and Quit clear it.
- The end of a Session clears only the callers of a Session, so a quick action from another Client still works.
- The Host reads the Accessibility permission in the same step.
- When a removal fails, the Host keeps the Client in its list of devices, because the Client stays paired.
- When the owner removes a Client, the arbiter gets the removal first (`HostSessionController.revokePeer`). Each message to an open Session follows. So a Client that stops to read cannot delay a removal, also not its own.

## Holds of an open Session

- A quick Sleep releases the holds of the open Session only after the check, in the same step as the call to macOS.
- The Host takes both holds of a Session in one step (`apps/HostMac/Power/HostSessionHold.swift`). So a quick Sleep at the same time finds the two holds or none.
- A refused quick Sleep does not touch the holds. When macOS rejects the sleep, the Host takes exactly the released holds again.

## One Lock at a time

- One quick Lock runs at a time. A second quick Lock waits for the first one and gives the same answer.
- When the first Lock is refused because its Client lost its Pairing, the second Lock runs itself.
- A quick Sleep of an open Mac starts with this Lock, or it waits for the one that runs. With no locked screen, the Mac does not sleep (`docs/reference/b22-s2-session-end-contract.md`).
- The shared Lock ends when the Host sees the locked screen. The answer does not wait for the Client of an open Session.

## Answer to each request

- The answer to a quick Sleep does not wait for the Client of an open Session. The Host ends that Session after the answer.
- A quick action that is the first to see a lost Accessibility permission gets its answer at once. The Host turns to view-only first, and the message to an open Session follows.
- A Sleep from a Session while another Sleep runs gets the answer "not ready". The Client then keeps its automatic reconnect.

## Time limit for each handshake answer

- Each answer of the Host during a handshake has a limit of 5 seconds. This covers message 2, the ready message and each rejection (`Sources/NetworkAdapters/HostSessionArbiter+HandshakeIO.swift`).
- An answer on the media connection of Dual-WSS has a limit of 10 seconds (`Sources/NetworkAdapters/HostDualWebSocketServer+Probe.swift`).
- At the limit, the Host closes the connection. A Client that stops to read keeps no task and no place on the Host.
- The limit covers pairing, reconnect, the connection check and the quick action, over QUIC and over Dual-WSS.

## Formal model

- `formal/PowerRequestSafety.tla` has two Clients that send Lock or Sleep while a person revokes a Client or turns control off.

## Acceptance criteria

- Given a Session that ends while its Lock is on the way, then the Host does not lock the Mac [criterion:POWER-REQ-1].
- Given a Client that loses its Pairing during a quick action, then the Host does not call macOS. The holds of the open Session stay [criterion:POWER-REQ-2].
- Given two quick Locks at the same time, then the Host locks the Mac one time and answers both [criterion:POWER-REQ-3].
- Given a Client that stops to read, then each handshake answer ends at the limit [criterion:POWER-REQ-4].
- Given a Client in a Session that stops to read, then a Client that the owner removes makes no call to macOS [criterion:POWER-REQ-5].
- Given an accepted Sleep, a second Sleep or a lost permission, then the Client gets its answer at once [criterion:POWER-REQ-6].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| POWER-REQ-1 | `session-lock-authority` | `apps/HostMacTests/HostPowerAuthorityTests.swift` |
| POWER-REQ-2 | `quick-lock-authority`, `power-call-one-step`, `quick-sleep-holds`, `quick-sleep-late-session`, `quick-sleep-view-only` | `apps/HostMacTests/HostPowerAuthorityTests.swift` |
| POWER-REQ-2 | `hold-one-step` | `apps/HostMacTests/HostSessionHoldTests.swift` |
| POWER-REQ-3 | `quick-lock-once`, `quick-lock-after-refusal`, `quick-lock-fresh` | `apps/HostMacTests/HostPowerAuthorityTests.swift` |
| POWER-REQ-4 | `handshake-write-limit` | `Tests/NetworkAdaptersTests/HandshakeWriteDeadlineTests.swift` |
| POWER-REQ-5 | `removed-phone-no-lock`, `stalled-phone-removed`, `failed-removal-listed` | `apps/HostMacTests/HostPeerRemovalTests.swift` |
| POWER-REQ-6 | `quick-sleep-fresh`, `session-sleep-answer`, `lost-permission-answer` | `apps/HostMacTests/HostPowerAnswerTests.swift` |
