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
- The action starts in the time of the request. `WorkLimit` ends the wait for the Keychain and for the log at that time. The end is then `expired`, and the log gets it too.
- A caller can stop its own task, for example when the agent went away. The end is then `withdrawn`, also after the approval, and it does not count as a refusal.
- The caller gets a closure that tells if the time still runs. A caller with its own waits looks at it directly before the act.
- The second check and the action have no wait between them. So View-Only, a stop of the sharing or a lost Session after the approval stops the action.
- `HostSessionController.revokePeer` ends the Session of the phone before its first wait. This ends its request, a step of Ask and an answer to a followed window. A new request does not reach the phone.
- An answer to a request that is not open gets the end `expired` for its own ID. The open request does not change.
- The handler of the message takes the answer and returns. The wait and the action run in the task of the caller, so an approval does not hold the input.
- The log lines are in the folder `care-audit/approvals`. `makeCareAuditEntry` gives each line the time.
- Notifications of the Mac keep the request and its end with the phone that got the request. This holds also when another phone has the Session at the end.
- Settings, Approvals sends a test request. The test does nothing on the Mac.

## Phone

- `ApprovalInbox` holds the request that shows. A new request waits behind an open panel. It takes the place of a result that shows only in the strip.
- The phone counts from the arrival of the request, and it stops 2 seconds earlier than the seconds in the request. A request that needed longer on its way shows too much time.
- The Mac decides. When it ends the request first, the phone shows that end at once.
- The first Approve of a visit starts `MacUnlockBiometricAuthenticator.checkPerson(reason:)`, and only a match sends `approved`. The next ones in the same visit send it with one tap. With Strict, each Approve starts a check. With Never, a tap sends it while the biometrics of the Pairing are the same (ADR 0034).
- The phone changes to "waits for the Mac" just before the send. From then on, only the Mac or a lost Session ends the request.
- One Face ID prompt runs at a time. An approval does not start during an unlock of the Mac, and an unlock does not start during an approval.
- The prompt makes the app inactive. Vetro does not cover the request or lock itself in that time, as for the unlock of the Mac.
- The background, App Lock, the end of the plan and the end of the Session stop the prompt.

## Screen

- A request comes as a strip: who asks, the kind and the time that the phone counts. It has one button, Review, and no answer.
- `phone-messages-contract.md` says when the strip shows, where it stands and which messages stay in reach with it.
- An open page stays open. Only Review closes it. The page of a photo transfer comes back after the answer (`b22-s1-photos-and-images-contract.md`).
- Review opens the panel in the place of the trackpad and the keyboard. In a wide window it is a column beside the picture. The picture stays visible, and pinch to zoom works.
- While the panel is open, keys, taps and drags do not reach the Mac. Keys that a person holds go up.
- Approve and Deny ignore a tap in the first 0.7 seconds, because a finger can still be on its way from the keyboard.
- The panel does not change the size that the Mac uses for the Vetro Display.
- The red badge of the microphone stays above the panel. The panel starts below it.
- At the accessibility text sizes, the panel covers the picture.
- Approve works after the end of the text was on the screen, for each kind of request. A jump past the end counts too, for example a page scroll with VoiceOver. When all of the text fits, that is at once. Deny works at once. At the accessibility text sizes, the hint about Approve stands above the note, so the note is the end of the text.
- On an open foldable iPhone in portrait, the picture gives some of its height to the panel. So a short command fits, and Approve is on at once.
- Both answers stay on the screen when the panel is 500 points high or more. On a lower screen with a larger text than usual, the person scrolls to them.
- After the Mac ended the request, Approved and Denied close the panel after 2 seconds and the strip after 6 seconds. Each other result stays until the person closes it.
- The strip drops a request that the Mac withdrew before anybody opened it, with no message. A request that a person opened keeps its end in the strip, also after a lost Session.
- A result rests for 0.7 seconds. A tap for Approve or Review in the last moment does not close it.
- After an answer, the time goes away. The phone says "sending" until the answer leaves, and then that it waits for the Mac.
- App Lock hides the request. The lock page says that a Mac waits, with no name and no kind. This holds also for a request behind an old result.
- The reason why Approve is missing or failed stays with the answers at each text size, and VoiceOver speaks it.
- VoiceOver speaks the arrival, the last 10 seconds and each result that shows. The gesture to go back closes the panel and denies nothing.
- `ApprovalCopy.swift` holds the texts of each kind and each result. A new kind does not compile without its texts.

## Limits

- With no open Session, a request reaches a phone only when alerts are on in both apps (`approval-alert-contract.md`).
- The Mac cannot prove that Face ID ran (ADR 0020 D7).
- An action that started can end after the time of the request. The Mac then gives its real result.
- An iPad from an earlier Pairing confirms on the Mac before its first approval, or pairs again with an older Mac.

## Acceptance criteria

- Given the three messages, then each one keeps its bytes, its limits, its direction and bit 26 [criterion:APPROVE-1].
- Given an approval, then the Mac acts one time, also after two answers or a late answer to an earlier request [criterion:APPROVE-2].
- Given a denial, a wrong answer or no answer, then the Mac acts 0 times and tells the phone the end [criterion:APPROVE-3].
- Given that the time, the Session, the Pairing or the right ends before the action, then the Mac acts 0 times [criterion:APPROVE-4].
- Given an action, then the log has a line before it. Each line holds the kind, the result and the phone, and no other text [criterion:APPROVE-5].
- Given a tap on Approve, then only a match of this visit with the biometrics of the Pairing sends it, on iPhone and iPad. With Strict, only a fresh match does [criterion:APPROVE-6].
- Given a request on the screen, then no other request takes its place. The phone never says more than it knows about the result [criterion:APPROVE-7].
- Given the settings of the Mac, then the owner sends a test and reads its result, or reads why no phone can answer [criterion:APPROVE-8].
- Given a request on the phone, then an answer is possible only in the panel that Review opens, beside the picture [criterion:APPROVE-9].
- Given a text that is longer than the panel, then Approve works only after its end was on the screen. The last line is clear when Approve is on [criterion:APPROVE-10].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| APPROVE-1 | `approval-wire`, `approval-limits`, `approval-direction` | `Tests/CoreProtocolTests/ApprovalProtocolTests.swift` |
| APPROVE-2 | `approval-one-answer`, `approval-late-answer`, `approval-one-open` | `Tests/CoreProtocolTests/ApprovalLedgerTests.swift` |
| APPROVE-2 | `challenge-match` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` |
| APPROVE-2 | `host-approval-once`, `host-approval-late` | `apps/HostMacTests/HostApprovalDeskTests.swift` |
| APPROVE-2 | `client-approval-once` | `apps/ClientAppleTests/ClientApprovalTests.swift` |
| APPROVE-3 | `approval-wrong-answer`, `approval-expired` | `Tests/CoreProtocolTests/ApprovalLedgerTests.swift` |
| APPROVE-3 | `challenge-lifetime` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` |
| APPROVE-3 | `host-approval-refusals` | `apps/HostMacTests/HostApprovalDeskTests.swift` |
| APPROVE-4 | `host-approval-last-look`, `host-approval-last-time`, `host-approval-withdrawn-late`, `host-approval-late-act`, `host-approval-cancelled` | `apps/HostMacTests/HostApprovalDeskTests.swift` |
| APPROVE-4 | `host-approval-view-only`, `host-approval-removed`, `host-approval-removing`, `host-approval-stopped`, `host-approval-disconnect` | `apps/HostMacTests/HostApprovalTests.swift` |
| APPROVE-4 | `client-approval-ends-check` | `apps/ClientAppleTests/ClientApprovalTests.swift` |
| APPROVE-5 | `host-approval-log-first`, `host-approval-log` | `apps/HostMacTests/HostApprovalDeskTests.swift` |
| APPROVE-5 | `host-approval-history` | `apps/HostMacTests/HostApprovalHistoryTests.swift` |
| APPROVE-6 | `approval-needs-check`, `approval-try-again` | `Tests/CoreProtocolTests/ApprovalInboxTests.swift` |
| APPROVE-6 | `client-approval-no-match`, `client-approval-deny`, `client-approval-policy`, `client-approval-pairing`, `client-approval-ipad` | `apps/ClientAppleTests/ClientApprovalTests.swift` |
| APPROVE-6 | `client-approval-app-lock`, `client-approval-prompt-visible`, `client-approval-background`, `client-approval-one-prompt`, `client-approval-lock-message` | `apps/ClientAppleTests/ClientApprovalTests.swift` |
| APPROVE-7 | `approval-no-swap`, `approval-phone-time`, `approval-lost-session`, `approval-queue` | `Tests/CoreProtocolTests/ApprovalInboxTests.swift` |
| APPROVE-7 | `client-approval-unknown`, `client-approval-time` | `apps/ClientAppleTests/ClientApprovalTests.swift` |
| APPROVE-8 | `approval-rate` | `Tests/CoreProtocolTests/ApprovalLedgerTests.swift` |
| APPROVE-8 | `sliding-window` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` |
| APPROVE-8 | `host-approval-test`, `host-approval-locked`, `host-approval-not-asked`, `host-approval-sentences` | `apps/HostMacTests/HostApprovalTests.swift` |
| APPROVE-6 | `client-approval-review` | `apps/ClientAppleTests/ClientApprovalTests.swift` |
| APPROVE-7 | `client-approval-next`, `client-approval-strip-result`, `client-approval-opened`, `client-approval-rest` | `apps/ClientAppleTests/ClientApprovalTests.swift` |
| APPROVE-7 | `approval-words`, `approval-lock-page` | `apps/ClientAppleTests/ApprovalPanelTests.swift` |
| APPROVE-9 | `client-approval-pages`, `client-approval-unlock` | `apps/ClientAppleTests/ClientApprovalTests.swift` |
| APPROVE-9 | `approval-panel-beside`, `approval-picture-stays`, `approval-large-text` | `apps/ClientAppleTests/ApprovalPlacementTests.swift` |
| APPROVE-9 | `session-places-answer` | `apps/ClientAppleTests/SessionPlacesTests.swift` |
| APPROVE-9 | `approval-panel-input`, `approval-panel-held-key`, `approval-short-result`, `approval-large-answers`, `approval-large-reason`, `approval-strip-no-answer` | `apps/ClientAppleTests/ApprovalPanelTests.swift` |
| APPROVE-9 | `approval-panel-race` | `apps/ClientAppleUITests/AnswerPanelUITests.swift` |
| APPROVE-10 | `approval-end-of-text`, `approval-end-clear`, `approval-long-line` | `apps/ClientAppleTests/ApprovalReadTests.swift` |
| APPROVE-10 | `approval-open-foldable` | `apps/ClientAppleTests/ApprovalPlacementTests.swift` |

## Formal model

`formal/ApprovalSafety.tla` has two requests, a network with a delay, a right that can end at each step and a log that can fail.
It has these rules:

- One request gives one action at most.
- Each action has a line before it.
- No action comes after the end of the right or of the time.
- No action comes for a request that nobody read.
- Each request ends, also with a log that never answers.

The model has no Face ID. Tests hold that part.

`formal/ApprovalReading.tla` has two requests, a text that is longer than the panel and a change of the text size. It has these rules:

- No approval comes for a text whose end was not on the screen.
- A text counts as read only for its own request.
- A person can reach the end of each open text.
