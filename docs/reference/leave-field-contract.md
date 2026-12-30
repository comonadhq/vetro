# Leave Field Contract

This document gives the rules of Leave the Field (`#257`). A password field of an app is open on the unlocked Mac, and the person on the phone leaves it.
ADR 0013 and ADR 0023 hold the decisions and limits. `b20-s1-screen-models-contract.md` holds the rules for blocked input.

> Updated 2026-12-30: Current Hosts allow manual authenticated input, Client-to-Host text paste, and iOS password manager AutoFill during unlocked Secure Input (ADR 0023), so they no longer send `InputBlockReason.passwordField`. Leave the Field stays implemented on both Host (Tag 110) and Client for backward compatibility with older Hosts that still report `InputBlockReason.passwordField`.

## Mac

- Current Hosts accept manual Session input during unlocked Secure Input, while keeping automated paths blocked. Older Hosts that report `InputBlockReason.passwordField` block manual input until the field closes.
- `HostSessionController+LeaveField.swift` brings one other app to the front, one time. It sends no key and no click.
- `NextApp` selects the first normal app with a window, from front to back. When no other app has a window, it selects the Finder.
- An app of `ProtectedApps` never comes to the front. A terminal or a password app can open a password field of its own.
- The Mac does this only on an open Mac, in a Session with control, while Secure Input is on. It refuses on the Lock Screen, in View-Only, after a stop of the sharing and while a prompt of macOS is open. It also refuses when Vetro has no Accessibility permission, and it looks at this permission at each request.
- One request runs at a time. A second one gets a refusal at once.
- After the change, the Mac looks at Secure Input for 2 seconds at most. The answer says that the field closed, or that it is still open. The Mac never tries again by itself.
- When the phone shows a window of another app, the Mac goes back to the picture of a display after the field closed. The Mac takes no key for a window that is not in front. The answer goes first. When the new front app owns the shown window, the picture stays.
- Each try has one line in the log: `leave_field` with `left` or `still_open`. The line names no app and no field. A refused request has no line, because the Mac did nothing.
- The answer goes to the phone before the line, so a slow log does not hold it.
- On a full connection, one answer is on its way and one waits. A newer answer replaces the one that waits, because the phone waits only for its newest request.

## Phone

- When an older Host sends `InputBlockReason.passwordField`, the message has the button Leave the Field. An older Mac app without bit 31 gives no button.
- While a prompt of macOS is open, the message has no button.
- The button works after 0.7 seconds, so a tap for something else does not press it.
- While the phone waits for the answer, the message stays and shows a progress sign. After 5 seconds with no answer, the phone says that the field is still open.
- When the field is still open, the message says "The field is still open. Finish it on the Mac." The button stays, and only the person can try again.
- After the field closed, a short message says that Vetro left the field. VoiceOver speaks each result one time, after the answer. A second tap says nothing before its own answer.

## Limits

- Some apps keep Secure Input on in the background. Then the field stays open for macOS, and the phone says so.
- When the person goes back to the window with the field, the app can open the field again.
- In a full-screen space, macOS lists only the windows of that space. The Mac then selects the Finder.
- Nobody tested this with a real Mac yet.

## Acceptance criteria

- Given the messages, then each one keeps its bytes, its number, its direction and bit 31 [criterion:LEAVE-1].
- Given an open field of an app, then the Mac brings one normal app to the front, with 0 keys and 0 clicks [criterion:LEAVE-2].
- Given a closed Mac, no permission, a prompt of macOS, no field or a running request, then 0 apps come to the front [criterion:LEAVE-3].
- Given a try, then the phone gets its result and a picture that takes keys. The log has one line with the result and no name [criterion:LEAVE-4].
- Given the message on the phone, then the button shows only when it can work, and one tap sends one request [criterion:LEAVE-5].
- Given each result, then the phone shows and speaks it one time, also at the largest text [criterion:LEAVE-6].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| LEAVE-1 | `leave-field-wire`, `leave-field-direction` | `Tests/CoreProtocolTests/LeaveFieldProtocolTests.swift` |
| LEAVE-2 | `leave-next-app`, `leave-no-protected-app` | `Tests/AccessibilityReaderTests/NextAppTests.swift` |
| LEAVE-2 | `host-leave-field` | `apps/HostMacTests/HostLeaveFieldTests.swift` |
| LEAVE-3 | `host-leave-refused`, `host-leave-one-at-a-time` | `apps/HostMacTests/HostLeaveFieldTests.swift` |
| LEAVE-4 | `host-leave-still-open`, `host-leave-window`, `host-leave-own-window`, `host-leave-log` | `apps/HostMacTests/HostLeaveFieldTests.swift` |
| LEAVE-5 | `client-leave-offered`, `client-leave-once` | `apps/ClientAppleTests/ClientLeaveFieldTests.swift` |
| LEAVE-6 | `client-leave-still-open`, `client-leave-voice`, `client-leave-done`, `client-leave-refused`, `client-leave-text-sizes` | `apps/ClientAppleTests/ClientLeaveFieldTests.swift` |

`answer-voice-audit` also looks at the message with its button.

## Formal model

`formal/LeaveField.tla` has a field, a Mac that opens and closes, and a phone that asks two times. It has these rules:

- Only an open Mac with an open field changes its front app.
- One request changes the front app one time at most.
- Each request gets an answer, and "left" means that the field closed.

## Walk on a real Mac

| Step | Action | Expected |
|---|---|---|
| 1 | Open Notes and Safari on the Mac. In Safari, click the password field of a sign-in page. | The phone opens the Password Input Bar automatically on current Hosts (or shows Leave the Field against an older Host). |
| 2 | Tap Leave the Field against an older Host. | Notes comes to the front, and the message says that Vetro left the field. The pointer works. |
| 3 | Click the Safari window next to the field from the phone. | Write down if the message comes back. |
| 4 | In Terminal, turn on Secure Keyboard Entry. Bring Terminal to the front, and tap Leave the Field. | Write down the result, "left" or "still open". |
