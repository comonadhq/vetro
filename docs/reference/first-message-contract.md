# The first messages of a connection

This contract gives the facts of issue #139.
A Host reads these messages before it knows the Client, so each one has a limit.
A Client reads the answers before it knows the Host, so it trusts only an answer inside the Noise channel.

## Who can stop a pairing

- A decision of the Host goes to the Client inside the Noise channel, as soon as the channel exists. The decisions are: device not paired, Host busy, code replaced, digits refused, temporary tunnel refused, device not saved and Tailscale account refused (`NetworkAdapterError.isDecisionOfTheHost`).
- A decision that a Client reads outside the Noise channel can come from any device on the network. The Client then tries the next address, also the next address of the same name (`Sources/NetworkAdapters/NetworkAdapterError.swift`, `apps/ClientApple/Pairing/QRScannerAdapter.swift`).
- After the person sees the digits of a manual pairing, the Client tries no other address. So the owner gets one question.
- Without the Noise channel, the Host can only say that a code is old, that a message is damaged or that the Tailscale check failed.

## Acceptance criteria

- Given a forged answer on one address, then the pairing uses the next address [criterion:FIRST-MSG-1].
- Given a decision of the Host after the Noise channel exists, then the Client gets it inside the channel [criterion:FIRST-MSG-2].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| FIRST-MSG-1 | `forged-rejection-is-a-route` | `Tests/NetworkAdaptersTests/ForgedRejectionTests.swift` |
| FIRST-MSG-1 | `forged-rejection-next`, `forged-first-address` | `apps/ClientAppleTests/ClientPairingTests+ForgedRejection.swift` |
| FIRST-MSG-2 | `host-decision-is-signed` | `Tests/NetworkAdaptersTests/ForgedRejectionTests.swift` |
