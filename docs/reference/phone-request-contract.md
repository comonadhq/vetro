# Power and wake requests of the phone

This contract gives the facts of issues #211, #217, #219, #220, #221 and #225.
A quick action is a Lock or a Sleep with no Session. A wake sends the start signal to a Mac on the local network.
Both come from Siri, Shortcuts, Control Center or a widget.

## A phone that locks

- `DeviceLockWatch` listens for the lock of the phone while a quick action or a wake runs (`apps/ClientApple/Security/DeviceLockWatch.swift`). When iOS closes the protected data after the lock, it stops the request at once.
- The watch is a part of each request. So it also works with no app window and with no app process before the request.
- The person then reads "This device is locked. Unlock it, then try again." When the phone already sent the quick action, the person reads that no confirmation came.
- A quick action that fails its handshake looks for an older Host with a second connection. The phone asks for its permission again before that (`Sources/NetworkAdapters/ClientQuicTransport+PowerAction.swift`, `Sources/NetworkAdapters/ClientDualWebSocketTransport+PowerAction.swift`).

## Another Mac at the address

- A router can give the address of a Mac to another Mac. That Mac cannot read the message, and its answer proves nothing about the pairing.
- A quick action then tries the next route. With no other route, the person reads that another Mac answers. A wake waits for its own Mac.
- Only the paired Mac can say that it does not know this device, inside the encrypted channel.

## A Mac that a person removes

- To remove a Mac also stops its running quick action and clears its waiting Control Center request (`apps/ClientApple/State/WorkspaceStore+Power.swift`). Requests for other Macs stay.
- The phone does this after the Keychain confirms the removal. A removal that fails stops nothing.

## A quick Sleep and the reconnect

- While a quick Sleep runs, no reconnect dials that Mac (`QuickSleepHold` in `apps/ClientApple/State/WorkspaceStore+Power.swift`). A dial that runs stops first. A Session that drops in this time also waits.
- When the Mac may sleep, the reconnect ends. When the Mac refuses the Sleep, or the phone does not reach the Mac, the reconnect starts again.
- The first screen does not check that Mac while a quick Sleep runs. When its Session drops and the Mac may sleep, the row and the widget say Asleep.
- When the Mac refuses a quick action, or this phone itself, inside the encryption, it is awake. A row and a widget that say Asleep then say Awake, also when Siri starts the app with no window. Locked stays.
- The answer "not ready" to a Sleep is different, because the Mac also gives it while another Sleep runs. The state then stays. A refusal also changes no state that is newer than its request.
- After a refused Sleep, a later loss of the Session then starts a reconnect, also after an earlier Sleep with no answer.
- Two quick Sleeps for one Mac share this rule. The reconnect starts again only after the last one, and only when none of them may have reached the Mac.
- All else changes the reconnect as it does with no quick Sleep: a lock, the background, a removed Mac, a new network and the person.
- A quick Lock and a request for another Mac do not touch the reconnect.

## One wake for each Mac

- A second wake request for the same Mac stops the first one. Both people read the answer of the second one.
- A wake sends to at most 4 different network addresses, in their order (`HostWakeInfo.firstUniqueAddresses`).
- The Host gives no address of a network port that has only a 169.254 address, because the phone never sends there.

## Actions that open a Mac

- Each action that opens a Mac asks for an unlocked device: Connect to a Computer, Connect to Device Group and the Control Center button. The archive check reads this value from the built app and from the widgets.
- iOS asks before it runs the action. Apple does not promise that Siri hides a name before that.

## The kind of a first message

- A connection and a connection check start with the same kind of first message. One byte outside the encryption names the kind.
- The phone also writes the kind inside the encrypted part (`HandshakeWireMode.sealedKind` in `Sources/NetworkAdapters/HandshakeWireCodec.swift`). The Host refuses the message when the two do not agree. So a device between the two sides cannot turn a check of this app into a Session.
- A quick action has its own confirmation text, so it needs no such name.
- The question for the status of the Mac is new, so no earlier app sends it. The Host refuses it when the kind is missing or different.
- An earlier app names no kind, and an earlier Host does not read it. So the kind stops no earlier build, and the protocol version stays 11. Over a tunnel, an earlier build stops for another reason (`docs/reference/encryption-core-contract.md`).
- A device between the two sides can still change the kind of a message from an earlier app, until the person updates the app.

## Formal model

- `formal/PhoneRequestSafety.tla` has three requests of one phone, a lock, a removed Mac and a reconnect.

## Acceptance criteria

- Given a phone that closes its protected data during a quick action or a wake, then it sends nothing more [criterion:PHONE-REQ-1].
- Given a phone that locks after a failed handshake, then it opens no second connection [criterion:PHONE-REQ-2].
- Given a Mac that a person removes, then its requests end and requests for other Macs stay [criterion:PHONE-REQ-3].
- Given a quick Sleep during a reconnect to that Mac, then the reconnect stops. A refused Sleep starts it again [criterion:PHONE-REQ-4].
- Given two wake requests for one Mac, then only the second one sends. A wake sends to at most 4 addresses, and none is of a port with only a 169.254 address [criterion:PHONE-REQ-5].
- Given an action that opens a Mac, then it asks for an unlocked device [criterion:PHONE-REQ-6].
- Given a first message that names its kind, when a relay changes the kind outside, then the Host refuses it [criterion:PHONE-REQ-7].
- Given another Mac at the saved address, then a quick action uses the next route, a wake waits, and 0 texts ask for a new pairing [criterion:PHONE-REQ-8].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| PHONE-REQ-1 | `fallback-ends-at-lock` | `apps/ClientAppleTests/PhonePowerRequestTests.swift` |
| PHONE-REQ-2 | `locked-phone-no-probe` | `Tests/NetworkAdaptersTests/QuickPowerPermissionTests.swift` |
| PHONE-REQ-3 | `removed-mac-no-action`, `removed-mac-no-request` | `apps/ClientAppleTests/PhonePowerRequestTests.swift` |
| PHONE-REQ-4 | `quick-sleep-ends-reconnect`, `quick-sleep-closes-dial`, `refused-sleep-reconnects`, `other-action-keeps-reconnect`, `two-quick-sleeps`, `drop-during-quick-sleep`, `ended-reconnect-stays-ended` | `apps/ClientAppleTests/QuickSleepReconnectTests.swift` |
| PHONE-REQ-4 | `uncertain-sleep-state`, `refusal-proves-awake`, `refusal-ends-asleep`, `refusal-ends-saved-asleep`, `late-refusal-keeps-asleep`, `late-refusal-keeps-newer-asleep`, `refused-phone-ends-asleep` | `apps/ClientAppleTests/QuickSleepMacStateTests.swift` |
| PHONE-REQ-5 | `wake-replaced`, `wake-other-mac` | `apps/ClientAppleTests/ReplacedWakeTests.swift` |
| PHONE-REQ-5 | `wake-address-limit` | `Tests/NetworkAdaptersTests/WakeOnLANClientTests.swift` |
| PHONE-REQ-5 | `wake-no-link-local` | `apps/HostMacTests/HostWakeOnLANTests.swift` |
| PHONE-REQ-6 | `launch-needs-unlock` | `apps/ClientAppleTests/VetroAppIntentsTests.swift` |
| PHONE-REQ-8 | `quick-action-another-mac` | `Tests/NetworkAdaptersTests/QuickActionRouteTests.swift` |
| PHONE-REQ-8 | `wake-another-mac` | `Tests/NetworkAdaptersTests/WakeOnLANClientTests.swift` |
| PHONE-REQ-7 | `first-message-kind` | `Tests/NetworkAdaptersTests/FirstMessageKindTests.swift` |
