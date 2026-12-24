# Approval Contract

This document gives the rules of an approval: the Mac asks for one exact thing, and a person answers on the phone.
`docs/adr/0020-one-approval-on-the-phone.md` holds the decisions. `docs/adr/0011-protocol-versions-for-v1-features.md` holds the message numbers.

## Messages

- `Sources/CoreProtocol/Approvals.swift` holds the request, the answer and the end. A new function adds a case to `ApprovalSubject`.
- A request carries the seconds that remain, from 1 to 120. It carries no moment, because the clocks of the two devices differ.
- `SessionStateMachine` takes a request and an end only from the Mac, and an answer only from the phone. Each needs feature bit 26.

## Mac

- `ApprovalLedger` holds one open request and 10 requests in 60 seconds at most.
- The request stays open until the Mac wrote the result and told the phone. A second request gets `busy` in that time.
- `HostApprovalDesk.ask(_:on:act:)` asks, waits, checks, writes the log line, checks again and acts. The caller gives only the subject and the action.
- The second check and the action have no wait between them. So View-Only, a stop of the sharing or a lost Session after the approval stops the action.
- `revokePeer` ends the request of the phone before its first wait.
- An answer to a request that is not open gets the end `expired` for its own ID. The open request does not change.
- The handler of the message takes the answer and returns. The wait and the action run in the task of the caller, so an approval does not hold the input.
- The log lines are in the folder `care-audit/approvals`. `makeCareAuditEntry` gives each line the time.
- Settings, Approvals sends a test request. The test does nothing on the Mac.

## Limits

- A request reaches a phone only in an open Session. `#199` adds the alert for a closed app.
- The Mac cannot prove that Face ID ran (ADR 0020 D7).
- An action has no time limit yet, because the test ends at once. The first function with a slow action adds one.
- An iPad from an earlier Pairing must pair again before its first approval.

## Acceptance criteria

- Given the three messages, then each one keeps its bytes, its limits, its direction and bit 26 [criterion:APPROVE-1].
- Given an approval, then the Mac acts one time, also after two answers or a late answer to an earlier request [criterion:APPROVE-2].
- Given a denial, a wrong answer or no answer, then the Mac acts 0 times and tells the phone the end [criterion:APPROVE-3].
- Given View-Only, a removed phone or a lost Session at any moment before the action, then the Mac acts 0 times [criterion:APPROVE-4].
- Given an action, then the log has a line before it. Each line holds the kind, the result and the phone, and no other text [criterion:APPROVE-5].
- Given a tap on Approve, then only a fresh match with the biometrics of the Pairing sends it, on iPhone and iPad [criterion:APPROVE-6].
- Given a request on the screen, then no other request takes its place. The phone never says more than it knows about the result [criterion:APPROVE-7].
- Given the settings of the Mac, then the owner sends a test and reads its result, or reads why no phone can answer [criterion:APPROVE-8].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| APPROVE-1 | `approval-wire`, `approval-limits`, `approval-direction` | `Tests/CoreProtocolTests/ApprovalProtocolTests.swift` |
| APPROVE-2 | `approval-one-answer`, `approval-late-answer`, `approval-one-open` | `Tests/CoreProtocolTests/ApprovalLedgerTests.swift` |
| APPROVE-2 | `challenge-match` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` |
| APPROVE-2 | `host-approval-once`, `host-approval-late` | `apps/HostMacTests/HostApprovalDeskTests.swift` |
| APPROVE-3 | `approval-wrong-answer`, `approval-expired` | `Tests/CoreProtocolTests/ApprovalLedgerTests.swift` |
| APPROVE-3 | `challenge-lifetime` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` |
| APPROVE-3 | `host-approval-refusals` | `apps/HostMacTests/HostApprovalDeskTests.swift` |
| APPROVE-4 | `host-approval-last-look`, `host-approval-withdrawn-late` | `apps/HostMacTests/HostApprovalDeskTests.swift` |
| APPROVE-4 | `host-approval-view-only`, `host-approval-removed`, `host-approval-stopped`, `host-approval-disconnect` | `apps/HostMacTests/HostApprovalTests.swift` |
| APPROVE-5 | `host-approval-log-first`, `host-approval-log` | `apps/HostMacTests/HostApprovalDeskTests.swift` |
| APPROVE-6 | `approval-needs-check`, `approval-try-again` | `Tests/CoreProtocolTests/ApprovalInboxTests.swift` |
| APPROVE-7 | `approval-no-swap`, `approval-phone-time`, `approval-lost-session`, `approval-queue` | `Tests/CoreProtocolTests/ApprovalInboxTests.swift` |
| APPROVE-8 | `approval-rate` | `Tests/CoreProtocolTests/ApprovalLedgerTests.swift` |
| APPROVE-8 | `sliding-window` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` |
| APPROVE-8 | `host-approval-test`, `host-approval-locked`, `host-approval-not-asked`, `host-approval-sentences` | `apps/HostMacTests/HostApprovalTests.swift` |

## Formal model

`formal/ApprovalSafety.tla` has two requests, a network with a delay, a right that can end at each step and a log that can fail.
Its rules are one action for each request, a line before each action, no action after the right ended, and no action that nobody read. Each request also ends.
The model has no Face ID. Tests hold that part.
