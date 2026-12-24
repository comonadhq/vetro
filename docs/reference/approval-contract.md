# Approval Contract

This document gives the rules of an approval: the Mac asks for one exact thing, and a person answers on the phone.
`docs/adr/0020-one-approval-on-the-phone.md` holds the decisions. `docs/adr/0011-protocol-versions-for-v1-features.md` holds the message numbers.

## Messages

- `Sources/CoreProtocol/Approvals.swift` holds the request, the answer and the end. A new function adds a case to `ApprovalSubject`.
- A request carries the seconds that remain, from 1 to 120. It carries no moment, because the clocks of the two devices differ.
- `SessionStateMachine` takes a request and an end only from the Mac, and an answer only from the phone. Each needs feature bit 26.

## Limits

- A request reaches a phone only in an open Session. `#199` adds the alert for a closed app.
- The Mac cannot prove that Face ID ran (ADR 0020 D7).
- An action has no time limit yet, because the test ends at once. The first function with a slow action adds one.
- An iPad from an earlier Pairing must pair again before its first approval.

## Acceptance criteria

- Given the three messages, then each one keeps its bytes, its limits, its direction and bit 26 [criterion:APPROVE-1].
- Given an approval, then the Mac acts one time, also after two answers or a late answer to an earlier request [criterion:APPROVE-2].
- Given a denial, a wrong answer or no answer, then the Mac acts 0 times and tells the phone the end [criterion:APPROVE-3].
- Given a tap on Approve, then only a fresh match with the biometrics of the Pairing sends it, on iPhone and iPad [criterion:APPROVE-6].
- Given a request on the screen, then no other request takes its place. The phone never says more than it knows about the result [criterion:APPROVE-7].
- Given the settings of the Mac, then the owner sends a test and reads its result, or reads why no phone can answer [criterion:APPROVE-8].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| APPROVE-1 | `approval-wire`, `approval-limits`, `approval-direction` | `Tests/CoreProtocolTests/ApprovalProtocolTests.swift` |
| APPROVE-2 | `approval-one-answer`, `approval-late-answer`, `approval-one-open` | `Tests/CoreProtocolTests/ApprovalLedgerTests.swift` |
| APPROVE-2 | `challenge-match` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` |
| APPROVE-3 | `approval-wrong-answer`, `approval-expired` | `Tests/CoreProtocolTests/ApprovalLedgerTests.swift` |
| APPROVE-3 | `challenge-lifetime` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` |
| APPROVE-6 | `approval-needs-check`, `approval-try-again` | `Tests/CoreProtocolTests/ApprovalInboxTests.swift` |
| APPROVE-7 | `approval-no-swap`, `approval-phone-time`, `approval-lost-session`, `approval-queue` | `Tests/CoreProtocolTests/ApprovalInboxTests.swift` |
| APPROVE-8 | `approval-rate` | `Tests/CoreProtocolTests/ApprovalLedgerTests.swift` |
| APPROVE-8 | `sliding-window` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` |

## Formal model

`formal/ApprovalSafety.tla` has two requests, a network with a delay, a right that can end at each step and a log that can fail.
Its rules are one action for each request, a line before each action, no action after the right ended, and no action that nobody read. Each request also ends.
The model has no Face ID. Tests hold that part.
