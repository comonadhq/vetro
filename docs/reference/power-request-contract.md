# Power requests to the Mac

This contract gives the facts of issues #146, #209, #210 and #218.
A Client locks the Mac or puts it to sleep from an open Session, or with a quick action and no Session.
A quick action comes from Siri, Shortcuts, Control Center or a widget.
ADR 0012 defines the short connection that a quick action uses.

## How a quick action finds the Mac

- A quick action asks its saved addresses with the rule of the first answer (`docs/reference/first-answer-contract.md`). It also asks each device of the local network whose record has the fingerprint of the Mac (`Sources/NetworkAdapters/NearbyMacs.swift`).
- So an old widget at home reaches a Mac that has a new address, with no Session before. This also works when the app is not open.
- The name and the fingerprint of a record prove nothing. The question proves the key of the Mac inside the encrypted channel. A device that does not prove it gets no request.
- Each record gets one question, and all of them run at the same time. So one silent device with one copied record does not hide the Mac. At most 8 records get a question.
- The request goes to one address at a time. The next address gets it only when the request did not leave the phone. After a lost reply, the phone sends nothing more and says that the result is not known.
- Each IP address of a saved name gets an equal part of the 5 seconds. So a silent one leaves time for the next one.
- The limit of an address ends when the request leaves the phone. The reply then has 5 seconds of its own, so nothing cuts a request that is on its way.
- All addresses together get 20 seconds. After that, the phone starts no new address and shows the best reason.
- iOS does not tell the phone that Local Network is off for Vetro. So the sentence for a silent Mac names this setting too.
- The status of the widget uses the same search.

### What a device in the same network can still do

- It can stop a quick action. One way is 8 copied records that arrive before the record of the Mac. A second way is to pass the question on to the Mac and then to drop the request.
- The person then reads that the Mac did not answer, or that it did not confirm the action.
- It cannot read, change, repeat or start a request. The request stays inside the encrypted channel with the Mac.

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

- `formal/NearbyPower.tla` has one saved address and two records of the local network. Each one can be the Mac, a silent device or a stranger, and a reply can get lost.
- `formal/QuickActionTime.tla` has three addresses with one or two IP addresses. It holds the time of each address, of all addresses and of the reply.

## Acceptance criteria

- Given a Session that ends while its Lock is on the way, then the Host does not lock the Mac [criterion:POWER-REQ-1].
- Given a Client that loses its Pairing during a quick action, then the Host does not call macOS. The holds of the open Session stay [criterion:POWER-REQ-2].
- Given two quick Locks at the same time, then the Host locks the Mac one time and answers both [criterion:POWER-REQ-3].
- Given a Client that stops to read, then each handshake answer ends at the limit [criterion:POWER-REQ-4].
- Given a Client in a Session that stops to read, then a Client that the owner removes makes no call to macOS [criterion:POWER-REQ-5].
- Given an accepted Sleep, a second Sleep or a lost permission, then the Client gets its answer at once [criterion:POWER-REQ-6].
- Given a Mac with a new address in the same network, then a quick action reaches it one time. A device with a copied record gets no request, and one copied record does not hide the Mac [criterion:POWER-REQ-7].
- Given a silent IP address of a saved name, then the next one gets the request. No address starts after 20 seconds. A request that left the phone keeps its time for the reply [criterion:POWER-REQ-8].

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
| POWER-REQ-7 | `quick-nearby-address`, `quick-nearby-stranger`, `quick-nearby-once`, `quick-nearby-no-reply`, `quick-nearby-questions` | `Tests/NetworkAdaptersTests/NearbyMacTests.swift` |
| POWER-REQ-7 | `quick-nearby-widget` | `apps/ClientAppleTests/NearbyPowerIntentTests.swift` |
| POWER-REQ-7 | `quick-nearby-text` | `apps/ClientAppleTests/RouteDiagnosticCopyTests.swift` |
| POWER-REQ-8 | `quick-two-ips`, `quick-reply-time`, `quick-total-limit` | `Tests/NetworkAdaptersTests/QuickActionTimeTests.swift` |
