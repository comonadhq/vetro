# Screen Access Contract

This document gives the rules for the access of Vetro for Mac to the screen. ADR 0035 D9 holds the decision to stay inside the public permission of macOS.

## What macOS does

- The switch is in System Settings, on the page `Screen & System Audio Recording`. A look at the switch opens no question.
- macOS can also ask when an app starts to look at the screen. Nobody saw this question on macOS 27 yet, so no text of Vetro gives a number of questions or days.
- Apple gives no call for the age or the end of the permission.

## State

- `HostScreenAccess` is one sum: not checked, switch off, switch on, question open, refused, or works with the proof of the last picture (`apps/HostMac/State/HostScreenAccess.swift`).
- `hostScreenAccess` is the step from a state and an event to the next state. Its second form adds the saved answer. For a new state, look at each wildcard there and add the state to `HostScreenAccessTests.states`.
- A switch that is off wins, and it ends each older answer. While the switch stays on, a refusal stays until a picture works.
- macOS gives a new permission to the running app only after a restart. While the switch is off for the running app, the helper looks at it each second. When the helper has the switch, the page says that one restart is left. When the switch goes off again, the page goes back to the list and to Skip for Now. A helper with no answer changes nothing.
- The proof holds its time, the version of macOS and the version of Vetro. After an update of one of them, the switch is on and the picture is not proven.
- The Host saves the last answer: a proof or a refusal. A refusal stays also after a restart. A question removes a saved proof, so an old proof never answers for a new question. A switch that goes off removes each saved answer.
- A question that ends with no answer goes back to a refusal, when there was one before.

## Check

- `ScreenAccessCheck` takes one picture of 2 by 2 pixels. It reads, saves and sends nothing of it (`apps/HostMac/Security/ScreenAccessCheck.swift`).
- It runs at Check Now and at Ask Again. The setup starts it by itself one time, after the click on Allow Screen Recording and the restart.
- It also runs when a person opens the menu of Vetro, but only after the setup and with no Session. The switch must be on, with no picture from this day. A question of macOS then comes while a person is at the Mac. There is no other check each day.
- One check runs at a time. With the switch off, none starts.
- A check that fails says so in Permissions and in the setup, and only a click starts the next one. A check with no answer and no open question ends after 10 seconds, also when its question closed. Its late refusal counts only when no picture worked after the start of that check.
- A check, the first picture of a Session and a look of Ask also look for a question. After 2 seconds with a new open question, the state says so. A later picture of a Session changes the state only when it works or macOS refuses it. Only a window of `UserNotificationCenter` that was not there before counts, also behind a password window. Vetro cannot read what it asks, so each text says "if it asks about Vetro and this screen".
- The screen step of the setup gets its mark only after a picture worked. A person who skipped it can come back from the page of the code.

## Session and Ask

- The first picture of a Session has 2 seconds. After that, the welcome goes out with no picture. The Mac takes no input until the picture is there. The display list and the picture follow when macOS gives them.
- In this wait, the welcome says that input is off, and the reason is the missing screen. Input comes on with the picture.
- The Mac takes no text and no image for its clipboard, and no file, until it sent the first picture of the Session. A capture that failed, or that started and gave no picture, does not open them. After that picture, they stay open when the picture goes away.
- A first capture that failed leaves the input flag on, unless macOS refused the screen. The phone offers its Vetro Display only with this flag, and a Mac with no display needs one. The Mac still takes no click and no key until it shows a display or a window.
- The Mac accepts a request for a display, a window or a Vetro Display in this wait. The phone app sends only the request for a window that the person tapped on the first screen. Its saved Vetro Display waits for the picture. On a locked Mac, input stays on for the phone, so the phone can offer Unlock. The locked Mac takes no clipboard and no file.
- A phone can ask for a display or a window during this wait, and it drops the number of its request after 5 seconds. For this reason, the Host sends the first answer after a late start also with no number (`apps/HostMac/State/HostSessionController+FirstPicture.swift`).
- A choice of the phone wins over a first picture that still waits, but only when the Host can show it. Black Screens start with the first picture that works, also when the phone chose it. With no picture, the screens of the Mac stay normal.
- The end of a Session also ends the state `question open` when its picture returns.
- A Session with a refused picture stays open. When a check or a look of Ask then works, the Host sends the displays and starts the picture of this Session.
- A phone that dropped the number of its request still follows a late answer with a newer picture, when it waits for no other answer.
- A picture of a Session and a picture of Ask change the same state as the check. A list of windows is no picture, so it proves nothing.
- When macOS asks, Ask says so. When macOS refused, Ask says so and gives Ask Again. It then does not say that it found nothing, and it takes no picture of the next button.

## Menu bar

- The menu bar icon has a small mark when a phone is paired and gets no picture, also during a Session. The status line says why. It gives one step, but none while a question is open. While the setup is open with no connected phone, the line says to finish the setup.

## Limits

- A picture that worked does not promise that macOS never asks again.
- Nobody measured on macOS 27 which program shows the question. Also open is which error a question with no answer gives. The third open point is if a second picture waits behind the same question.

## Acceptance criteria

- Given a refused picture and a switch that stays on, then the Mac is not green until a picture works [criterion:SCREEN-STATE-1].
- Given the setup, then the screen step ends only after a picture worked [criterion:SCREEN-SETUP-1].
- Given a first picture that waits, then the phone gets the welcome in less than 3 seconds and the picture later [criterion:SCREEN-WELCOME-1].
- Given a refused picture, then Ask names the reason and not an empty result [criterion:SCREEN-ASK-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| SCREEN-STATE-1 | `screen-access-law`, `screen-access-refusal`, `screen-access-switch`, `screen-access-saved`, `screen-check-line`, `screen-check-error` | `apps/HostMacTests/HostScreenAccessTests.swift` |
| SCREEN-STATE-1 | `host-screen-refused`, `host-screen-proof`, `host-screen-saved`, `host-screen-failed`, `host-screen-silent`, `host-menu-sign` | `apps/HostMacTests/HostScreenAccessTests.swift` |
| SCREEN-STATE-1 | `host-screen-question`, `host-screen-other`, `host-screen-gone`, `host-screen-beside`, `host-screen-no-check` | `apps/HostMacTests/HostScreenAccessTests.swift` |
| SCREEN-STATE-1 | `host-screen-late` | `apps/HostMacTests/HostScreenLateAnswerTests.swift` |
| SCREEN-STATE-1 | `host-screen-menu` | `apps/HostMacTests/HostSetupAfterwardsTests.swift` |
| SCREEN-STATE-1 | `host-permissions-check` | `apps/HostMacTests/HostPermissionsPaneTests.swift` |
| SCREEN-STATE-1 | `mac-prompt-screen-question` | `apps/HostMacTests/HostMacPromptTests.swift` |
| SCREEN-STATE-1 | `host-window-screen` | `apps/HostMacTests/HostVetroDisplayTests.swift` |
| SCREEN-SETUP-1 | `host-setup-screen-check`, `host-setup-skipped-check`, `host-setup-grant-back` | `apps/HostMacTests/HostSetupTests.swift` |
| SCREEN-SETUP-1 | `host-setup-look` | `apps/HostMacTests/HostSetupLookTests.swift` |
| SCREEN-SETUP-1 | `host-screen-due`, `screen-check-picture` | `apps/HostMacTests/HostScreenAccessTests.swift` |
| SCREEN-WELCOME-1 | `host-first-picture-limit`, `host-first-picture-time`, `host-first-picture-owed`, `host-first-picture-choice`, `host-first-picture-displays`, `host-first-picture-question`, `host-first-picture-black`, `host-first-picture-black-choice`, `host-first-picture-black-off`, `host-first-picture-window` | `apps/HostMacTests/HostFirstPictureTests.swift` |
| SCREEN-WELCOME-1 | `host-first-picture-black-on`, `host-first-picture-black-none`, `host-first-picture-again` | `apps/HostMacTests/HostFirstPictureTests.swift` |
| SCREEN-WELCOME-1 | `host-first-picture-paste`, `host-first-picture-failed`, `host-first-picture-file`, `host-first-picture-vetro-display`, `host-first-picture-unlock` | `apps/HostMacTests/HostBeforeFirstPictureTests.swift` |
| SCREEN-WELCOME-1 | `client-late-surface` | `apps/ClientAppleTests/ClientLateSurfaceTests.swift` |
| SCREEN-WELCOME-1 | `host-display-set-welcome` | `apps/HostMacTests/HostDisplaySetTests.swift` |
| SCREEN-ASK-1 | `host-ask-screen`, `host-ask-proof`, `host-ask-question` | `apps/HostMacTests/AskScreenTests.swift` |
| SCREEN-ASK-1 | `host-ask-label-refusal`, `host-ask-label-model`, `host-ask-label-again` | `apps/HostMacTests/DesktopButtonLabelsTests.swift` |

## Walk on a real Mac

| Step | Action | Expected |
|---|---|---|
| 1 | Turn on the switch in the setup and restart Vetro. Write down each question of macOS. | The setup looks at the screen by itself and marks the step. |
| 2 | Refuse the question, if it comes. Restart Vetro. | The setup and Permissions say that macOS gave no picture, also after the restart. After Done, with a paired phone, the menu bar says it too. |
| 3 | Click Ask Again and allow it. | Each place is green again, and Permissions names the time. |
| 4 | Leave the question open and connect the phone. | The phone opens the Session with no picture. After Allow, the picture comes. |
