# Mac Prompt Contract

This document gives the rules for the prompts of macOS during a Session and while disconnected (`#200`). The Mac detects Apple-signed macOS prompts, notifies paired phones or iPads, and supports opt-in biometric password fill and remote dialog approval.
`docs/adr/0023-a-password-prompt-of-macos.md` and `docs/adr/0020-one-approval-on-the-phone.md` hold the decisions.

## Mac

- `SystemMacPromptFinder` reads the owners, the size, the PID, the frame, and the place in the list of the visible windows. The kernel gives the path of each program.
- Only seven programs in `/System/Library/` count, and only with the signature of Apple. `AppleProgram` examines the running process.
- `UserNotificationCenter` also draws the windows of a public function of macOS. An app chooses the text and the buttons there. So the phone does not say that such a message comes from macOS.
- The Mac reports 3 new questions in 60 seconds at most. An app that opens such windows again and again gives no more messages than that. A window that comes back to the front counts too. At the limit, the phone keeps the message that it has while a question is open.
- A window that is invisible, or that has a side below 40 points, is no prompt. Some of these programs keep such a window open.
- The background watcher runs while hosting (also with no open Session) so disconnected devices receive sealed `CloudAlert` pushes for `.permission`, `.password`, and `.touchID` prompts when alerts are enabled.
- For `.permission` and `.question` dialogs, `SystemMacPromptInspector` reads visible dialog text and button labels through Accessibility and sends `MacPromptApproval` (bit 47). Right before acting, it checks the live window ID and PID and clicks through Accessibility or Virtual HID (`HostMousePort` and `HostKeyboardPort`).
- For `.password` and `.touchID` prompts, `HostPasswordPromptFillCoordinator` runs opt-in biometric password fill on Tag 111 (bit 45) using `HostUnlockPasswordStore`. It enforces 30-second single-use nonces, 3 attempts per 60 seconds, fsync audit logging before typing, and `VirtualKeyboardPort` with single-scalar `CGEvent` fallback.
- A question that names Vetro for Mac gives no approval card (`OwnNames`). A phone with control can still tap on the picture of the Mac, and the password fill does not change.
- A password prompt comes before Touch ID, Touch ID comes before permission, and permission comes before question, when two are open.
- A locked Mac reports no prompt. The panel of a locked Mac says what to do (`b20-s1-screen-models-contract.md`).

## Phone

- A message in the Session names the prompt and shows the next action. In an open password field, the password bar takes the place of this message. `.password` and `.touchID` offer biometric fill when ready, and `.permission` and `.question` show the approval card.
- Manual typing, pointer taps, Client-to-Host text paste, and the iOS `PhonePasswordInputView` password manager bar stay available on unlocked password prompts.
- Background Host-to-Client clipboard polling and Watch-and-Learn Skill recording stay paused or blocked while Secure Input or a sensitive macOS prompt is active. Ask, Menus, Jobs, and Companion also stay blocked.
- Remote `CloudAlert` notifications and local `SessionNotice` notifications use the `vetro.mac.prompt` category with foreground `Allow`, `Don't Allow`, and `Show Mac` actions. `Allow` still requires fresh `PairingBiometrics` inside the encrypted Session before any Mac action runs.
- The next prompt shows its own message, and local dismissal on the Mac withdraws any open `MacPromptApproval` immediately.

## Limits

- Ask and a followed window never press a button of these prompts (`ProtectedApps.ownAnswers`).
- macOS can have prompts of other programs. The phone then gives no prompt alert, while manual password entry and the manual password bar continue to work.
- Physical Mac verification with signed `IOHIDUserDevice` entitlement is required for the final real-device walk.

## Acceptance criteria

- Given a prompt of the seven programs, then the phone names it in 1 second and offers the matching action [criterion:PROMPT-1].
- Given a window of a program that is not from Apple, then the Mac reports no prompt. Given a question about Vetro for Mac, then the phone gets no approval [criterion:PROMPT-2].
- Given a closed prompt, a locked Mac or a lost Session, then the message goes away and open prompt approvals withdraw [criterion:PROMPT-3].
- Given the messages, then each one keeps its bytes, its direction, and bits 30, 44, 45, 46, and 47 [criterion:PROMPT-4].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| PROMPT-1 | `host-mac-prompt`, `host-mac-prompt-approval` | `apps/HostMacTests/HostMacPromptTests.swift`, `apps/HostMacTests/HostMacPromptApprovalTests.swift` |
| PROMPT-2 | `mac-prompt-owner`, `mac-prompt-signature`, `mac-prompt-limit`, `mac-prompt-limit-below`, `mac-prompt-protected`, `mac-prompt-own` | `apps/HostMacTests/HostMacPromptTests.swift` |
| PROMPT-2 | `mac-prompt-behind` | `apps/HostMacTests/HostMacPromptReturnTests.swift` |
| PROMPT-3 | `client-mac-prompt`, `client-mac-prompt-order`, `client-mac-prompt-spoken` | `apps/ClientAppleTests/ClientInputBlockTests.swift` |
| PROMPT-4 | `mac-prompt-wire`, `password-fill-protocol` | `Tests/CoreProtocolTests/InputBlockReasonTests.swift`, `Tests/CoreProtocolTests/PasswordFillProtocolTests.swift` |

## Walk on a real Mac

| Step | Action on the Mac | Expected on the phone |
|---|---|---|
| 1 | Open System Settings, Users & Groups, and click a control that needs a password. | The banner names a password or Touch ID and offers biometric fill once the password field is active. |
| 2 | Tap Fill with Face ID or Touch ID on the phone. | The Mac logs the attempt and fills the password without sending password bytes to the phone. |
| 3 | Disconnect Vetro on the phone and trigger a macOS permission dialog on the Mac. | A push alert arrives with `Allow`, `Don't Allow`, and `Show Mac` actions. |
| 4 | Tap Allow, authenticate with Face ID, and review the prompt text. | Vetro connects, confirms with fresh biometrics, and clicks Allow on the Mac. |
| 5 | Open a Safari password field and tap a saved entry in Apple Passwords or a third-party password manager. | The password streams directly to the Mac and clears immediately from the phone field. |
| 6 | Lock the Mac while a prompt is open. | The phone shows the message of the Lock Screen. |

## Formal model

`formal/MacPromptNews.tla` has two prompts, a lock and a phone that hears late. It has these rules:

- A locked Mac sends no prompt.
- The phone learns the last prompt.
