# Mac Prompt Contract

This document gives the rules for the prompts of macOS during a Session (`#200`). The Mac tells the phone which prompt is open, and the phone says what to do.
`docs/adr/0023-a-password-prompt-of-macos.md` holds the decisions and the part that waits for the probe `B18/S3`.

## Mac

- `SystemMacPromptFinder` reads the owners, the size and the place in the list of the visible windows. The kernel gives the path of each program.
- Only seven programs in `/System/Library/` count, and only with the signature of Apple. `AppleProgram` examines the running process.
- `UserNotificationCenter` also draws the windows of a public function of macOS. An app chooses the text and the buttons there. So the phone does not say that such a message comes from macOS.
- The Mac reports 3 new questions in 60 seconds at most. An app that opens such windows again and again gives no more messages than that.
- A window that is invisible, or that has a side below 40 points, is no prompt. Some of these programs keep such a window open.
- It reads no title, no text and no picture of a prompt.
- The look runs in the half-second watch of the input block (`HostSessionController+InputBlock.swift`). The Mac sends a message for each new window of a prompt, also when the kind is the same.
- A password prompt comes before Touch ID, and Touch ID comes before a question, when two are open.
- A locked Mac reports no prompt. The Lock Screen has its own message.

## Phone

- A message on the Mac picture says what macOS asks and that the answer is on the Mac. It stays until the prompt closes or the person closes the message.
- The next prompt shows its own message.
- An approval, a question of a followed window and Ask come first. A lost connection, a notice about the display and the unlock of the Mac come first too.
- A reason why the Mac takes no input also comes first.
- An open password field is the one reason that comes after the prompt, because the prompt says more.
- VoiceOver speaks the message when it shows, also when another message hid it before. It speaks each prompt one time.
- The message for a question also fits a window with no question, such as the check of a downloaded app.
- The message has no button that answers the prompt.

## Limits

- Vetro types no password at a prompt yet. ADR 0023 D3 has the rules for that part.
- Ask and a followed window never press a button of these prompts (`ProtectedApps.ownAnswers`). A click of the person on the picture goes to the Mac as each other click.
- macOS can have prompts of other programs. The phone then gives no message.
- Nobody saw the messages with real prompts yet. The walk below has the steps.

## Acceptance criteria

- Given a prompt of the seven programs, then the phone names it in 1 second and sends the person to the Mac [criterion:PROMPT-1].
- Given a window of a program that is not from Apple, then the Mac reports no prompt [criterion:PROMPT-2].
- Given a closed prompt, a locked Mac or a lost Session, then the message goes away [criterion:PROMPT-3].
- Given the message, then it keeps its byte, its direction and bit 30 [criterion:PROMPT-4].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| PROMPT-1 | `host-mac-prompt` | `apps/HostMacTests/HostMacPromptTests.swift` |
| PROMPT-2 | `mac-prompt-owner`, `mac-prompt-signature`, `mac-prompt-limit`, `mac-prompt-protected` | `apps/HostMacTests/HostMacPromptTests.swift` |
| PROMPT-3 | `client-mac-prompt`, `client-mac-prompt-order`, `client-mac-prompt-spoken` | `apps/ClientAppleTests/ClientInputBlockTests.swift` |
| PROMPT-4 | `mac-prompt-wire` | `Tests/CoreProtocolTests/InputBlockReasonTests.swift` |

## Walk on a real Mac

| Step | Action on the Mac | Expected on the phone |
|---|---|---|
| 1 | Open System Settings, Users & Groups, and click a control that needs a password. | The message names a password or Touch ID. |
| 2 | Cancel the prompt. | The message goes away in 1 second. |
| 3 | Open an app that asks for the camera for the first time. | The phone says that the Mac shows a message. |
| 4 | Open an app that asks for Accessibility or Screen Recording for the first time. | The phone says that the Mac shows a message. Write down which program owns the window. |
| 5 | Open a large app from a download for the first time. | The phone says that the Mac shows a message. |
| 6 | Lock the Mac while a prompt is open. | The phone shows the message of the Lock Screen. |

## Formal model

`formal/MacPromptNews.tla` has two prompts, a lock and a phone that hears late. It has these rules:

- A locked Mac sends no prompt.
- The phone learns the last prompt.
