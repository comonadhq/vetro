# B22/S4 Black Screens Contract

This document gives the rules of `Black Screens` (`#167`). The screens of the Mac show black during a Session, and the phone still shows the Mac.
`docs/reference/b22-s3-dark-screen-and-lid-probe.md` holds the facts and the steps for the owner.

## State

- The function is ready and off in each build. Only the key `uk.co.comonad.vetro.host.blackScreens` in the defaults of the Mac app turns it on.
- With no key, the Mac app shows no toggle and starts nothing. It does not offer feature bit 20, so the phone and its search show nothing.
- The owner does the steps of the probe one time. Then a small change deletes the key.
- To try it, run `defaults write uk.co.comonad.vetro.host uk.co.comonad.vetro.host.blackScreens -bool YES` and open Vetro for Mac again.

## What a person gets

- Settings, General has the toggle Black Screens in a Session. It is off at first, and the choice stays.
- With the toggle on, the screens go black with the first picture of each Session that can control the Mac. With no picture, they stay normal (`docs/reference/screen-access-contract.md`). A phone with an older app gets no message, but its Session gets black screens in the same way.
- The home on the phone is a switch in Windows, below `Only This Display`. Windows holds each function that changes what the displays of the Mac show.
- While the screens are black, This Mac shows one line with the button Show Picture. The line is a state with a next step, so it is not a second home.
- The light of the display stays on. The toggle and the switch say this.

## The helper

- `VetroKeeper` runs as a second process with the arguments `black-screens <displayID>` (`Sources/VirtualDisplayRuntime/Helper/BlackScreensHelper.swift`). The number 0 means that no Vetro Display exists.
- It makes one black window on each screen. The level is 1501, so the Lock Screen of macOS stays in front. The windows take no click.
- It follows new screens, new sizes and lost screens. Its app loop runs outside the main queue, so each message of macOS arrives.
- It leaves the Vetro Display free, also a new one, and it forgets its number when the Vetro Display goes away. When a Mac screen mirrors the Vetro Display, the window covers both, because the Mac screen shows the same picture.
- A window of one point stays invisible. macOS then keeps the helper in its list of apps, also with no screen to cover.
- A pipe connects the two programs. The helper ends when the pipe closes, so a crash of the Mac app also brings the picture back.
- The helper also ends when macOS reports the end of the Mac app. A third program that holds the pipe open then changes nothing.
- Both ends use a background queue. So the helper ends also when its main thread hangs.
- When the helper does not end in 1 second, the Mac app ends it by force. This is safe, because macOS removes the windows of a dead program.

| Bytes on the pipe | Meaning |
|---|---|
| `+` | Make the windows black |
| `-901` and a line end | Leave out the display 901. The number 0 means none |

## No black picture on the phone

1. The helper shows its windows with no opacity and says `ready`.
2. The Mac app changes the running picture, so that it leaves the helper out.
3. Only after macOS accepts the change, the Mac app writes one byte. The helper then makes the windows black.

- When a step fails, the helper ends, the screens stay normal, and the phone says so.
- `HiddenProcess` in `Sources/CapturePipeline/HiddenProcess.swift` holds the process ID of the helper one time. Each later start of a picture reads it, also after a wake, an unlock or a new size.
- A change that comes during the start of a picture waits for this start.
- When a picture cannot find the helper, the Mac app ends the helper and starts the picture again. The phone gets a refusal.
- The picture of one window needs no change.
- The value stays until macOS reports the end of the helper.
- The click check, the window lists and the front app also ignore this process.
- A finger on the picture and a scroll on a map find the app below the black window (`Sources/AccessibilityReader/PointWindows.swift`).

## A person at the Mac

- A key, a click, a scroll or a move of the pointer brings the picture back at once. The Session continues, and the phone says that the picture is back.
- The screens then stay normal until the phone turns the function on or a new Session starts. A choice of the phone that still waits ends too.
- Only an event from process 0 is a person. The events of Vetro have the process ID of Vetro (`apps/HostMac/BlackScreens/PersonAtTheMac.swift`).
- A move counts after 40 points in one second, so a table that shakes does nothing.
- Control-Command-Q does not count, because it locks the Mac.
- When macOS does not let Vetro see these events, the screens stay normal.

## Rules

- View-Only never changes the screens. When View-Only starts, a permission goes away or a person stops the capture at the Mac, the picture comes back.
- Each end of the Session brings the picture back, also a lost connection, a revoke, a sleep and Quit.
- On a Mac with no screen of its own, the function has no effect. The phone shows no line, and the switch says why.
- When the last screen goes away, the phone gets the same reason. When a screen comes back, it is black at once.
- `Only This Display` and `Black Screens` can be on together. The mirrored Mac screens are black, and the picture still leaves the helper out.
- A locked Mac needs no rule, because the Lock Screen is in front.
- The last choice of the phone wins, also when it comes during a start.
- One choice works or sends its answer, and only the newest one waits (`docs/reference/first-message-contract.md`).

## Messages

- Tag 65 (`blackScreens`) holds the family, and the next byte gives the kind. ADR 0011 holds the bytes.
- Kind 1 (`set`) goes to the Mac with a request ID and one Bool. The answer is kind 2 or kind 3.
- Kind 2 (`state`) goes to the phone with one Bool, after each change and after each `set`.
- Kind 3 (`refused`) goes to the phone with the request ID and one of four reasons.
- When black screens cannot start or stay with no tap on the phone, the Mac sends kind 3 with a new request ID.

## Formal model

- `formal/BlackScreens.tla` has the Mac app, the Session, View-Only, the pipe, the helper, the picture and a person at the Mac.
- No black picture reaches the phone. Each end of the Mac app, of the Session or of the helper brings the picture back.
- View-Only never keeps black screens. A touch at the Mac closes the pipe at once.
- The helper can crash at each step. Its main thread or its whole process can also stop at each step.
- One case has no return: the whole helper stops and the Mac app dies.

## Acceptance criteria

- Given the function on, then each Mac screen is black, also a new or mirrored one. The Vetro Display stays free [criterion:DARK-COVER-1].
- Given a start, a change or a refusal, then 0 black pictures reach the phone [criterion:DARK-PICTURE-1].
- Given an end of the Session, of the Mac app or of the helper, then the picture comes back [criterion:DARK-RETURN-1].
- Given a person at the Mac, then the picture comes back at once and the Session continues [criterion:DARK-PERSON-1].
- Given the toggle on, then the screens go black with the first picture of each controlling Session. View-Only changes nothing [criterion:DARK-START-1].
- Given a Mac with no key or an older app, then 0 messages go out, and no control shows [criterion:DARK-OFFER-1].
- Given a change on the Mac, then the line, the switch and the message on the phone follow it [criterion:DARK-PHONE-1].
- Given black screens, then a click on one window, a finger on the picture and each window list ignore the helper [criterion:DARK-WINDOWS-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| DARK-COVER-1 | `black-helper-screens`, `black-helper-vetro-display`, `black-helper-mirror`, `black-helper-orders`, `black-helper-words`, `black-helper-queue` | `Tests/VirtualDisplayRuntimeTests/BlackScreensHelperTests.swift` |
| DARK-COVER-1 | `black-hold-vetro-display` | `Tests/VirtualDisplayRuntimeTests/BlackScreensHoldTests.swift` |
| DARK-COVER-1 | `host-black-vetro-display`, `host-black-new-display` | `apps/HostMacTests/HostBlackScreensTests.swift` |
| DARK-PICTURE-1 | `capture-hide-running`, `capture-hide-start`, `capture-hide-next`, `capture-hide-refused`, `capture-hide-after-cursor`, `capture-hide-window` | `Tests/CapturePipelineTests/CaptureHiddenProcessTests.swift` |
| DARK-PICTURE-1 | `black-helper-order` | `Tests/VirtualDisplayRuntimeTests/BlackScreensHelperTests.swift` |
| DARK-PICTURE-1 | `black-hold-show` | `Tests/VirtualDisplayRuntimeTests/BlackScreensHoldTests.swift` |
| DARK-PICTURE-1 | `host-black-order`, `host-black-refused`, `host-black-next-picture`, `host-black-lost-helper`, `host-black-lost-start`, `host-black-slow-end` | `apps/HostMacTests/HostBlackScreensTests.swift` |
| DARK-RETURN-1 | `black-helper-pipe`, `black-helper-hang`, `black-helper-mac-app` | `Tests/VirtualDisplayRuntimeTests/BlackScreensHelperTests.swift` |
| DARK-RETURN-1 | `black-hold-end`, `black-hold-kill`, `black-hold-no-start`, `black-hold-dead` | `Tests/VirtualDisplayRuntimeTests/BlackScreensHoldTests.swift` |
| DARK-RETURN-1 | `host-black-ends` | `apps/HostMacTests/HostBlackScreensTests.swift` |
| DARK-RETURN-1 | `host-black-crash` | `apps/HostMacTests/HostBlackScreensSwitchTests.swift` |
| DARK-PERSON-1 | `host-black-person`, `host-black-person-wins`, `person-at-once`, `person-moves` | `apps/HostMacTests/HostBlackScreensSwitchTests.swift` |
| DARK-START-1 | `host-black-view-only`, `host-black-late-view-only`, `host-black-no-screen`, `host-black-setting`, `host-black-last-choice` | `apps/HostMacTests/HostBlackScreensSwitchTests.swift` |
| DARK-START-1 | `host-first-picture-black`, `host-first-picture-black-choice`, `host-first-picture-black-off`, `host-first-picture-black-on`, `host-first-picture-black-none` | `apps/HostMacTests/HostFirstPictureTests.swift` |
| DARK-OFFER-1 | `black-screens-bytes`, `black-screens-direction` | `Tests/CoreProtocolTests/BlackScreensProtocolTests.swift` |
| DARK-OFFER-1 | `host-black-gate`, `host-black-older-phone` | `apps/HostMacTests/HostBlackScreensSwitchTests.swift` |
| DARK-OFFER-1 | `client-black-offer` | `apps/ClientAppleTests/ClientBlackScreensTests.swift` |
| DARK-PHONE-1 | `client-black-switch`, `client-black-person`, `client-black-refused`, `client-black-no-start`, `client-black-no-answer`, `client-black-view-only`, `client-black-line` | `apps/ClientAppleTests/ClientBlackScreensTests.swift` |
| DARK-WINDOWS-1 | `capture-hide-windows` | `Tests/CapturePipelineTests/CaptureHiddenProcessTests.swift` |
| DARK-WINDOWS-1 | `black-sightings` | `Tests/AccessibilityReaderTests/WindowSightingsTests.swift` |
| DARK-WINDOWS-1 | `black-point-owner` | `Tests/AccessibilityReaderTests/ScrollPlaceReaderTests.swift` |
| DARK-WINDOWS-1 | `host-black-windows` | `apps/HostMacTests/HostBlackScreensSwitchTests.swift` |

## Limits

- Nobody measured the function on a real Mac yet. No test makes a real window, changes a real picture or reads a real event.
- The light of the display stays on, so the function saves almost no power.
- The pointer of the Mac shows on the black screen.
- The screens show the picture at the start of a Session, until the first picture is on the way and the helper is ready. With no answer to a question of macOS, this has no time limit. The same is true when `Only This Display` changes the screens.
- The black window also covers the message Vetro Sharing Active on the Mac.
- macOS can keep the window of a dead helper for a moment. Step 5 of the probe measures this time.
- When Vetro for Mac hangs, the screens stay black until the person ends it or restarts the Mac. Control-Command-Q still shows the Lock Screen.
- When macOS stops the whole helper, for example with the signal `SIGSTOP`, and Vetro for Mac then dies, nothing ends the helper. The screens stay black until the person restarts the Mac. The next start of Vetro for Mac does not look for an old helper.
- While a password field is open, macOS hides the keys from Vetro. A click or a move of the pointer still works.
